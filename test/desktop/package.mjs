import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { once } from "node:events";
import { existsSync } from "node:fs";
import { setTimeout as delay } from "node:timers/promises";
import { copyFile, mkdir, mkdtemp, readFile, readdir, realpath, rm, stat, writeFile } from "node:fs/promises";
import { createServer } from "node:net";
import { join, resolve } from "node:path";
import { pathToFileURL, fileURLToPath } from "node:url";
import { chromium } from "playwright";
import { createInterface } from "node:readline";
import test from "node:test";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { EXPECTED_TOOLS } from "../support/tool-manifest.mjs";

const root = resolve(process.env.MYSTERIUM_TEST_APP || "bin/desktop/Mysterium.app", "Contents");
const node = join(root, "MacOS/node");
const cwd = join(root, "Resources");
const env = { PATH: "/usr/bin:/bin", PLAYWRIGHT_BROWSERS_PATH: join(cwd, "browsers") };

const metadata = JSON.parse(await readFile("package.json", "utf8"));

test("the installed runtime and notices match the approved Node build and production dependency graph", async () => {
  const probe = execFileSync(node, ["-p", "[process.version,process.platform,process.arch].join('/')"],
    { cwd, env, encoding: "utf8", timeout: 5000 });
  assert.equal(probe.trim(), "v24.24.0/darwin/arm64");
  assert.equal(createHash("sha256").update(await readFile(join(cwd, "Node-LICENSE"))).digest("hex"),
    "0d3371e921ea91519c5fb046f169eb2fb3ac3a9cee53d06a7e87604425dc491b");
  const { packages } = JSON.parse(await readFile("package-lock.json", "utf8"));
  for (const [path, entry] of Object.entries(packages)) {
    if (!path) continue;
    const installed = join(cwd, path);
    if (entry.dev) {
      assert.ok(!existsSync(installed), path);
      continue;
    }
    const manifest = await readFile(join(installed, "package.json"), "utf8");
    assert.equal(JSON.parse(manifest).version, entry.version, path);
    if (path.startsWith("node_modules/artificium-")) {
      assert.doesNotMatch(manifest, /file:|\.tgz|\.\.\/Artificium/);
      assert.ok(!manifest.includes(process.cwd()));
    }
  }
  for (const path of await readdir(join(cwd, "dist"), { recursive: true })) {
    if (!/\.(js|html)$/.test(path)) continue;
    const text = await readFile(join(cwd, "dist", path), "utf8");
    assert.ok(!text.includes(process.cwd()) && !text.includes("../Artificium") &&
      !/artificium-[\w.-]+\.tgz/.test(text), path);
  }
});

test("the packager rejects a corrupt offline Node archive before staging an application", async t => {
  const scratch = await mkdtemp("/tmp/myst-bad-runtime-");
  t.after(() => rm(scratch, { recursive: true, force: true }));
  await mkdir(join(scratch, "bin/artwork"), { recursive: true });
  await mkdir(join(scratch, "companion/artwork"), { recursive: true });
  await writeFile(join(scratch, "bin/artwork/Mysterium.icns"), "");
  await writeFile(join(scratch, "companion/artwork/Menu.svg"), "");
  await writeFile(join(scratch, "companion/artwork/Mysterium.svg"), "");
  const archive = join(scratch, "invalid.tar.gz");
  await writeFile(archive, "bad download");
  assert.throws(() => execFileSync(process.execPath, [resolve("scripts/package-desktop.mjs")], {
    cwd: scratch, env: { PATH: env.PATH, HOME: scratch, MYSTERIUM_NODE_ARCHIVE: archive },
    stdio: "pipe", timeout: 5000,
  }), error => error.status === 1 && /digest mismatch|checksum mismatch/i.test(error.stderr));
  assert.deepEqual(await readdir(join(scratch, "bin")), ["artwork"]);
});

