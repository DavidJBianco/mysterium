import { AuthenticationRequiredError, verifyContextAuthentication } from "../session-state.js";
const signIn = "Sign in to D&D Beyond from the Mysterium menu bar app, then retry.";
export async function launchDesktopBrowser() {
    const { chromium } = await import("playwright");
    // Use Playwright's matching full browser for both modes. An explicit path
    // prevents the registry from writing a cache marker into the signed bundle.
    return chromium.launch({ executablePath: chromium.executablePath(), headless: true, chromiumSandbox: true });
}
export class DesktopBrowser {
    store;
    idleMs;
    launch;
    verify;
    status;
    browser;
    owners = new Set();
    constructor(store, idleMs = 60_000, launch = launchDesktopBrowser, verify = verifyContextAuthentication, status = () => { }) {
        this.store = store;
        this.idleMs = idleMs;
        this.launch = launch;
        this.verify = verify;
        this.status = status;
    }
    acquire() {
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
                if (this.browser === pending)
                    this.status(true);
            }, clear);
        }
        return this.browser;
    }
    async release(owner) {
        this.owners.delete(owner);
        if (this.owners.size || !this.browser)
            return;
        const closing = this.browser;
        this.browser = undefined;
        this.status(false);
        await closing.then(browser => browser.close()).catch(() => undefined);
    }
    // Serialize navigation within one conversation. Other clients can work in
    // parallel, each with its own page, cookies, metadata cache and idle timer.
    client() {
        let context;
        let timer;
        let closed = false;
        let queue = Promise.resolve();
        const discard = async () => {
            const previous = context;
            context = undefined;
            await previous?.close().catch(() => undefined);
            await this.release(client);
        };
        const client = {
            run: (operation) => {
                clearTimeout(timer);
                const task = queue.then(async () => {
                    if (closed)
                        throw new Error("Client disconnected.");
                    try {
                        if (!context) {
                            const storageState = await this.store.load().catch(() => { throw new AuthenticationRequiredError(); });
                            if (closed)
                                throw new Error("Client disconnected.");
                            this.owners.add(client);
                            try {
                                const browser = await this.acquire();
                                const candidate = await browser.newContext({ storageState, viewport: { width: 1280, height: 800 } });
                                context = candidate;
                                candidate.once("close", () => { if (context === candidate)
                                    context = undefined; });
                                await this.verify(candidate);
                            }
                            catch (error) {
                                if (error instanceof AuthenticationRequiredError)
                                    throw error;
                                await discard();
                                throw new Error("Could not start or verify the bundled browser. Retry from the Mysterium menu.");
                            }
                        }
                        if (closed || !context)
                            throw new Error("Browser closed. Please retry.");
                        return await operation(context);
                    }
                    catch (error) {
                        if (!(error instanceof AuthenticationRequiredError))
                            throw error;
                        await discard();
                        throw new Error(signIn);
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
                void queue.then(discard);
            },
        };
        return client;
    }
    async close() {
        for (const owner of this.owners)
            owner.close();
        const pending = this.browser;
        this.browser = undefined;
        await pending?.then(browser => browser.close()).catch(() => undefined);
    }
}
//# sourceMappingURL=browser.js.map