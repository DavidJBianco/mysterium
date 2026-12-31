import type { BrowserContext, Page } from "playwright";
export declare const MAX_SESSION_BYTES = 1048576;
export declare const AUTH_REQUIRED_MESSAGE = "D&D Beyond authentication is missing or expired. For standalone development, set MYSTERIUM_SESSION_PATH to the absolute path of a valid external Playwright storage-state file and restart the server. For desktop use, sign in from the Mysterium menu bar app.";
export interface StorageState {
    cookies: Array<Record<string, unknown>>;
    origins: Array<{
        origin: string;
        localStorage: Array<{
            name: string;
            value: string;
        }>;
    }>;
}
export declare class AuthenticationRequiredError extends Error {
    constructor(message?: string);
}
export declare class SessionCheckError extends Error {
    constructor();
}
export declare function isDdbHostname(hostname: string): boolean;
export declare function validateStorageState(input: string | Buffer): StorageState;
export declare function isLoggedInOnCurrentPage(page: Page): Promise<boolean>;
export declare function throwIfAuthenticationRedirect(page: Page): void;
export declare function checkSessionPage(page: Page): Promise<boolean>;
export declare function verifyContextAuthentication(context: BrowserContext): Promise<void>;
//# sourceMappingURL=session-state.d.ts.map