test("the installed app retains the release label and numeric Apple versions", async () => {
  const runtime = JSON.parse(await readFile(join(cwd, "package.json"), "utf8"));
  assert.equal(runtime.version, metadata.version);
  assert.equal(runtime.macOSBuild, metadata.macOSBuild);
  assert.doesNotMatch(JSON.stringify(runtime), /file:|[.]tgz/);
  assert.deepEqual(await readFile(join(cwd, "LICENSE")), await readFile("LICENSE"));
  assert.deepEqual(await readFile(join(cwd, "ArtificiumDesktop-LICENSE")),
    await readFile("node_modules/artificium-desktop/LICENSE"));
  for (const file of ["artificium-server/LICENSE", "artificium-clients/LICENSE",
    "@decimalturn/toml-patch/LICENSE", "jsonc-parser/LICENSE.md"]) {
    assert.deepEqual(await readFile(join(cwd, "node_modules", file)), await readFile(join("node_modules", file)));
  }
  const plist = key => execFileSync("plutil", ["-extract", key, "raw", join(root, "Info.plist")],
    { encoding: "utf8" }).trim();
  assert.equal(plist("CFBundleShortVersionString"), metadata.version.split("-")[0]);
  assert.equal(plist("CFBundleVersion"), String(metadata.macOSBuild));
  assert.equal(plist("MysteriumVersion"), metadata.version);
});

test("the installed app executable launches its welcome window without signing in", async t => {
  const home = await mkdtemp("/tmp/mysterium-startup-");
  t.after(() => rm(home, { recursive: true, force: true }));
  const executable = execFileSync("plutil", ["-extract", "CFBundleExecutable", "raw", join(root, "Info.plist")],
    { encoding: "utf8" }).trim();
  assert.equal(executable, "MysteriumMenu");
  assert.ok(existsSync(join(root, "MacOS/mysterium")));
  assert.ok(!existsSync(join(root, "MacOS/mysterium-auth")));
  assert.ok(!existsSync(join(cwd, "dist/session-admin.js")));
  const output = execFileSync(join(root, "MacOS", executable), ["--check-startup"], {
    cwd, env: { ...env, HOME: home, CFFIXED_USER_HOME: home, TMPDIR: home },
    timeout: 20000, killSignal: "SIGKILL", encoding: "utf8"
  });
  assert.match(output, /Mysterium welcome window ready/);
  assert.ok(!existsSync(join(home, ".config/mysterium/desktop/mcp.sock")));
});

test("the app registers its unbadged Dock icon and bundles the menu template", async () => {
  const registered = execFileSync("plutil", ["-extract", "CFBundleIconFile", "raw", join(root, "Info.plist")],
    { encoding: "utf8" }).trim();
  assert.equal(registered, "Mysterium.icns");
  const app = await readFile(join(cwd, registered));
  assert.equal(app.toString("ascii", 0, 4), "icns");
  assert.ok(app.equals(await readFile("bin/artwork/Mysterium.icns")));
  assert.ok(!app.equals(await readFile("bin/artwork/Mysterium-installer.icns")));
  for (const file of ["Menu.svg", "Mysterium.svg"]) {
    assert.ok((await readFile(join(cwd, file))).equals(await readFile(join("companion/artwork", file))));
  }
});

test("standalone runtime launches bundled Chromium without an installed browser or session", () => {
  execFileSync(node, ["--input-type=module", "-e", `
    import { launchDesktopBrowser } from "./dist/desktop/browser.js";
    const browser = await launchDesktopBrowser();
    try {
      const page = await browser.newPage();
      await page.setContent("<title>Offline test</title>");
      if (await page.title() !== "Offline test") throw new Error("Browser smoke failed");
    } finally { await browser.close(); }
  `], { env, cwd, timeout: 30000 });
  // First launch must leave all sealed resources intact.
  execFileSync("codesign", ["--verify", "--strict", resolve(root, "..")]);
});

test("packaged server and stdio relay run in a clean home with HTTP disabled", { timeout: 15000 }, async t => {
  const home = await mkdtemp("/tmp/mysterium-poc-");
  const options = { cwd, env: { ...env, HOME: home } };
  const worker = spawn(node, ["dist/desktop/main.js"], options);
  const exit = once(worker, "exit");
  const reportMemory = label => {
    const rss = Number(execFileSync("ps", ["-o", "rss=", "-p", String(worker.pid)], { encoding: "utf8" }));
    t.diagnostic(label + " server RSS: " + (rss / 1024).toFixed(1) + " MiB");
  };
  const events = createInterface({ input: worker.stdout })[Symbol.asyncIterator]();
  const clients = [];
  t.after(async () => {
    await Promise.all(clients.map(client => client.close()));
    worker.stdin.end();
    await exit;
    await rm(home, { force: true, recursive: true });
  });
  worker.stdin.write(JSON.stringify({ key: randomBytes(32).toString("base64") }) + "\n");
  assert.equal((await events.next()).value, "ready");
  assert.equal((await events.next()).value, "missing");
  reportMemory("Idle");
  for (let i = 0; i < 2; i++) {
    const client = new Client({ name: "package-test", version: "1" });
    clients.push(client);
    await client.connect(new StdioClientTransport({ command: join(root, "MacOS/mysterium"), ...options }));
    assert.equal(client.getServerVersion().version, metadata.version);
    assert.deepEqual((await client.listTools()).tools.map(tool => tool.name).sort(), EXPECTED_TOOLS);
    const result = await client.callTool({ name: "mysterium_list_library", arguments: {} });
    assert.ok(result.isError);
    assert.match(result.content[0].text, /menu bar/);
    assert.equal((await events.next()).value, "clients " + (i + 1));
  }
  reportMemory("Two connected clients");
  worker.stdin.write("forget\n");
  assert.equal((await events.next()).value, "clients 1");
  assert.equal((await events.next()).value, "clients 0");
  assert.equal((await events.next()).value, "missing");
});

