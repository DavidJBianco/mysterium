import type { Browser } from "playwright";
import type { BrowserScope } from "../index.js";
import { verifyContextAuthentication } from "../session-state.js";
import type { SessionStore } from "./vault.js";
export declare function launchDesktopBrowser(): Promise<Browser>;
export interface ClientBrowser extends BrowserScope {
    close(): void;
}
export declare class DesktopBrowser {
    private readonly store;
    private readonly idleMs;
    private readonly launch;
    private readonly verify;
    private readonly status;
    private browser?;
    private readonly owners;
    constructor(store: Pick<SessionStore, "load">, idleMs?: number, launch?: typeof launchDesktopBrowser, verify?: typeof verifyContextAuthentication, status?: (active: boolean) => void);
    private acquire;
    private release;
    client(): ClientBrowser;
    close(): Promise<void>;
}
//# sourceMappingURL=browser.d.ts.map