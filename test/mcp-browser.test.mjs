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