test("packaged HTTP settings enable a loopback client using a separate credential", { timeout: 15000 }, async t => {
  const home = await mkdtemp("/tmp/mysterium-http-");
  const probe = createServer().listen(0, "127.0.0.1");
  await once(probe, "listening");
  const port = probe.address().port;
  await new Promise(resolve => probe.close(resolve));
  const worker = spawn(node, ["dist/desktop/main.js"], { cwd, env: { ...env, HOME: home } });
  const exit = once(worker, "exit");
  const events = createInterface({ input: worker.stdout })[Symbol.asyncIterator]();
  const client = new Client({ name: "package-http", version: "1" });
  t.after(async () => {
    await client.close();
    worker.stdin.end();
    await exit;
    await rm(home, { force: true, recursive: true });
  });
  const token = randomBytes(32).toString("base64");
  worker.stdin.write(JSON.stringify({ key: randomBytes(32).toString("base64"), http: { port, token } }) + "\n");
  assert.equal((await events.next()).value, "ready");
  const transport = new StreamableHTTPClientTransport(new URL("http://127.0.0.1:" + port + "/mcp"), {
    requestInit: { headers: { authorization: "Bearer " + token } },
  });
  await client.connect(transport);
  assert.deepEqual((await client.listTools()).tools.map(tool => tool.name).sort(), EXPECTED_TOOLS);
  await transport.terminateSession();
});

test("isolated login cleans up on cancellation and its start page supports automatic and manual navigation", { timeout: 25000 }, async t => {
  const home = await mkdtemp("/tmp/mysterium-login-");
  t.after(() => rm(home, { force: true, recursive: true }));
  // Capture only the launch arguments of a synthetic browser. No sign-in or external requests.
  const stub = join(home, "fake-browser");
  await writeFile(stub, `#!/bin/sh
printf '%s\\n' "$@" > "$HOME/args"
mv "$HOME/args" "$HOME/started"
exec sleep 15
`, { mode: 0o700 });
  const child = spawn(join(root, "MacOS/mysterium"), ["--login", stub], {
    cwd, env: { ...env, HOME: home, TMPDIR: home }, stdio: ["pipe", "pipe", "ignore", "pipe"],
  });
  const exit = once(child, "close");
  let count = 0;
  for (const pipe of [child.stdout, child.stdio[3]]) pipe.on("data", bytes => { count += bytes.length; });
  const started = join(home, "started");
  for (let i = 0; i < 100 && !existsSync(started); i++) await delay(20);
  let html, profile;
  try {
    const args = (await readFile(started, "utf8")).trim().split("\n");
    assert.match(args[0], /^--user-data-dir=/);
    profile = args[0].slice("--user-data-dir=".length);
    assert.ok(profile.startsWith(home + "/mysterium-browser-"));
    assert.doesNotMatch(args.join(" "), /remote-debugging|enable-automation|headless/);
    const path = fileURLToPath(args.at(-1));
    assert.equal(path, join(profile, "mysterium-start.html"));
    html = await readFile(path, "utf8");
  } finally {
    child.stdin.end();
    assert.equal((await exit)[0], 1);
  }
  assert.equal(count, 0);
  assert.ok(!existsSync(profile));

  // Test both paths with a completely local stand-in for the destination.
  const url = "https://www.dndbeyond.com/login";
  assert.equal(html.split(url).length, 3);
  const target = "http://127.0.0.1/synthetic-login";
  const fixture = join(home, "start.html");
  const browser = await chromium.launch({ headless: true });
  t.after(() => browser.close());
  for (const manual of [false, true]) {
    const page = await browser.newPage();
    let requests = 0;
    await page.route("**/*", async route => {
      if (route.request().url() === pathToFileURL(fixture).href) return route.continue();
      if (route.request().url() !== target) return route.abort();
      requests++;
      return route.fulfill({ contentType: "text/html", body: "<h1>Local sign-in</h1>" });
    });
    const safe = html.replaceAll(url, target);
    await writeFile(fixture, manual ? safe.replace(/<meta http-equiv="refresh"[^>]+>/, "") : safe);
    await page.goto(pathToFileURL(fixture).href);
    if (manual) await page.getByRole("link", { name: "continue to D&D Beyond" }).click({ timeout: 2000 });
    await page.waitForURL(target, { timeout: 3000 });
    assert.equal(await page.locator("h1").textContent(), "Local sign-in");
    assert.equal(requests, 1);
    await page.close();
  }
});

