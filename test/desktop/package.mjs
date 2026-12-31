import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { randomBytes } from "node:crypto";
import { once } from "node:events";
import { existsSync } from "node:fs";
import { setTimeout as delay } from "node:timers/promises";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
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

test("the installed app retains the release label and numeric Apple versions", () => {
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
  assert.ok((await readFile(join(cwd, "Menu.svg"))).equals(await readFile("companion/artwork/Menu.svg")));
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
