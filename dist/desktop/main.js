import { spawn } from "node:child_process";
import { once } from "node:events";
import { lstat, rm } from "node:fs/promises";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { createInterface } from "node:readline";
import { pathToFileURL } from "node:url";
import { AuthenticationRequiredError, MAX_SESSION_BYTES, validateStorageState } from "../session-state.js";
import { DesktopBrowser } from "./browser.js";
import { privateDirectory, sessionStore } from "./vault.js";
import { serveLocal } from "./transports.js";
// This startup line comes from the native launcher, never from MCP. Keep the
// schema and SDK modules unloaded while the companion has no clients.
function startup(line) {
    const config = JSON.parse(line);
    if (typeof config?.key !== "string")
        throw new Error("Missing companion key.");
    const { http } = config;
    if (http !== undefined && (!Number.isInteger(http.port) || http.port < 1024 || http.port > 65535 ||
        typeof http.token !== "string" || http.token.length < 32))
        throw new Error("Invalid local HTTP settings.");
    return config;
}
export async function acceptLogin(store, bytes, check) {
    const state = validateStorageState(bytes);
    await check(state);
    await store.save(bytes);
}
async function verify(session) {
    const browser = new DesktopBrowser({ load: async () => session });
    try {
        await browser.client().run(async () => { });
    }
    finally {
        await browser.close();
    }
}
// Only the native sign-in dialog selects an installed, signature-checked Chrome.
// The control pipe accepts fixed choices, never arbitrary executable paths.
export function loginBrowser(command, home, bundled) {
    if (command === "login")
        return bundled;
    if (command !== "login-chrome" && command !== "login-user-chrome")
        throw new Error("Unknown login browser.");
    const base = command === "login-chrome" ? "/" : home;
    return join(base, "Applications", "Google Chrome.app", "Contents", "MacOS", "Google Chrome");
}
async function capture(command, ready) {
    const { chromium } = await import("playwright");
    const helper = spawn(join(dirname(process.execPath), "mysterium"), [
        "--login", loginBrowser(command, homedir(), chromium.executablePath()),
    ], {
        stdio: ["pipe", "ignore", "ignore", "pipe"],
    });
    const output = helper.stdio[3];
    if (!output || !("read" in output))
        throw new Error("Missing sign-in pipe.");
    const chunks = [];
    let size = 0;
    output.on("data", (chunk) => {
        size += chunk.length;
        if (size > MAX_SESSION_BYTES)
            helper.kill();
        else
            chunks.push(chunk);
    });
    helper.stdin?.on("error", () => { });
    ready(() => helper.stdin?.end("\n"));
    const [code] = await once(helper, "close");
    if (code !== 0 || size > MAX_SESSION_BYTES)
        throw new Error("Sign-in failed.");
    return Buffer.concat(chunks);
}
// The app owns this private control pipe. No MCP client can send commands here.
async function main() {
    process.umask(0o077);
    const input = createInterface({ input: process.stdin, terminal: false })[Symbol.asyncIterator]();
    const config = startup((await input.next()).value ?? "");
    const directory = join(homedir(), ".config", "mysterium", "desktop");
    await privateDirectory(directory);
    const store = sessionStore(directory, Buffer.from(config.key, "base64"));
    const socket = join(directory, "mcp.sock");
    // The companion holds the per-user process lock for the child's lifetime.
    const previous = await lstat(socket).catch(error => {
        if (error.code !== "ENOENT")
            throw error;
    });
    if (previous?.isSocket())
        await rm(socket);
    const notify = (event) => process.stdout.write(event + "\n");
    const browser = new DesktopBrowser(store, 60_000, undefined, undefined, active => notify(active ? "active" : "idle"));
    let busy = false;
    let clientResult;
    function report(result) {
        // A tool must not interrupt the native sign-in or sign-out controls.
        if (!busy)
            notify(result);
        else if (clientResult !== "expired")
            clientResult = result;
    }
    const server = await serveLocal({
        socket, http: config.http, client: () => browser.client(report),
        count: clients => notify("clients " + clients),
    });
    const shutdown = async () => {
        server.close();
        await browser.close();
        process.exit(0);
    };
    process.once("SIGTERM", () => void shutdown());
    process.once("SIGINT", () => void shutdown());
    notify("ready");
    notify(await store.load().then(() => "saved", error => error instanceof AuthenticationRequiredError ? "expired" : "missing"));
    let finish;
    async function handle(command) {
        if (command === "finish" && finish) {
            finish();
            finish = undefined;
            notify("checking");
            return;
        }
        if (busy)
            return;
        busy = true;
        clientResult = undefined;
        try {
            if (command === "login" || command === "login-chrome" || command === "login-user-chrome") {
                notify("opening");
                const bytes = await capture(command, confirm => {
                    finish = confirm;
                    notify("signing");
                });
                await acceptLogin(store, bytes, verify);
                server.disconnect();
                notify("verified");
            }
            else if (command === "forget") {
                await store.forget();
                server.disconnect();
                notify("missing");
            }
            else if (command === "verify") {
                notify("checking");
                const result = await browser.checkSaved();
                // Prefer a definitive client expiry over a concurrent startup check.
                if (clientResult === "expired")
                    notify("expired");
                else if (result === "unavailable")
                    notify(clientResult ?? result);
                else
                    notify(result);
            }
        }
        catch {
            notify(command === "forget" ? "forgetFailed" : "failed");
        }
        finally {
            finish = undefined;
            busy = false;
        }
    }
    for await (const command of input)
        void handle(command);
    await shutdown();
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
    main().catch(() => {
        process.stderr.write("Mysterium companion could not start. Check permissions and the local port.\n");
        process.exit(1);
    });
}
//# sourceMappingURL=main.js.map