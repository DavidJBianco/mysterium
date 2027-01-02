import assert from "node:assert/strict";
import { createHash, randomBytes } from "node:crypto";
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { request } from "node:http";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";
import { connect } from "node:net";
import { join, resolve } from "node:path";
import test from "node:test";
import { gunzipSync } from "node:zlib";
import Ajv from "ajv/dist/2020.js";
import { Client, StreamableHTTPClientTransport } from "@modelcontextprotocol/client";
import { StdioClientTransport } from "@modelcontextprotocol/client/stdio";
import { StdioServerTransport } from "@modelcontextprotocol/server/stdio";
import { serveLocal } from "../dist/desktop/transports.js";
import { EXPECTED_TOOLS } from "./support/tool-manifest.mjs";

const info = { name: "offline", version: "1" };
const capabilities = { extensions: { "io.modelcontextprotocol/ui": { mimeTypes: ["text/html;profile=mcp-app"] } } };
const modern = { pin: "2026-07-28" };
const initialize = protocolVersion => JSON.stringify({
  jsonrpc: "2.0", id: 1, method: "initialize", params: { clientInfo: info, protocolVersion, capabilities },
});
const pdf = Buffer.from("%PDF-1.7 synthetic");
const exportPdf = client => client.callTool({ name: "mysterium_export_character_pdf", arguments: { character_id: "1" } });
const read = (client, url) => client.callTool({ name: "read_pdf_bytes", arguments: { url } });

async function fixture(t, beforeExport = async () => {}, bytes = pdf) {
  const home = await mkdtemp("/tmp/myst-host-");
  const socket = join(home, "mcp.sock");
  const token = randomBytes(32).toString("base64");
  const counts = [], clients = [], wires = [];
  let opened = 0, closed = 0;
  const service = await serveLocal({
    socket, http: { port: 0, token }, count: n => counts.push(n),
    client() {
      opened++;
      return {
        async execute(name) {
          assert.equal(name, "acquireCharacterPdf");
          await beforeExport();
          return { bytes, filename: "test.pdf", title: "test", mimeType: "application/pdf",
            totalBytes: bytes.length, sha256: createHash("sha256").update(bytes).digest("hex") };
        },
        close() { closed++; },
      };
    },
  });
  const url = new URL("http://127.0.0.1:" + service.address.port + "/mcp");
  const headers = { authorization: "Bearer " + token, accept: "application/json, text/event-stream",
    "content-type": "application/json" };
  async function disconnect() {
    for (const wire of wires.splice(0)) wire.destroy();
    await Promise.all(clients.splice(0).map(client => client.close()));
  }
  t.after(async () => {
    await service.close();
    await disconnect();
    await rm(home, { recursive: true, force: true });
    assert.equal(opened, closed);
  });
  async function open(kind, mode) {
    const client = new Client(info, { capabilities, ...(mode && { versionNegotiation: { mode } }) });
    clients.push(client);
    let transport;
    if (kind === "http") {
      transport = new StreamableHTTPClientTransport(url, { requestInit: { headers: { authorization: headers.authorization } } });
    } else {
      const wire = connect(socket);
      wires.push(wire);
      await once(wire, "connect");
      transport = new StdioServerTransport(wire, wire);
    }
    await client.connect(transport);
    return { client, transport };
  }
  const post = body => fetch(url, { method: "POST", headers, body });
  return { service, open, post, counts, headers, url, socket, disconnect,
    readers: () => opened, active: () => opened - closed };
}

