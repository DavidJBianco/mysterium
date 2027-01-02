import assert from "node:assert/strict";
import { fork } from "node:child_process";
import { randomBytes } from "node:crypto";
import { EventEmitter, once } from "node:events";
import { chmod, mkdtemp, readFile, rm, stat, writeFile } from "node:fs/promises";
import { request } from "node:http";
import { connect } from "node:net";
import { join } from "node:path";
import test from "node:test";
import { setTimeout as delay } from "node:timers/promises";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { chromium } from "playwright";
import { AuthenticationRequiredError, verifyContextAuthentication } from "../dist/session-state.js";
import { BrowserWorker } from "../dist/desktop/worker-host.js";
import { DesktopBrowser, defaultIdleMinutes } from "../dist/desktop/browser.js";
import { acceptLogin, loginBrowser } from "../dist/desktop/login.js";
import { serveLocal } from "../dist/desktop/transports.js";
import { privateDirectory, sessionStore } from "../dist/desktop/vault.js";
import { EXPECTED_TOOLS } from "./support/tool-manifest.mjs";

async function temporary(t) {
  const directory = await mkdtemp("/tmp/mysterium-test-");
  t.after(() => rm(directory, { recursive: true, force: true }));
  return directory;
}

const synthetic = {
  cookies: [{ name: "synthetic", value: "example-only", domain: ".dndbeyond.com", path: "/",
    expires: -1, secure: true, httpOnly: true, sameSite: "Lax" }],
  origins: [],
};

test("visible login accepts only the bundled browser or standard Chrome locations", () => {
  const choose = command => loginBrowser(command, "/test home", "/bundled/browser");
  const chrome = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
  assert.equal(choose("login"), "/bundled/browser");
  assert.equal(choose("login-chrome"), chrome);
  assert.equal(choose("login-user-chrome"), "/test home" + chrome);
  assert.throws(() => choose("login /tmp/custom"), /Unknown login browser/);
});

test("only verified state replaces the encrypted desktop session", async t => {
  const directory = await temporary(t);
  await chmod(directory, 0o755);
  await assert.rejects(privateDirectory(directory), /private directory/);
  await chmod(directory, 0o700);
  await privateDirectory(directory);
  const key = randomBytes(32);
  const store = sessionStore(directory, key);
  const bytes = Buffer.from(JSON.stringify(synthetic));
  const sealed = await acceptLogin(store, bytes, async state => assert.deepEqual(state, synthetic));
  assert.equal(sealed.includes("example-only"), false);
  await store.commit(sealed);
  await assert.rejects(store.commit(Buffer.alloc(40)));
  const file = join(directory, "session.v1.enc");
  assert.equal((await stat(file)).mode & 0o777, 0o600);
  const encrypted = await readFile(file);
  assert.equal(encrypted.includes("example-only"), false);
  await assert.rejects(acceptLogin(store, bytes, async () => { throw new Error("rejected"); }), /rejected/);
  await assert.rejects(acceptLogin(store, Buffer.from("{}"), () => assert.fail()), /arrays/);
  assert.deepEqual(await readFile(file), encrypted);
  assert.deepEqual(await sessionStore(directory, key).load(), synthetic);
  await assert.rejects(sessionStore(directory, randomBytes(32)).load());
  encrypted[30] ^= 1;
  await writeFile(file, encrypted);
  await assert.rejects(store.load());
  await store.forget();
  await assert.rejects(stat(file), { code: "ENOENT" });
});

test("browser is lazy, shares launch, queues same-client calls and closes only after work", async () => {
  let launches = 0, closes = 0, valid = false;
  const pool = new DesktopBrowser({
    load: async () => { if (!valid) throw new Error("missing"); return synthetic; },
  }, 20, async () => {
    launches++;
    return Object.assign(new EventEmitter(), {
      newContext: async () => Object.assign(new EventEmitter(), { close: async () => {} }),
      close: async () => { closes++; },
    });
  }, async () => {});
  const first = pool.client(), second = pool.client();
  await assert.rejects(first.run(() => assert.fail()), /menu bar/);
  assert.equal(launches, 0);
  valid = true;
  let release;
  const pending = new Promise(resolve => { release = resolve; });
  let original, queued = false;
  const active = first.run(async context => { original = context; await pending; });
  const next = first.run(async context => { queued = true; assert.equal(context, original); });
  await second.run(async context => { assert.notEqual(context, original); });
  pool.setIdleMs(10);
  await delay(60);
  assert.equal(queued, false);
  assert.equal(launches, 1);
  assert.equal(closes, 0);
  release();
  await Promise.all([active, next]);
  await delay(60);
  assert.equal(closes, 1);
  await first.run(async context => assert.notEqual(context, original));
  assert.equal(launches, 2);
  first.close();
  await assert.rejects(first.run(() => assert.fail()), /disconnected/);
  await pool.close();
});