test("setup keeps the reviewed Unicode spelling and rejects an unrelated command", async t => {
  const home = await realpath(await mkdtemp("/tmp/mysterium-setup-"));
  t.after(() => rm(home, { recursive: true, force: true }));
  const folder = join(home, 'Éditions "Local"');
  await mkdir(folder);
  const runtime = join(folder, "node");
  const relay = join(folder, "mysterium");
  await copyFile(node, runtime);
  await copyFile(join(root, "MacOS/mysterium"), relay);
  const setup = (command, action, revision) => JSON.parse(execFileSync(runtime, ["dist/desktop/client-setup.js"], {
    cwd, env: { ...env, HOME: home }, encoding: "utf8", timeout: 5000,
    input: JSON.stringify({ client: "claude-desktop", action, revision, command }),
  }));
  assert.throws(() => setup(runtime, "inspect"));
  for (const form of ["NFC", "NFD"]) {
    const reviewed = relay.normalize(form);
    const first = setup(reviewed, "inspect");
    const added = setup(reviewed, "configure", first.revision);
    const entry = JSON.parse(await readFile(added.file, "utf8")).mcpServers.mysterium;
    assert.deepEqual(entry, { command: reviewed, args: [] });
    assert.equal(setup(reviewed, "remove", added.revision).state, "missing");
  }
});

test("the installed menu owns the server reached through the installed Go relay", { timeout: 20000 }, async t => {
  const home = await mkdtemp("/tmp/mysterium-startup-");
  const workerHome = join(home, "probe");
  const menu = spawn(join(root, "MacOS/MysteriumMenu"), ["--check-server"], {
    cwd, env: { ...env, HOME: home, CFFIXED_USER_HOME: home, TMPDIR: home },
  });
  const exit = once(menu, "exit");
  const client = new Client({ name: "installed-menu", version: "1" });
  t.after(async () => {
    menu.stdin.end();
    await client.close();
    await exit;
    await rm(home, { recursive: true, force: true });
  });
  const events = createInterface({ input: menu.stdout })[Symbol.asyncIterator]();
  const line = (await events.next()).value;
  assert.match(line, /^Ready [0-9]+$/);
  const pid = line.split(" ")[1];
  const owner = execFileSync("ps", ["-o", "ppid=", "-p", pid], { encoding: "utf8" });
  assert.equal(Number(owner), menu.pid);
  const syntheticHome = await realpath(workerHome);
  function setup(action, revision) {
    return JSON.parse(execFileSync(node, ["dist/desktop/client-setup.js"], {
      cwd, env: { ...env, HOME: syntheticHome }, encoding: "utf8", timeout: 5000,
      input: JSON.stringify({ client: "claude-desktop", action, revision, command: join(root, "MacOS/mysterium") }),
    }));
  }
  const review = setup("inspect");
  assert.equal(review.state, "missing");
  assert.equal(review.file, join(syntheticHome, "Library/Application Support/Claude/claude_desktop_config.json"));
  const configured = setup("configure", review.revision);
  const { command, args } = JSON.parse(await readFile(configured.file, "utf8")).mcpServers.mysterium;
  assert.equal(command, join(root, "MacOS/mysterium"));
  assert.equal(await realpath(command), await realpath(join(root, "MacOS/mysterium")));
  assert.deepEqual(args, []);
  await client.connect(new StdioClientTransport({ command, args, cwd, env: { ...env, HOME: workerHome } }));
  assert.equal(setup("remove", configured.revision).state, "missing");
  assert.deepEqual((await client.listTools()).tools.map(tool => tool.name).sort(), EXPECTED_TOOLS);
  const resources = (await client.listResources()).resources;
  assert.equal(resources.length, 2);
  for (const { uri } of resources) {
    const { contents } = await client.readResource({ uri });
    assert.match(contents[0].text, /<!doctype html/i);
  }
  const result = await client.callTool({ name: "mysterium_list_library", arguments: {} });
  assert.equal(result.isError, true);
  assert.match(result.content[0].text, /menu bar/);
  const disconnected = Promise.withResolvers();
  client.onclose = disconnected.resolve;
  menu.stdin.end();
  assert.deepEqual(await exit, [0, null]);
  await disconnected.promise;
  assert.ok(!existsSync(join(workerHome, ".config/mysterium/desktop/mcp.sock")));
});