test("standalone stdio serves legacy and modern discovery without a desktop or account", { timeout: 15000 }, async t => {
  const home = await mkdtemp("/tmp/myst-stdio-");
  t.after(() => rm(home, { recursive: true, force: true }));
  for (const mode of [undefined, "auto", modern]) {
    const client = new Client(info, mode ? { versionNegotiation: { mode } } : {});
    try {
      await client.connect(new StdioClientTransport({ command: process.execPath, args: [resolve("dist/index.js")],
        env: { HOME: home, PATH: process.env.PATH }, stderr: "ignore" }));
      assert.equal(client.getProtocolEra(), mode ? "modern" : "legacy");
      const { tools } = await client.listTools();
      assert.deepEqual(tools.map(t => t.name).sort(), EXPECTED_TOOLS);
      const validator = new Ajv();
      for (const tool of tools) {
        for (const schema of [tool.inputSchema, tool.outputSchema].filter(Boolean)) {
          assert.ok(validator.validateSchema(schema), tool.name + " " + validator.errorsText());
        }
      }
      assert.equal((await client.listResources()).resources.length, 2);
      assert.equal((await exportPdf(client)).isError, true);
    } finally { await client.close(); }
  }
});

test("automatic HTTP stays stateful, stdio discovery keeps one reader and PDF handles never transfer", { timeout: 15000 }, async t => {
  const f = await fixture(t);
  await assert.rejects(f.open("http", modern), /negotiation|version/i);
  assert.equal(f.readers(), 0);
  const clients = [];
  for (const [kind, mode] of [["http"], ["http", "auto"], ["stdio", "auto"], ["stdio", modern], ["stdio", "legacy"]]) {
    const { client, transport } = await f.open(kind, mode);
    if (kind === "http") assert.ok(transport.sessionId);
    assert.equal(client.getProtocolEra(), kind === "stdio" && mode !== "legacy" ? "modern" : "legacy");
    assert.deepEqual((await client.listTools()).tools.map(t => t.name).sort(), EXPECTED_TOOLS);
    const result = await exportPdf(client);
    assert.ok(!result.isError, result.content[0].text);
    assert.deepEqual(gunzipSync(Buffer.from(result._meta.pdf.data, "base64")), pdf);
    const { url } = result.structuredContent;
    assert.equal((await read(client, url)).structuredContent.bytes, pdf.toString("base64"));
    for (const other of clients) {
      assert.equal((await read(other.client, url)).isError, true);
      assert.equal((await read(client, other.url)).isError, true);
    }
    clients.push({ client, url });
    assert.equal(f.readers(), clients.length);
  }
});

test("legacy revisions retain their session and share twelve slots with stdio", { timeout: 15000 }, async t => {
  const f = await fixture(t);
  const { client } = await f.open("stdio", "legacy");
  const sessions = [];
  for (let i = 0; i < 11; ++i) {
    const version = ["2025-03-26", "2025-06-18", "2025-11-25"][i % 3];
    const response = await f.post(initialize(version));
    assert.equal(response.status, 200);
    assert.equal((await response.json()).result.protocolVersion, version);
    const id = response.headers.get("mcp-session-id");
    assert.ok(id);
    const headers = { ...f.headers, "mcp-session-id": id, "mcp-protocol-version": version };
    const list = await fetch(f.url, { method: "POST", headers,
      body: JSON.stringify({ jsonrpc: "2.0", id: 2, method: "tools/list" }) });
    assert.equal((await list.json()).result.tools.length, EXPECTED_TOOLS.length);
    sessions.push(headers);
  }
  assert.equal(f.counts.at(-1), 12);
  const refused = await f.post(initialize("2025-11-25"));
  assert.equal(refused.status, 503);
  assert.equal(refused.headers.get("retry-after"), "3");
  assert.match(await refused.text(), /not started.*try again/i);
  assert.equal((await client.listResources()).resources.length, 2);
  assert.equal((await fetch(f.url, { method: "DELETE", headers: sessions[0] })).status, 200);
  assert.equal(f.counts.at(-1), 11);
  assert.equal((await f.post(initialize("2025-11-25"))).status, 200);
});

