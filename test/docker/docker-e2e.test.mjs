import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import test from "node:test";

import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StdioClientTransport } from "@modelcontextprotocol/sdk/client/stdio.js";
import { checkBrowserTools } from "../support/browser-tools.mjs";
import { captureStderr, withFailureDiagnostics } from "../support/failure-diagnostics.mjs";

const image = process.env.MYSTERIUM_TEST_IMAGE ?? "mysterium:test";
const repositoryRoot = fileURLToPath(new URL("../..", import.meta.url));
const testRoot = fileURLToPath(new URL("..", import.meta.url));

async function connectDockerClient(t, args, containerName) {
  const transport = new StdioClientTransport({
    command: "docker",
    args,
    cwd: repositoryRoot,
    stderr: "pipe",
  });
  const diagnostics = captureStderr(transport);
  const client = new Client({ name: "mysterium-docker-test", version: "1.0.0" });
  client.registerCapabilities({
    extensions: {
      "io.modelcontextprotocol/ui": { mimeTypes: ["text/html;profile=mcp-app"] },
    },
  });
  t.after(async () => {
    await client.close();
    spawnSync("docker", ["rm", "--force", containerName], { stdio: "ignore" });
  });
  await withFailureDiagnostics("Docker MCP connection", diagnostics, () => client.connect(transport));
  return { client, diagnostics };
}

test("production image returns the host authentication instruction when session state is missing", { timeout: 30_000 }, async (t) => {
  const containerName = `mysterium-test-missing-auth-${process.pid}`;
  const { client, diagnostics } = await connectDockerClient(t, [
    "run", "--rm", "--name", containerName, "--interactive", "--network", "none", image,
  ], containerName);
  await withFailureDiagnostics("missing Docker authentication", diagnostics, async () => {
    const result = await client.callTool({ name: "mysterium_list_characters", arguments: {} });
    assert.equal(result.isError, true);
    assert.match(result.content[0].text, /mysterium-auth login/);
  });
});

test("production image executes synthetic browser-backed MCP calls", { timeout: 120_000 }, async (t) => {
  const containerName = `mysterium-test-browser-${process.pid}`;
  const { client, diagnostics } = await connectDockerClient(t, [
    "run",
    "--rm",
    "--name",
    containerName,
    "--interactive",
    "--network",
    "none",
    "--mount",
    `type=bind,src=${testRoot},dst=/app/test,readonly`,
    "--entrypoint",
    "tini",
    image,
    "--",
    "xvfb-run",
    "-a",
    "--server-args=-screen 0 1280x1024x24",
    "node",
    "/app/test/fixtures/synthetic-mcp-server.mjs",
  ], containerName);

  await withFailureDiagnostics("browser-backed Docker MCP", diagnostics, () => checkBrowserTools(client));
});
