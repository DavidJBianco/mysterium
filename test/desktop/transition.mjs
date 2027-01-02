// Local only. Use a trusted earlier Mysterium DMG with the offline startup probe.
// All executable copies and settings live under disposable paths.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { once } from "node:events";
import { existsSync } from "node:fs";
import { mkdtemp, readFile, realpath, rename, rm } from "node:fs/promises";
import { join, resolve } from "node:path";
import { createInterface } from "node:readline";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { EXPECTED_TOOLS } from "../support/tool-manifest.mjs";

const target = process.argv[2];
assert.ok(["test-upgrade", "test-rollback"].includes(target));
assert.ok(process.env.PREVIOUS_DMG, "Set PREVIOUS_DMG to a trusted older Mysterium.dmg with its .sha256 file");
const image = await realpath(process.env.PREVIOUS_DMG);
const expected = (await readFile(image + ".sha256", "utf8")).trim().split(/\s+/)[0];
assert.equal(createHash("sha256").update(await readFile(image)).digest("hex"), expected);
const home = await mkdtemp("/tmp/mysterium-startup-");
const stage = await mkdtemp("/private/tmp/myst-upgrade-");
const mount = join(stage, "volume");
const installed = join(stage, 'Éditions "Local".app');
const previous = join(stage, "previous.app");
const candidate = resolve("bin/desktop/Mysterium.app");
const env = { HOME: home, CFFIXED_USER_HOME: home, TMPDIR: home, PATH: "/usr/bin:/bin" };
const run = (command, ...args) => execFileSync(command, args, { env, encoding: "utf8", timeout: 60000 });
const menu = app => join(app, "Contents/MacOS/MysteriumMenu");
const relay = join(installed, "Contents/MacOS/mysterium");
let registration;
async function probe(phase, contender) {
  run("codesign", "--verify", "--strict", installed);
  const contents = join(installed, "Contents");
  const identity = JSON.parse(await readFile(join(contents, "Resources/package.json"), "utf8"));
  assert.equal(identity.name, "mysterium");
  assert.ok((await readFile(menu(installed))).includes("--check-startup"), "Earlier menu lacks the safe startup probe");
  assert.match(run(menu(installed), "--check-startup"), /welcome window ready/);

  // Use the current native harness with its substitute Keychain for both
  // installed workers. Exercise the other shipped menu as a lock contender.
  const owner = spawn(resolve("bin/menu-check"), [contents, "transition", home, phase],
    { env, stdio: ["pipe", "pipe", "inherit"], timeout: 30000, killSignal: "SIGKILL" });
  const exit = once(owner, "exit");
  const client = new Client({ name: "upgrade", version: "1" });
  try {
    const lines = createInterface({ input: owner.stdout })[Symbol.asyncIterator]();
    assert.equal((await lines.next()).value, "Running");
    assert.equal(run(menu(contender), "--check-startup").trim(), "");
    const settings = JSON.parse(await readFile(registration.file, "utf8"));
    assert.deepEqual(settings.mcpServers.mysterium, { command: relay, args: [] });
    const { command, args } = settings.mcpServers.mysterium;
    await client.connect(new StdioClientTransport({ command, args, cwd: stage, env }));
    assert.equal(client.getServerVersion().version, identity.version);
    assert.deepEqual((await client.listTools()).tools.map(tool => tool.name).sort(), EXPECTED_TOOLS);
    const { resources } = await client.listResources();
    assert.equal(resources.length, 2);
    for (const { uri } of resources) {
      const reply = await client.readResource({ uri });
      assert.match(reply.contents[0].text, /<!doctype html/i);
    }
  } finally {
    owner.stdin.end();
    await client.close();
    assert.deepEqual(await exit, [0, null]);
  }
  assert.ok(!existsSync(join(home, ".config/mysterium/desktop/mcp.sock")));
  console.log(phase, identity.version, "build", identity.macOSBuild, "preferences, lock, relay and viewers passed");
}

let mounted = false;
try {
  run("hdiutil", "attach", "-readonly", "-nobrowse", "-mountpoint", mount, image);
  mounted = true;
  run("ditto", join(mount, "Mysterium.app"), installed);
  run("hdiutil", "detach", mount);
  mounted = false;
  // Seed the previous install's manual registration at the stable app path.
  const { applyClient, inspectClient } = await import("artificium-clients");
  const setup = { client: "claude-desktop", home: await realpath(home), name: "mysterium",
    connection: { transport: "stdio", command: relay, args: [] } };
  registration = applyClient(setup, inspectClient(setup).revision, "configure", join(stage, "backups"));
  await probe("first", candidate);
  await rename(installed, previous);
  run("ditto", candidate, installed);
  assert.equal(inspectClient(setup).state, "configured");
  await probe(target === "test-upgrade" ? "last" : "upgraded", previous);
  if (target === "test-rollback") {
    await rename(installed, join(stage, "candidate.app"));
    await rename(previous, installed);
    await probe("last", candidate);
  }
  assert.equal(inspectClient(setup).state, "configured");
} finally {
  if (mounted) run("hdiutil", "detach", mount);
  await rm(stage, { recursive: true, force: true });
  await rm(home, { recursive: true, force: true });
}