test("menu death releases the child, a live endpoint is protected and a stale socket recovers", { timeout: 20000 }, async t => {
  const home = await mkdtemp("/tmp/mysterium-startup-");
  const workerHome = join(home, "probe");
  const socket = join(workerHome, ".config/mysterium/desktop/mcp.sock");
  const menu = spawn(join(root, "MacOS/MysteriumMenu"), ["--check-server"], {
    cwd, env: { ...env, HOME: home, CFFIXED_USER_HOME: home, TMPDIR: home },
  });
  const exit = once(menu, "exit");
  const children = [];
  t.after(async () => {
    menu.stdin.end();
    await exit;
    for (const child of children) {
      child.process.stdin.end();
      await child.exit;
    }
    await rm(home, { recursive: true, force: true });
  });
  const events = createInterface({ input: menu.stdout })[Symbol.asyncIterator]();
  const line = (await events.next()).value;
  assert.match(line, /^Ready [0-9]+$/);
  const pid = Number(line.split(" ")[1]);
  assert.equal(Number(execFileSync("ps", ["-o", "ppid=", "-p", String(pid)])), menu.pid);
  const start = () => {
    const proc = spawn(node, ["dist/desktop/main.js"], { cwd, env: { ...env, HOME: workerHome } });
    const child = { process: proc, exit: once(proc, "exit"),
      events: createInterface({ input: proc.stdout })[Symbol.asyncIterator]() };
    children.push(child);
    proc.stdin.write(JSON.stringify({ key: randomBytes(32).toString("base64") }) + "\n");
    return child;
  };

  // Exercise real menu death independently of the race with a new owner.
  menu.kill("SIGKILL");
  await exit;
  for (let i = 0; i < 100 && existsSync(socket); i++) await delay(25);
  assert.ok(!existsSync(socket));

  const interrupted = start();
  assert.equal((await interrupted.events.next()).value, "ready");
  const contender = start();
  assert.equal((await contender.events.next()).done, true);
  assert.deepEqual(await contender.exit, [1, null]);
  assert.ok(existsSync(socket));
  interrupted.process.kill("SIGKILL");
  await interrupted.exit;
  assert.ok(existsSync(socket));
  const recovered = start();
  assert.equal((await recovered.events.next()).value, "ready");
  assert.equal((await recovered.events.next()).value, "missing");
  recovered.process.stdin.end();
  assert.deepEqual(await recovered.exit, [0, null]);
});

