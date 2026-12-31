import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { checkBrowserTools } from "./support/browser-tools.mjs";
import { captureStderr, withFailureDiagnostics } from "./support/failure-diagnostics.mjs";

test("stdio exercises every MCP tool against synthetic pages in Chromium", { timeout: 120_000 }, async (t) => {
  const transport = new StdioClientTransport({
    command: process.execPath,
    args: [fileURLToPath(new URL("fixtures/synthetic-mcp-server.mjs", import.meta.url)), "--headless"],
    stderr: "pipe",
  });
  const diagnostics = captureStderr(transport);
  const client = new Client({ name: "mysterium-browser-test", version: "1.0.0" });
  client.registerCapabilities({
    extensions: {
      "io.modelcontextprotocol/ui": { mimeTypes: ["text/html;profile=mcp-app"] },
    },
  });
  t.after(() => client.close());
  await withFailureDiagnostics("browser-backed stdio MCP", diagnostics, async () => {
    await client.connect(transport);
    await checkBrowserTools(client);
  });
});

test("standalone MCP starts without the app and explains missing external session state", { timeout: 15000 }, async t => {
  const home = await mkdtemp(join(tmpdir(), "mysterium-host-"));
  const client = new Client({ name: "host-check", version: "1" });
  t.after(async () => {
    await client.close();
    await rm(home, { recursive: true, force: true });
  });
  await client.connect(new StdioClientTransport({
    command: process.execPath,
    args: [fileURLToPath(new URL("../dist/index.js", import.meta.url))],
    env: { HOME: home, MYSTERIUM_SESSION_PATH: join(home, "session.json") },
    stderr: "pipe",
  }));
  const result = await client.callTool({ name: "mysterium_list_characters", arguments: {} });
  assert.equal(result.isError, true);
  assert.match(result.content[0].text, /MYSTERIUM_SESSION_PATH/);
  assert.doesNotMatch(result.content[0].text, /mysterium-auth/);
  assert.ok(!result.content[0].text.includes(home));
});
