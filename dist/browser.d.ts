import type { Browser, BrowserContext, Page } from "playwright";
import { checkSessionPage } from "./session-state.js";
export declare const SESSION_PATH: string;
export declare const SESSION_DIR: string;
export declare function getBrowser(): Promise<Browser>;
export declare function getAuthenticatedContext(): Promise<BrowserContext>;
export declare function getContext(browser: Browser): Promise<BrowserContext>;
export { checkSessionPage as isLoggedIn };
export declare function getPage(context: BrowserContext): Promise<Page>;
export declare function closeBrowser(): Promise<void>;
//# sourceMappingURL=browser.d.ts.map