test("saved-session checks release their own context immediately, including during client work", async () => {
  const activity = [];
  let outcome = "verified", closed = 0, contexts = 0;
  const pool = new DesktopBrowser({ load: async () => synthetic }, 60000, async () => {
    return Object.assign(new EventEmitter(), {
      newContext: async () => {
        contexts++;
        return Object.assign(new EventEmitter(), { close: async () => { contexts--; } });
      },
      close: async () => { closed++; },
    });
  }, async () => {
    if (outcome === "expired") throw new AuthenticationRequiredError();
    if (outcome === "unavailable") throw new Error("network unavailable");
  }, active => activity.push(active));
  for (outcome of ["verified", "expired", "unavailable"]) {
    assert.equal(await pool.checkSaved(), outcome);
    assert.equal(contexts, 0);
  }
  assert.equal(closed, 3);
  assert.deepEqual(activity, [true, false, true, false, true, false]);
  outcome = "verified";
  const client = pool.client();
  await client.run(async () => {
    assert.equal(await pool.checkSaved(), "verified");
    assert.equal(contexts, 1);
    assert.equal(closed, 3);
  });
  await client.close();
  assert.equal(closed, 4);
  assert.equal(contexts, 0);
});

test("a failed launch and an expired session release the browser and allow a retry", async () => {
  let launches = 0;
  let closed = 0;
  const pool = new DesktopBrowser({ load: async () => synthetic }, 60000, async () => {
    if (++launches === 1) throw new Error("private path");
    return Object.assign(new EventEmitter(), {
      newContext: async () => Object.assign(new EventEmitter(), { close: async () => {} }),
      close: async () => { closed++; },
    });
  }, async () => {
    if (launches === 2) throw new AuthenticationRequiredError();
  });
  const scope = pool.client();
  await assert.rejects(scope.run(() => assert.fail()), /bundled browser/);
  await assert.rejects(scope.run(() => assert.fail()), /menu bar/);
  assert.equal(closed, 1);
  assert.equal(await scope.run(async () => "ok"), "ok");
  assert.equal(launches, 3);
  await pool.close();
});

function status(url, headers, method = "POST", chunk) {
  return new Promise((resolve, reject) => {
    const req = request(url, { method, headers: { "content-type": "application/json", ...headers } }, res => {
      res.resume();
      resolve(res.statusCode);
    });
    req.on("error", reject);
    if (chunk) req.write(chunk);
    else if (method === "POST") req.write(JSON.stringify({ jsonrpc: "2.0", id: 2, method: "tools/list" }));
    req.end();
  });
}

test("local HTTP rejects invalid hosts, origins, bearer credentials and sessions", async t => {
  const socket = join(await temporary(t), "mcp.sock");
  const token = randomBytes(32).toString("base64");
  const service = await serveLocal({ socket, client: () => assert.fail(), http: { port: 0, token } });
  t.after(() => service.close());
  assert.equal(service.address.address, "127.0.0.1");
  const url = "http://127.0.0.1:" + service.address.port + "/mcp";
  const auth = { authorization: "Bearer " + token };
  assert.equal(await status(url, {}), 401);
  assert.equal(await status(url, { authorization: "Bearer " + "a".repeat(token.length) }), 401);
  assert.equal(await status(url, { ...auth, origin: "https://example.invalid" }), 403);
  assert.equal(await status(url, { ...auth, host: "example.invalid" }), 403);
  assert.equal(await status(url, { ...auth, "mcp-session-id": "unknown" }), 404);
  assert.equal(await status(url + "/other", auth), 404);
  assert.equal(await status(url, auth, "PUT"), 405);
  assert.equal(await status(url, { ...auth, "content-length": 1048577 }, "POST", Buffer.alloc(1048577)), 413);
  assert.equal(await status(url, auth, "POST", "invalid"), 400);
  assert.equal(await status(url, auth, "POST", Buffer.alloc(1048577)), 413);
});