test("account commit rejects new work, unfinished initialization, old replies and PDF handles", { timeout: 15000 }, async t => {
  const started = Promise.withResolvers(), finish = Promise.withResolvers(), commit = Promise.withResolvers();
  let slow = false;
  const f = await fixture(t, async () => {
    if (slow) { started.resolve(); await finish.promise; }
  });
  const { client, transport } = await f.open("http");
  const url = (await exportPdf(client)).structuredContent.url;
  const pending = request(f.url, { method: "POST", headers: { ...f.headers, expect: "100-continue" } });
  const response = once(pending, "response");
  t.after(() => pending.destroy());
  const accepted = once(pending, "continue");
  pending.flushHeaders();
  await accepted;
  pending.write(initialize("2025-11-25").slice(0, -1));
  slow = true;
  const late = assert.rejects(exportPdf(client));
  await started.promise;
  const changing = f.service.changeAccount(() => commit.promise);
  assert.equal(f.counts.at(-1), 0);
  assert.equal((await f.post(initialize("2025-11-25"))).status, 403);
  const socket = connect(f.socket);
  await once(socket, "close");
  commit.resolve();
  await changing;
  pending.end("}");
  assert.equal((await response)[0].statusCode, 503);
  finish.resolve();
  await late;
  assert.equal((await fetch(f.url, { method: "DELETE",
    headers: { ...f.headers, "mcp-session-id": transport.sessionId } })).status, 404);
  const fresh = await f.open("http");
  assert.equal((await read(fresh.client, url)).isError, true);
  assert.ok(!(await exportPdf(fresh.client)).isError);
  await assert.rejects(f.service.changeAccount(async () => { throw new Error("storage"); }), /storage/);
  assert.ok(await f.open("http"));
});

test("HTTP expires one hour after the last call while established stdio remains available", { timeout: 10000 }, async t => {
  const f = await fixture(t);
  const hour = 60 * 60 * 1000;
  t.mock.timers.enable({ apis: ["setTimeout"] });
  try {
    const { client } = await f.open("stdio", "legacy");
    const http = await f.open("http", "legacy");
    t.mock.timers.tick(hour - 1);
    assert.equal(f.counts.at(-1), 2);
    assert.equal((await http.client.listResources()).resources.length, 2);
    t.mock.timers.tick(hour - 1);
    assert.equal(f.counts.at(-1), 2);
    t.mock.timers.tick(1);
    assert.equal(f.counts.at(-1), 1);
    assert.equal((await client.listResources()).resources.length, 2);
  } finally { t.mock.timers.reset(); }
});

test("desktop framing accepts 1 MiB and rejects a longer frame without evicting peers", { timeout: 10000 }, async t => {
  const f = await fixture(t);
  const max = 1024 * 1024;
  const init = initialize("2025-11-25");
  const { client } = await f.open("stdio", "legacy");
  assert.equal((await f.post(init.padEnd(max))).status, 200);
  assert.equal((await f.post(init.padEnd(max + 1))).status, 413);
  const wire = connect(f.socket);
  t.after(() => wire.destroy());
  await once(wire, "connect");
  wire.write(init.padEnd(max) + "\n");
  const [reply] = await once(wire, "data");
  assert.match(reply.toString(), /protocolVersion/);
  const ended = once(wire, "end");
  wire.write(init.padEnd(max + 1) + "\n");
  await ended;
  assert.equal((await client.listResources()).resources.length, 2);
});

const exportFrame = id => ({ jsonrpc: "2.0", id, method: "tools/call",
  params: { name: "mysterium_export_character_pdf", arguments: { character_id: "1" } } });
const cancelFrame = requestId => ({ jsonrpc: "2.0", method: "notifications/cancelled", params: { requestId } });

async function relay(t, f) {
  const wire = connect(f.socket);
  t.after(() => wire.destroy());
  await once(wire, "connect");
  const lines = createInterface({ input: wire })[Symbol.asyncIterator]();
  const next = async () => JSON.parse((await lines.next()).value);
  const send = value => wire.write(JSON.stringify(value) + "\n");
  wire.write(initialize("2025-11-25") + "\n");
  assert.equal((await next()).id, 1);
  send({ jsonrpc: "2.0", method: "notifications/initialized" });
  return { wire, send, next };
}

