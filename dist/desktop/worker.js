import { homedir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { perform } from "../browser-operations.js";
import { DesktopBrowser } from "./browser.js";
import { signIn } from "./login.js";
import { sessionStore } from "./vault.js";
function send(message) {
    if (process.connected)
        process.send?.(message);
}
export function runWorker(create = (store, idleMs, activity) => new DesktopBrowser(store, idleMs, undefined, undefined, activity)) {
    process.umask(0o077);
    const clients = new Map();
    let browser;
    let store;
    let finish;
    async function execute(job) {
        switch (job.kind) {
            case "verify": return browser.checkSaved();
            case "login":
                try {
                    await signIn(store, job.command, confirm => {
                        finish = confirm;
                        send({ kind: "signing" });
                    });
                }
                finally {
                    finish = undefined;
                }
                return;
            case "tool": {
                let scope = clients.get(job.client);
                if (!scope) {
                    scope = browser.client(result => send({ kind: "session", result }));
                    clients.set(job.client, scope);
                }
                return scope.run(context => perform(context, job.name, job.args));
            }
        }
    }
    process.on("message", (command) => {
        switch (command.kind) {
            case "start":
                store = sessionStore(join(homedir(), ".config", "mysterium", "desktop"), Buffer.from(command.key, "base64"));
                browser = create(store, command.idleMs, active => send({ kind: "activity", active }));
                break;
            case "timeout":
                browser.setIdleMs(command.idleMs);
                break;
            case "release":
                void clients.get(command.client)?.close();
                clients.delete(command.client);
                break;
            case "finish":
                finish?.();
                finish = undefined;
                break;
            case "request":
                void execute(command.job).then(value => send({ kind: "reply", id: command.id, value }), error => send({ kind: "reply", id: command.id, error: error instanceof Error ? error.message : "Browser request failed." }));
                break;
        }
    });
    // A closed IPC pipe also handles an unexpected parent exit.
    process.once("disconnect", async () => {
        setTimeout(() => process.exit(1), 5000).unref();
        await browser?.close();
        process.exit(0);
    });
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href)
    runWorker();
//# sourceMappingURL=worker.js.map