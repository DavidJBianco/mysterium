import { AuthenticationRequiredError, SessionCheckError, verifyContextAuthentication } from "../session-state.js";
const signIn = "Open the Mysterium menu bar app, choose Sign In to D&D Beyond, then reconnect your MCP client and retry.";
export const defaultIdleMinutes = 10;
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
    timers = new Map();
    constructor(store, idleMs = defaultIdleMinutes * 60_000, launch = launchDesktopBrowser, verify = verifyContextAuthentication, status = () => { }) {
        this.store = store;
        this.idleMs = idleMs;
        this.launch = launch;
        this.verify = verify;
        this.status = status;
    }
    setIdleMs(ms) {
        this.idleMs = ms;
        for (const schedule of this.timers.values())
            schedule();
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
        await closing.then(browser => browser.close()).catch(() => undefined);
        if (!this.browser)
            this.status(false);
    }
    // A one-shot check owns an isolated context in the same browser as MCP.
    // Release it immediately, without waiting for the normal idle timeout.
    async checkSaved() {
        const probe = this.client();
        try {
            await probe.run(async () => { });
            return "verified";
        }
        catch (error) {
            return error instanceof AuthenticationRequiredError ? "expired" : "unavailable";
        }
        finally {
            await probe.close();
        }
    }
    // Serialize navigation within one conversation. Other clients can work in
    // parallel, each with its own page, cookies, metadata cache and idle timer.
    client(report) {
        let context;
        let timer;
        const cancelIdle = () => {
            clearTimeout(timer);
            this.timers.delete(client);
        };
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
                cancelIdle();
                const task = queue.then(async () => {
                    if (closed)
                        throw new Error("Client disconnected.");
                    try {
                        if (!context) {
                            const storageState = await this.store.load().catch(error => {
                                if (error instanceof AuthenticationRequiredError)
                                    throw error;
                                throw new Error("No usable D&D Beyond session. " + signIn);
                            });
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
                                if (!closed)
                                    report?.("verified");
                            }
                            catch (error) {
                                if (error instanceof AuthenticationRequiredError)
                                    throw error;
                                if (!closed)
                                    report?.("unavailable");
                                await discard();
                                throw new Error("Could not start the bundled browser or verify D&D Beyond. Check your connection and retry from the Mysterium menu.");
                            }
                        }
                        if (closed || !context)
                            throw new Error("Browser closed. Please retry.");
                        return await operation(context);
                    }
                    catch (error) {
                        if (error instanceof SessionCheckError) {
                            if (!closed)
                                report?.("unavailable");
                            await discard();
                            throw error;
                        }
                        if (!(error instanceof AuthenticationRequiredError))
                            throw error;
                        if (!closed)
                            report?.("expired");
                        await discard();
                        throw new AuthenticationRequiredError("Your D&D Beyond session has expired or is invalid. " + signIn);
                    }
                });
                const done = () => {
                    if (queue === tail && !closed && this.owners.has(client)) {
                        const finished = performance.now();
                        const schedule = () => {
                            clearTimeout(timer);
                            const remaining = this.idleMs - (performance.now() - finished);
                            timer = setTimeout(() => {
                                this.timers.delete(client);
                                queue = queue.then(discard);
                            }, Math.max(0, remaining));
                            timer.unref();
                        };
                        this.timers.set(client, schedule);
                        schedule();
                    }
                };
                const tail = task.then(done, done);
                queue = tail;
                return task;
            },
            close: () => {
                closed = true;
                cancelIdle();
                return queue.then(discard);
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