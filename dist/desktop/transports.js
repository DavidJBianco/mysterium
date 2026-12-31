import { randomUUID, timingSafeEqual } from "node:crypto";
import { once } from "node:events";
import { createServer as httpServer } from "node:http";
import { createServer as socketServer } from "node:net";
const limit = 12;
const maxBytes = 1024 * 1024;
const sessionLifetime = 60 * 60 * 1000;
export async function serveLocal(options) {
    let generation = 0;
    const clients = new Set();
    const sessions = new Map();
    function connect(factory, transport, socket) {
        const scope = options.client();
        const server = factory(scope);
        let expiration;
        const touch = () => {
            clearTimeout(expiration);
            expiration = setTimeout(close, sessionLifetime);
            expiration.unref();
        };
        function close() {
            if (!clients.delete(close))
                return;
            clearTimeout(expiration);
            if ("sessionId" in transport && transport.sessionId)
                sessions.delete(transport.sessionId);
            socket?.destroy();
            scope.close();
            void server.close().catch(() => undefined);
            options.count?.(clients.size);
        }
        clients.add(close);
        options.count?.(clients.size);
        socket?.once("close", close);
        transport.onclose = close;
        const ready = server.connect(transport);
        return { ready, close, touch, transport };
    }
    const local = socketServer(socket => {
        socket.on("error", () => socket.destroy());
        if (clients.size >= limit)
            return socket.destroy();
        // Leave SDK and tool imports out of the idle menu bar process until needed.
        const current = generation;
        void Promise.all([import("../index.js"), import("@modelcontextprotocol/sdk/server/stdio.js")])
            .then(([{ createServer }, { StdioServerTransport }]) => {
            if (current !== generation || socket.destroyed || clients.size >= limit) {
                socket.destroy();
                return;
            }
            const client = connect(createServer, new StdioServerTransport(socket, socket, { maxBufferSize: maxBytes }), socket);
            return client.ready.catch(client.close);
        }).catch(() => socket.destroy());
    });
    async function request(req, res) {
        const reject = (code) => {
            // A rejected request may still have an unread body. Never let the next
            // MCP request on a persistent connection become part of that body.
            res.shouldKeepAlive = false;
            res.writeHead(code).end();
        };
        const address = http?.address();
        if (!address || typeof address === "string" || !options.http)
            return reject(404);
        const hosts = ["127.0.0.1:" + address.port, "localhost:" + address.port];
        if (!hosts.includes(req.headers.host ?? "") ||
            (req.headers.origin !== undefined && !hosts.some(host => req.headers.origin === "http://" + host))) {
            return reject(403);
        }
        if (req.url !== "/mcp")
            return reject(404);
        const expected = Buffer.from("Bearer " + options.http.token);
        const supplied = Buffer.from(req.headers.authorization ?? "");
        if (supplied.length !== expected.length || !timingSafeEqual(expected, supplied)) {
            res.setHeader("WWW-Authenticate", "Bearer");
            return reject(401);
        }
        if (!["GET", "POST", "DELETE"].includes(req.method ?? ""))
            return reject(405);
        if (Number(req.headers["content-length"]) > maxBytes)
            return reject(413);
        const current = generation;
        let body;
        if (req.method === "POST" && req.headers["transfer-encoding"]) {
            const chunks = [];
            let size = 0;
            for await (const chunk of req.iterator({ destroyOnReturn: false })) {
                size += chunk.length;
                if (size > maxBytes)
                    return reject(413);
                chunks.push(chunk);
            }
            try {
                body = JSON.parse(Buffer.concat(chunks).toString("utf8"));
            }
            catch {
                return reject(400);
            }
        }
        const id = req.headers["mcp-session-id"];
        if (id !== undefined) {
            const session = typeof id === "string" && sessions.get(id);
            if (!session)
                return reject(404);
            session.touch();
            return session.transport.handleRequest(req, res, body);
        }
        if (req.method !== "POST")
            return reject(400);
        const [{ createServer }, { StreamableHTTPServerTransport }] = await Promise.all([
            import("../index.js"), import("@modelcontextprotocol/sdk/server/streamableHttp.js"),
        ]);
        if (current !== generation || clients.size >= limit)
            return reject(503);
        // Each initialize gets separate SDK capabilities and private PDF handles.
        const transport = new StreamableHTTPServerTransport({
            sessionIdGenerator: randomUUID,
            onsessioninitialized: id => { sessions.set(id, { transport, touch: client.touch }); },
        });
        const client = connect(createServer, transport);
        client.touch();
        try {
            await client.ready;
            await transport.handleRequest(req, res, body);
        }
        finally {
            if (!transport.sessionId || res.statusCode >= 400)
                client.close();
        }
    }
    const http = options.http && httpServer((req, res) => {
        void request(req, res).catch(() => {
            if (!res.headersSent)
                res.writeHead(500);
            res.end();
        });
    });
    function disconnect() {
        generation++;
        for (const close of clients)
            close();
    }
    function close() {
        local.close();
        http?.close();
        http?.closeAllConnections();
        disconnect();
    }
    try {
        await once(local.listen(options.socket), "listening");
        if (http && options.http) {
            if (options.http.token.length < 32)
                throw new Error("Missing companion credential.");
            await once(http.listen(options.http.port, "127.0.0.1"), "listening");
        }
        return { close, disconnect, address: http?.address() };
    }
    catch (error) {
        close();
        throw error;
    }
}
//# sourceMappingURL=transports.js.map