test("stdio cancellation frees the shared budget repeatedly without reconnecting or replaying calls",
  { timeout: 10000 }, async t => {
    const release = Promise.withResolvers();
    let started = 0;
    const f = await fixture(t, async () => {
      started++;
      await release.promise;
      throw new Error("Synthetic completion");
    });
    const { send, next } = await relay(t, f);
    try {
      for (const base of [100, 200]) {
        for (let i = 0; i < 64; i++) send(exportFrame(base + i));
        send(exportFrame(base + 64));
        const refusal = await next();
        assert.equal(refusal.id, base + 64);
        assert.match(refusal.error.message, /not started.*try again/i);
        assert.equal(started, base === 100 ? 64 : 128);
        const busy = await f.post(initialize("2025-11-25"));
        assert.equal(busy.status, 503);
        assert.equal(busy.headers.get("retry-after"), "3");
        for (let i = 0; i < 64; i++) send(cancelFrame(base + i));
        send(cancelFrame(base));
        send({ jsonrpc: "2.0", id: base + 65, method: "resources/list" });
        assert.equal((await next()).result.resources.length, 2);
      }
    } finally { release.resolve(); }
    send({ jsonrpc: "2.0", id: 300, method: "ping" });
    assert.equal((await next()).id, 300);
    assert.equal(started, 128);
  });

test("at upload capacity even HTTP cancellation can be refused, then accepted on the same session",
  { timeout: 10000 }, async t => {
    const f = await fixture(t);
    const { transport, client } = await f.open("http");
    const headers = { ...f.headers, "mcp-session-id": transport.sessionId };
    const pending = [];
    try {
      for (let i = 0; i < 32; i++) {
        const upload = request(f.url, { method: "POST", headers: { ...headers, expect: "100-continue" } });
        upload.on("error", () => {});
        pending.push(upload);
        const accepted = once(upload, "continue");
        upload.flushHeaders();
        await accepted;
        upload.write("{");
      }
      const cancel = () => fetch(f.url, { method: "POST", headers, body: JSON.stringify(cancelFrame(777)) });
      const busy = await cancel();
      assert.equal(busy.status, 503);
      assert.equal(busy.headers.get("retry-after"), "3");
      const response = once(pending[0], "response");
      pending[0].end("}");
      (await response)[0].resume();
      assert.equal((await cancel()).status, 202);
      assert.equal((await client.listResources()).resources.length, 2);
    } finally { for (const upload of pending) upload.destroy(); }
  });

test("large PDF replies survive a slow reader and a silent stalled reader expires independently",
  { timeout: 45000 }, async t => {
    const bytes = Buffer.concat([Buffer.from("%PDF-1.7\n"), randomBytes(2 * 1024 * 1024)]);
    const rss = () => Math.round(process.memoryUsage.rss() / 1048576);
    const before = rss();
    const f = await fixture(t, undefined, bytes);
    const healthy = await f.open("stdio", "legacy");
    const slow = await relay(t, f);
    slow.wire.pause();
    slow.send(exportFrame(2));
    await delay(200);
    slow.send({ jsonrpc: "2.0", id: 3, method: "ping" });
    const blocked = rss();
    assert.equal((await healthy.client.listResources()).resources.length, 2);
    slow.wire.resume();
    const replies = [await slow.next(), await slow.next()];
    const result = replies.find(item => item.id === 2).result;
    assert.deepEqual(gunzipSync(Buffer.from(result._meta.pdf.data, "base64")), bytes);
    assert.ok(replies.find(item => item.id === 3).result);
    assert.equal((await read(healthy.client, result.structuredContent.url)).isError, true);
    const stalled = await relay(t, f);
    stalled.wire.pause();
    stalled.send(exportFrame(2));
    const start = Date.now();
    while (f.counts.at(-1) === 3 && Date.now() - start < 38000) await delay(100);
    assert.ok(Date.now() - start >= 29000);
    assert.equal(f.counts.at(-1), 2);
    assert.equal((await healthy.client.listResources()).resources.length, 2);
    slow.send({ jsonrpc: "2.0", id: 4, method: "ping" });
    assert.equal((await slow.next()).id, 4);
    t.diagnostic("Sampled server and test client RSS in MiB before, blocked, recovered " + [before, blocked, rss()].join(", "));
  });