test("stdio and HTTP keep independent pages and connections across worker restarts", { timeout: 30000 }, async t => {
  assert.equal(defaultIdleMinutes, 10);
  const home = await temporary(t);
  const socket = join(home, "mcp.sock");
  const key = randomBytes(32);
  const directory = join(home, ".config", "mysterium", "desktop");
  await privateDirectory(directory);
  const store = sessionStore(directory, key);
  await store.commit(store.seal(Buffer.from(JSON.stringify(synthetic))));
  const token = randomBytes(32).toString("base64");
  const children = [], reports = [], activity = [];
  const pool = new BrowserWorker(key.toString("base64"), 60000,
    event => activity.push(event), result => reports.push(result), () => {
      const child = fork(new URL("./support/desktop-worker.mjs", import.meta.url), [], {
        serialization: "advanced", execArgv: [],
        env: { ...process.env, HOME: home, TEST_CHROMIUM: chromium.executablePath() },
      });
      children.push({ child, exit: once(child, "exit") });
      return child;
    });
  const service = await serveLocal({ socket, client: () => pool.client(), http: { port: 0, token } });
  const wire = connect(socket);
  const clients = [];
  t.after(async () => {
    await Promise.all(clients.map(client => client.close()));
    wire.destroy();
    service.close();
    pool.close();
    await Promise.all(children.map(c => c.exit));
  });
  await once(wire, "connect");
  const url = new URL("http://127.0.0.1:" + service.address.port + "/mcp");
  const http = () => new StreamableHTTPClientTransport(url, { requestInit: { headers: { authorization: "Bearer " + token } } });
  const a = http(), b = http();
  for (const transport of [new StdioServerTransport(wire, wire), a, b]) {
    const client = new Client({ name: "desktop-test", version: "1" });
    clients.push(client);
    await client.connect(transport);
    assert.deepEqual((await client.listTools()).tools.map(tool => tool.name).sort(), EXPECTED_TOOLS);
    assert.equal((await client.listResources()).resources.length, 2);
    assert.match(client.getInstructions(), /menu bar/);
  }
  assert.notEqual(a.sessionId, b.sessionId);
  assert.equal(children.length, 0);
  assert.equal(await pool.checkSaved(), "verified");
  assert.equal((await children[0].exit)[0], 0);
  assert.deepEqual(activity, ["active", "idle"]);
  const paths = ["/synthetic-page", "/spells", "/monsters"].map(path => "https://www.dndbeyond.com" + path);
  async function read(client, url) {
    const result = await client.callTool({ name: "mysterium_read_page", arguments: url ? { url } : {} });
    assert.ok(!result.isError, result.content[0].text);
    return result.structuredContent.page.url;
  }
  assert.deepEqual(await Promise.all(clients.map((client, i) => read(client, paths[i]))), paths);
  assert.equal(children.length, 2);
  assert.equal(await pool.checkSaved(), "verified");
  const capture = await clients[0].callTool({ name: "mysterium_capture_page", arguments: {} });
  assert.match(capture.content.find(item => item.type === "image").data, /^iVBOR/);
  assert.deepEqual(await Promise.all(clients.map(client => read(client))), paths);
  const outage = await clients[0].callTool({ name: "mysterium_list_library", arguments: {} });
  assert.equal(outage.isError, true);
  assert.match(outage.content[0].text, /connection.*retry/i);
  assert.doesNotMatch(outage.content[0].text, /sign in|expired|Docker/i);
  assert.equal(reports.at(-1), "unavailable");
  assert.equal(await read(clients[0], paths[0]), paths[0]);
  assert.equal(reports.at(-1), "verified");
  for (const client of clients.slice(0, 2)) {
    const result = await client.callTool({ name: "mysterium_read_page",
      arguments: { url: "https://www.dndbeyond.com/session-expired" } });
    assert.equal(result.isError, true);
    assert.match(result.content[0].text, /expired.*menu bar.*Sign In.*reconnect.*retry/i);
    assert.doesNotMatch(result.content[0].text, /Docker|mysterium-auth|MYSTERIUM_SESSION_PATH/);
    assert.equal(reports.at(-1), "expired");
    assert.equal((await client.listTools()).tools.length, EXPECTED_TOOLS.length);
  }
  assert.equal(await read(clients[0], paths[0]), paths[0]);
  assert.equal(reports.at(-1), "verified");
  // Shorten running timers, without restarting transports. Reopening with
  // the same client IDs must work after the old child has actually exited.
  const previous = a.sessionId;
  pool.setIdleMs(75);
  assert.equal((await children[1].exit)[0], 0);
  assert.equal(activity.at(-1), "idle");
  await clients[1].listTools();
  assert.equal(children.length, 2);
  pool.setIdleMs(60000);
  assert.deepEqual(await Promise.all(clients.map((client, i) => read(client, paths[i]))), paths);
  assert.equal(a.sessionId, previous);
  assert.equal(children.length, 3);
  // Simulate losing the child while a request is outstanding.
  const pending = pool.client().execute("readPage", [{ url: paths[0] }]);
  children[2].child.disconnect();
  await assert.rejects(pending, /worker stopped/);
  await children[2].exit;
  assert.equal(await read(clients[2], paths[2]), paths[2]);
  assert.equal(children.length, 4);
  await a.terminateSession();
  assert.equal(await status(url, { authorization: "Bearer " + token, "mcp-session-id": previous }), 404);
  assert.equal(await read(clients[2]), paths[2]);

  await assert.rejects(pool.login("cancel"), /Cancelled/);
  assert.equal(await read(clients[2]), paths[2]);
  const sealed = await pool.login("login");
  assert.equal(sealed.includes("replacement-only"), false);
  assert.deepEqual(await store.load(), synthetic);
  const oldSession = b.sessionId;
  const held = Promise.withResolvers(), queued = Promise.withResolvers();
  children[3].child.on("message", message => {
    if (message.kind === "held-read") held.resolve();
    if (message.kind === "queued-read") queued.resolve();
  });
  const pendingRead = path => assert.rejects(clients[2].callTool({
    name: "mysterium_read_page", arguments: { url: "https://www.dndbeyond.com/" + path },
  }));
  const first = pendingRead("held-read");
  await held.promise;
  const second = pendingRead("queued-read");
  await queued.promise;
  await service.changeAccount(() => {
    pool.close();
    return store.commit(sealed);
  });
  await Promise.all([first, second, children[3].exit]);
  assert.equal((await store.load()).cookies[0].value, "replacement-only");
  assert.equal(await status(url, { authorization: "Bearer " + token, "mcp-session-id": oldSession }), 404);
  const fresh = new Client({ name: "reconnect", version: "1" });
  clients.push(fresh);
  await fresh.connect(http());
  assert.equal(await read(fresh, paths[0]), paths[0]);
  await service.changeAccount(() => {
    pool.close();
    return store.forget();
  });
  await children[4].exit;
  await assert.rejects(store.load(), { code: "ENOENT" });
});

