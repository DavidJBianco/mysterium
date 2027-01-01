import { DesktopBrowser } from "./browser.js";
import { signIn } from "./login.js";
import { type SessionStore } from "./vault.js";
export declare function runWorker(create?: (store: SessionStore, idleMs: number, activity: (active: boolean) => void) => DesktopBrowser, login?: typeof signIn): void;
//# sourceMappingURL=worker.d.ts.map