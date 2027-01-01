import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import { mkdir, mkdtemp, readFile, realpath, rm, stat, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { applyClient, inspectClient } from "artificium-clients";
import { serveLocal } from "../dist/desktop/transports.js";

async function temporary(t) {
  const home = await mkdtemp(join(await realpath(tmpdir()), "myst-client-"));
  t.after(() => rm(home, { recursive: true, force: true }));
  return home;
}

for (const client of ["codex", "claude-desktop", "claude-code"]) {
  test(client + " preserves unrelated settings and rejects stale, unsafe or unapproved changes", async t => {
    const home = await temporary(t);
    const project = join(home, "Sample Project");
    const codexHome = join(home, "Custom Codex");
    await mkdir(project);
    const target = client === "claude-code" ? { client, project } : { client, home, codexHome };
    const command = '/Applications/Éditions "Local"/Mysterium.app/Contents/MacOS/mysterium';
    const setup = { ...target, name: "mysterium", connection: { transport: "stdio", command,
      ...(client === "codex" ? {} : { args: [] }) } };
    const recovery = join(home, "private");
    const inspect = () => inspectClient(setup);
    const apply = (action, review = inspect()) => applyClient(setup, review.revision, action, recovery);
    const first = inspect();
    assert.equal(first.state, "missing");
    if (client === "codex") assert.equal(first.file, join(codexHome, "config.toml"));
    const { file } = first;
    assert.equal(apply("configure").state, "configured");
    assert.equal(apply("configure").backup, undefined);
    const configured = inspect();
    const peer = client === "codex" ? '# Keep this\n[mcp_servers.peer]\ncommand = "/keep" # other\n' :
      '{"mcpServers":{"peer":{"command":"/keep"}}}';
    await writeFile(file, peer);
    assert.throws(() => apply("remove", configured));
    await writeFile(recovery, "blocked");
    assert.throws(() => apply("configure"));
    assert.equal(await readFile(file, "utf8"), peer);
    await rm(recovery);
    const { backup } = apply("configure");
    assert.equal(await readFile(backup, "utf8"), peer);
    assert.equal((await stat(backup)).mode & 0o777, 0o600);
    const original = await readFile(file, "utf8");
    const edited = original.replace("Mysterium.app", "Other.app");
    await writeFile(file, edited);
    assert.equal(inspect().state, "different");
    for (const action of ["remove", "configure"]) assert.throws(() => apply(action));
    assert.equal(await readFile(file, "utf8"), edited);
    assert.equal(apply("replace").state, "configured");
    assert.equal(apply("remove").state, "missing");
    const remaining = await readFile(file, "utf8");
    assert.match(remaining, /keep/);
    if (client === "codex") assert.match(remaining, /# other/);
    await writeFile(file, "{");
    assert.throws(inspect);
    assert.equal(await readFile(file, "utf8"), "{");
    await writeFile(file, "");
    if (client === "codex") {
      assert.equal(inspect().state, "missing");
    } else {
      assert.throws(inspect);
      assert.throws(() => apply("configure", first));
    }
    assert.equal((await stat(file)).size, 0);
  });
}

test("synthetic HTTP variables work independently and removal respects transport changes", async t => {
  const home = await temporary(t);
  const token = randomBytes(32).toString("base64");
  const service = await serveLocal({ socket: join(home, "s"), http: { port: 0, token },
    client: () => ({ close() {}, execute() { assert.fail(); } }) });
  t.after(() => service.close());
  const project = join(home, "project");
  await mkdir(project);
  const recovery = join(home, "backups");
  const variables = { MYSTERIUM_TEST_TOKEN: token };
  for (const client of ["codex", "claude-code"]) {
    const setup = { client, project, home, name: "mysterium", connection: { transport: "stdio", command: "/relay" } };
    const apply = (action, review = inspectClient(setup)) => applyClient(setup, review.revision, action, recovery);
    const old = apply("configure");
    setup.connection = { transport: "http", port: service.address.port, bearerTokenEnvVar: "MYSTERIUM_TEST_TOKEN" };
    assert.throws(() => apply("replace", old));
    const http = apply("replace");
    const text = await readFile(http.file, "utf8");
    assert.ok(!text.includes(token));
    const entry = client === "codex" ? null : JSON.parse(text).mcpServers.mysterium;
    const url = entry?.url ?? text.match(/url\s*=\s*["']([^"']+)/)[1];
    assert.equal(url, "http://127.0.0.1:" + service.address.port + "/mcp");
    const variable = entry ? entry.headers.Authorization.match(/^Bearer \$\{(\w+)\}$/)[1] :
      text.match(/bearer_token_env_var\s*=\s*["'](\w+)/)[1];
    const response = await fetch(url, { method: "POST", headers: {
      authorization: "Bearer " + variables[variable], accept: "application/json, text/event-stream",
      "content-type": "application/json",
    }, body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "initialize", params: {
      protocolVersion: "2025-11-25", clientInfo: { name: "local", version: "1" }, capabilities: {},
    } }) });
    assert.equal(response.status, 200);
    assert.ok(response.headers.has("mcp-session-id"));
    await response.text();
    const stdio = { ...setup, connection: { transport: "stdio", command: "/relay" } };
    assert.throws(() => applyClient(stdio, inspectClient(stdio).revision, "remove", recovery));
    assert.equal(apply("remove", http).state, "missing");
  }
});
