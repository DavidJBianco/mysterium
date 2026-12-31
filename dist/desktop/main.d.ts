import { type SavedSession, type SessionStore } from "./vault.js";
export declare function acceptLogin(store: SessionStore, bytes: Buffer, check: (session: SavedSession) => Promise<void>): Promise<void>;
export declare function loginBrowser(command: string, home: string, bundled: string): string;
//# sourceMappingURL=main.d.ts.map