test("after owner death, a new menu can claim the lock but cannot replace a draining server",
  { timeout: 20000 }, async t => {
    const home = await mkdtemp("/tmp/mysterium-startup-");
    const options = { env: { ...env, HOME: home, CFFIXED_USER_HOME: home, TMPDIR: home } };
    const hold = join(home, "hold");
    const socket = join(home, ".config/mysterium/desktop/mcp.sock");
    const menu = spawn(resolve("bin/menu-check"), [root, "drain", home], options);
    const exited = once(menu, "exit");
    t.after(async () => {
      await rm(hold, { force: true });
      if (menu.exitCode === null && !menu.signalCode) menu.kill();
      await exited;
      await rm(home, { recursive: true, force: true });
    });
    const events = createInterface({ input: menu.stdout })[Symbol.asyncIterator]();
    const line = (await events.next()).value;
    assert.match(line, /^Ready [0-9]+$/);
    const pid = line.split(" ")[1];
    assert.equal(Number(execFileSync("ps", ["-o", "ppid=", "-p", pid])), menu.pid);
    const inode = (await stat(socket)).ino;
    await writeFile(hold, "");
    menu.kill("SIGKILL");
    await exited;
    for (let i = 0; i < 100 && !existsSync(join(home, "draining")); i++) await delay(20);
    assert.ok(existsSync(join(home, "draining")));
    const opened = execFileSync(join(root, "MacOS/MysteriumMenu"), ["--check-startup"],
      { ...options, encoding: "utf8", timeout: 5000 });
    assert.match(opened, /welcome window ready/);
    const launch = async () => {
      const worker = spawn(node, ["dist/desktop/main.js"], { ...options, cwd });
      const exit = once(worker, "exit");
      worker.stdin.end(JSON.stringify({ key: randomBytes(32).toString("base64") }) + "\n");
      return exit;
    };
    assert.deepEqual(await launch(), [1, null]);
    assert.equal((await stat(socket)).ino, inode);
    await rm(hold);
    for (let i = 0; i < 100 && existsSync(socket); i++) await delay(20);
    assert.ok(!existsSync(socket));
    assert.deepEqual(await launch(), [0, null]);
  });

test("menu reviews settings, restarts both transports, rotates credentials and recovers after a port conflict",
  { timeout: 45000 }, async t => {
    const home = await realpath(await mkdtemp("/tmp/myst-restart-"));
    t.after(() => rm(home, { recursive: true, force: true }));
    const reservations = await Promise.all([0, 1, 2].map(async () => {
      const server = createServer(socket => socket.destroy()).listen(0, "127.0.0.1");
      t.after(() => server.close());
      await once(server, "listening");
      return server;
    }));
    const ports = reservations.map(server => server.address().port);
    const release = i => new Promise(resolve => reservations[i].close(resolve));
    const options = { env: { ...env, HOME: home, CFFIXED_USER_HOME: home, TMPDIR: home } };
    const menu = spawn(resolve("bin/menu-check"), [root, "restart", home, ...ports.map(String)], {
      ...options, stdio: ["pipe", "pipe", "inherit"],
    });
    const exit = once(menu, "exit");
    const lines = createInterface({ input: menu.stdout })[Symbol.asyncIterator]();
    const clients = [];
    t.after(async () => {
      menu.stdin.end();
      if (menu.exitCode === null && !menu.signalCode) menu.kill();
      await exit;
      await Promise.allSettled(clients.map(client => client.close()));
    });
    const expect = async name => assert.equal((await lines.next()).value, name);
    const advance = name => menu.stdin.write(name + "\n");
    const url = i => new URL("http://127.0.0.1:" + ports[i] + "/mcp");
    const headers = n => ({ authorization: "Bearer " + Buffer.alloc(32, n).toString("base64") });
    async function connect(i, key = 8) {
      const client = new Client({ name: "restart", version: "1" });
      clients.push(client);
      const transport = i === undefined ?
        new StdioClientTransport({ command: join(root, "MacOS/mysterium"), ...options }) :
        new StreamableHTTPClientTransport(url(i), { requestInit: { headers: headers(key) } });
      await client.connect(transport);
      assert.equal((await client.listResources()).resources.length, 2);
      return { client, transport };
    }
    await expect("stdio");
    const relay = await connect();
    const disconnected = Promise.withResolvers();
    relay.client.onclose = disconnected.resolve;
    await release(0);
    advance("stdio");
    await expect("enabled");
    await disconnected.promise;
    await connect(0);
    await release(1);
    advance("enabled");
    await expect("moved");
    await assert.rejects(fetch(url(0)), /fetch failed/);
    const old = await connect(1);
    advance("moved");
    await expect("rotated");
    const remove = credential => fetch(url(1), { method: "DELETE",
      headers: { ...headers(credential), "mcp-session-id": old.transport.sessionId } });
    assert.equal((await remove(8)).status, 401);
    assert.equal((await remove(9)).status, 404);
    await connect(1, 9);
    advance("rotated");
    await expect("conflict");
    assert.ok(reservations[2].listening);
    await release(2);
    advance("conflict");
    await expect("recovered");
    await connect(2, 9);
    advance("recovered");
    await expect("disabled");
    await assert.rejects(fetch(url(2)), /fetch failed/);
    await connect();
    advance("disabled");
    assert.deepEqual(await exit, [0, null]);
  });
