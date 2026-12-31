import type { Browser, BrowserContext } from "playwright";
import type { BrowserScope } from "../index.js";
import { AuthenticationRequiredError, SessionCheckError, verifyContextAuthentication } from "../session-state.js";
import type { SessionStore } from "./vault.js";

const signIn = "Open the Mysterium menu bar app, choose Sign In to D&D Beyond, then reconnect your MCP client and retry.";
export type SessionResult = "verified" | "expired" | "unavailable";
export async function launchDesktopBrowser() {
  const { chromium } = await import("playwright");
  // Use Playwright's matching full browser for both modes. An explicit path
  // prevents the registry from writing a cache marker into the signed bundle.
  return chromium.launch({ executablePath: chromium.executablePath(), headless: true, chromiumSandbox: true });
}

export interface ClientBrowser extends BrowserScope {
  close(): Promise<void>;
}

export class DesktopBrowser {
  private browser?: Promise<Browser>;
  private readonly owners = new Set<ClientBrowser>();

  constructor(
    private readonly store: Pick<SessionStore, "load">,
    private readonly idleMs = 60_000,
    private readonly launch = launchDesktopBrowser,
    private readonly verify = verifyContextAuthentication,
    private readonly status: (active: boolean) => void = () => {},
  ) {}

  private acquire() {
    if (!this.browser) {
      const pending = this.launch();
      this.browser = pending;
      const clear = () => {
        if (this.browser === pending) {
          this.browser = undefined;
          this.status(false);
        }
      };
      void pending.then(browser => {
        browser.once("disconnected", clear);
        if (this.browser === pending) this.status(true);
      }, clear);
    }
    return this.browser;
  }

  private async release(owner: ClientBrowser) {
    this.owners.delete(owner);
    if (this.owners.size || !this.browser) return;
    const closing = this.browser;
    this.browser = undefined;
    this.status(false);
    await closing.then(browser => browser.close()).catch(() => undefined);
  }

  // A one-shot check owns an isolated context in the same browser as MCP.
  // Release it immediately, without waiting for the normal idle timeout.
  async checkSaved(): Promise<SessionResult> {
    const probe = this.client();
    try {
      await probe.run(async () => {});
      return "verified";
    } catch (error) {
      return error instanceof AuthenticationRequiredError ? "expired" : "unavailable";
    } finally {
      await probe.close();
    }
  }

  // Serialize navigation within one conversation. Other clients can work in
  // parallel, each with its own page, cookies, metadata cache and idle timer.
  client(report?: (result: SessionResult) => void): ClientBrowser {
    let context: BrowserContext | undefined;
    let timer: NodeJS.Timeout | undefined;
    let closed = false;
    let queue = Promise.resolve();
    const discard = async () => {
      const previous = context;
      context = undefined;
      await previous?.close().catch(() => undefined);
      await this.release(client);
    };
    const client: ClientBrowser = {
      run: <T>(operation: (context: BrowserContext) => Promise<T>) => {
        clearTimeout(timer);
        const task = queue.then(async () => {
          if (closed) throw new Error("Client disconnected.");
          try {
            if (!context) {
              const storageState = await this.store.load().catch(error => {
                if (error instanceof AuthenticationRequiredError) throw error;
                throw new Error("No usable D&D Beyond session. " + signIn);
              });
              if (closed) throw new Error("Client disconnected.");
              this.owners.add(client);
              try {
                const browser = await this.acquire();
                const candidate = await browser.newContext({ storageState, viewport: { width: 1280, height: 800 } });
                context = candidate;
                candidate.once("close", () => { if (context === candidate) context = undefined; });
                await this.verify(candidate);
                if (!closed) report?.("verified");
              } catch (error) {
                if (error instanceof AuthenticationRequiredError) throw error;
                if (!closed) report?.("unavailable");
                await discard();
                throw new Error("Could not start the bundled browser or verify D&D Beyond. Check your connection and retry from the Mysterium menu.");
              }
            }
            if (closed || !context) throw new Error("Browser closed. Please retry.");
            return await operation(context);
          } catch (error) {
            if (error instanceof SessionCheckError) {
              if (!closed) report?.("unavailable");
              await discard();
              throw error;
            }
            if (!(error instanceof AuthenticationRequiredError)) throw error;
            if (!closed) report?.("expired");
            await discard();
            throw new AuthenticationRequiredError("Your D&D Beyond session has expired or is invalid. " + signIn);
          }
        });
        const done = () => {
          if (queue === tail && !closed && this.owners.has(client)) {
            timer = setTimeout(() => { queue = queue.then(discard); }, this.idleMs);
            timer.unref();
          }
        };
        const tail = task.then(done, done);
        queue = tail;
        return task;
      },
      close: () => {
        closed = true;
        clearTimeout(timer);
        return queue.then(discard);
      },
    };
    return client;
  }

  async close() {
    for (const owner of this.owners) owner.close();
    const pending = this.browser;
    this.browser = undefined;
    await pending?.then(browser => browser.close()).catch(() => undefined);
  }
}