test("sign-out cuts off a partial PDF frame and invalidates every reader even if the next commit fails",
  { timeout: 15000 }, async t => {
    const large = Buffer.concat([Buffer.from("%PDF-1.7\n"), randomBytes(3 * 1024 * 1024)]);
    const f = await fixture(t, undefined, large);
    const old = await Promise.all([f.open("http"), f.open("stdio", "legacy")]);
    const handles = await Promise.all(old.map(async ({ client }) => (await exportPdf(client)).structuredContent.url));
    const slow = await relay(t, f);
    const closed = once(slow.wire, "close");
    let received = 0;
    slow.wire.on("data", data => { received += data.length; });
    slow.wire.once("data", () => slow.wire.pause());
    slow.send(exportFrame(2));
    await once(slow.wire, "data");
    await f.service.changeAccount(async () => assert.equal(f.counts.at(-1), 0));
    slow.wire.resume();
    await closed;
    assert.ok(received > 0 && received < large.length, "the stalled export must not finish");
    const replacement = await f.open("http");
    for (const handle of handles) assert.equal((await read(replacement.client, handle)).isError, true);
    const current = (await exportPdf(replacement.client)).structuredContent.url;
    await assert.rejects(f.service.changeAccount(async () => { throw Error("storage"); }), /storage/);
    assert.equal(f.counts.at(-1), 0);
    await assert.rejects(replacement.client.listTools());
    const fresh = await f.open("stdio", "legacy");
    assert.equal((await read(fresh.client, current)).isError, true);
    assert.deepEqual((await fresh.client.listTools()).tools.map(tool => tool.name).sort(), EXPECTED_TOOLS);
  });

if (process.env.MYSTERIUM_STRESS === "1") {
  test("repeat mixed connection churn, PDF exports and account invalidation at capacity",
    { timeout: 120000 }, async t => {
      const f = await fixture(t, undefined, Buffer.concat([pdf, randomBytes(512 * 1024)]));
      let previous;
      for (let round = 0; round < 20; round++) {
        const peers = await Promise.all(Array.from({ length: 12 }, (_, i) =>
          f.open(i % 2 ? "stdio" : "http", "legacy")));
        assert.equal(f.counts.at(-1), 12);
        assert.equal((await f.post(initialize("2025-11-25"))).status, 503);
        const handles = await Promise.all(peers.map(async ({ client }) =>
          (await exportPdf(client)).structuredContent.url));
        if (previous) assert.equal((await read(peers[0].client, previous)).isError, true);
        previous = handles[0];
        await Promise.all(peers.map(async ({ client }, i) => {
          assert.equal((await read(client, handles[(i + 1) % peers.length])).isError, true);
        }));
        await f.service.changeAccount(async () => {});
        await f.disconnect();
        peers.length = 0;
        assert.equal(f.counts.at(-1), 0);
        assert.equal(f.active(), 0);
        if (round % 5 === 4) {
          await delay(0);
          global.gc?.();
          const { rss, heapUsed, arrayBuffers } = process.memoryUsage();
          const samples = [rss, heapUsed, arrayBuffers].map(n => Math.round(n / 1048576));
          t.diagnostic(`Round ${round + 1}, process RSS, heap and buffers (MiB) ${samples.join(", ")}`);
        }
      }
    });
}