test("the real context check distinguishes signed out, failed requests and a successful retry offline", async t => {
  let mode;
  const pool = new DesktopBrowser({ load: async () => synthetic }, 60000,
    () => chromium.launch({ headless: true }), async context => {
      await context.route("**/*", route => {
        if (mode === "offline") return route.abort("internetdisconnected");
        if (mode === "outage") return route.fulfill({ status: 503 });
        if (mode === "blank") return route.fulfill({ contentType: "text/html", body: "<body></body>" });
        return route.fulfill({ contentType: "text/html",
          body: mode === "expired" ? "<button>Log In</button>" : "<main>Signed in</main>" });
      });
      await verifyContextAuthentication(context);
    });
  t.after(() => pool.close());
  for (mode of ["offline", "outage", "blank", "expired", "verified"]) {
    assert.equal(await pool.checkSaved(), ["offline", "outage", "blank"].includes(mode) ? "unavailable" : mode);
  }
});

test("disconnected readers cannot accumulate unlimited unfinished browser jobs", async () => {
  const child = new EventEmitter();
  const requests = [];
  child.send = message => { if (message.kind === "request") requests.push(message); };
  const pool = new BrowserWorker("synthetic", 60000, () => {}, () => {}, () => child);
  const calls = [];
  for (let i = 0; i < 64; i++) {
    const reader = pool.client();
    calls.push(reader.execute("listLibrary", []));
    reader.close();
  }
  const fresh = pool.client();
  await assert.rejects(fresh.execute("listLibrary", []), /busy.*not started/i);
  assert.equal(requests.length, 64);
  child.emit("message", { kind: "reply", id: requests[0].id });
  await calls.shift();
  calls.push(fresh.execute("listLibrary", []));
  assert.equal(requests.length, 65);
  for (const { id } of requests.slice(1)) child.emit("message", { kind: "reply", id });
  await Promise.all(calls);
  pool.close();
});
