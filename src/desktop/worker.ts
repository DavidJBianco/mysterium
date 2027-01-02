import { homedir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { perform, type Arguments, type Operation } from "../browser-operations.js";
import { DesktopBrowser, type ClientBrowser } from "./browser.js";
import { signIn } from "./login.js";
import { sessionStore, type SessionStore } from "./vault.js";
import type { Command, Job, Response } from "./worker-host.js";

function send(message: Response) {
  if (process.connected) process.send?.(message);
}

export function runWorker(
  create = (store: SessionStore, idleMs: number, activity: (active: boolean) => void) =>
    new DesktopBrowser(store, idleMs, undefined, undefined, activity),
  login = signIn,
) {
  process.umask(0o077);
  const clients = new Map<number, ClientBrowser>();
  let browser: DesktopBrowser;
  let store: SessionStore;
  let finish: (() => void) | undefined;

  async function execute(job: Job) {
    switch (job.kind) {
      case "verify": return browser.checkSaved();
      case "login":
        try {
          return await login(store, job.command, confirm => {
            finish = confirm;
            send({ kind: "signing" });
          });
        } finally {
          finish = undefined;
        }
      case "tool": {
        let scope = clients.get(job.client);
        if (!scope) {
          scope = browser.client(result => send({ kind: "session", result }));
          clients.set(job.client, scope);
        }
        return scope.run(context => perform(context, job.name, job.args as Arguments<Operation>));
      }
    }
  }

  process.on("message", (command: Command) => {
    switch (command.kind) {
      case "start":
        store = sessionStore(join(homedir(), ".config", "mysterium", "desktop"), Buffer.from(command.key, "base64"));
        browser = create(store, command.idleMs, active => send({ kind: "activity", active }));
        break;
      case "timeout": browser.setIdleMs(command.idleMs); break;
      case "release":
        void clients.get(command.client)?.close();
        clients.delete(command.client);
        break;
      case "finish": finish?.(); finish = undefined; break;
      case "request":
        void execute(command.job).then(
          value => send({ kind: "reply", id: command.id, value }),
          error => send({ kind: "reply", id: command.id, error: error instanceof Error ? error.message : "Browser request failed." }),
        );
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

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) runWorker();
