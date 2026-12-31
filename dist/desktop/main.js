import { lstat, rm } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { createInterface } from "node:readline";
import { pathToFileURL } from "node:url";
import { AuthenticationRequiredError } from "../session-state.js";
import { defaultIdleMinutes } from "./browser.js";
import { privateDirectory, sessionStore } from "./vault.js";
import { BrowserWorker } from "./worker-host.js";
import { serveLocal } from "./transports.js";
function validMinutes(minutes) {
    return Number.isInteger(minutes) && minutes >= 1 && minutes <= 60;
}
// This startup line comes from the native launcher, never from MCP. Keep the
// schema and SDK modules unloaded while the companion has no clients.
function startup(line) {
    const config = JSON.parse(line);
    if (typeof config?.key !== "string")
        throw new Error("Missing companion key.");
    if (config.idleMinutes !== undefined && !validMinutes(config.idleMinutes))
        throw new Error("Invalid idle timeout.");
    const { http } = config;
    if (http !== undefined && (!Number.isInteger(http.port) || http.port < 1024 || http.port > 65535 ||
        typeof http.token !== "string" || http.token.length < 32))
        throw new Error("Invalid local HTTP settings.");
    return config;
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
    const browser = new BrowserWorker(config.key, (config.idleMinutes ?? defaultIdleMinutes) * 60_000, notify, report);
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
        socket, http: config.http, client: () => browser.client(),
        count: clients => notify("clients " + clients),
    });
    const shutdown = () => {
        server.close();
        browser.close();
        process.exit(0);
    };
    process.once("SIGTERM", () => void shutdown());
    process.once("SIGINT", () => void shutdown());
    notify("ready");
    notify(await store.load().then(() => "saved", error => error instanceof AuthenticationRequiredError ? "expired" : "missing"));
    let signing = false;
    async function handle(command) {
        if (command.startsWith("timeout ")) {
            const minutes = Number(command.slice(8));
            if (validMinutes(minutes))
                browser.setIdleMs(minutes * 60_000);
            return;
        }
        if (command === "finish" && signing) {
            browser.finish();
            signing = false;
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
                signing = true;
                await browser.login(command);
                server.disconnect();
                browser.close();
                notify("verified");
            }
            else if (command === "forget") {
                await store.forget();
                server.disconnect();
                browser.close();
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
            signing = false;
            busy = false;
        }
    }
    for await (const command of input)
        void handle(command);
    shutdown();
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
    main().catch(() => {
        process.stderr.write("Mysterium companion could not start. Check permissions and the local port.\n");
        process.exit(1);
    });
}
//# sourceMappingURL=main.js.map