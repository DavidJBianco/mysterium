import type { SavedSession, SessionStore } from "./vault.js";
export declare function acceptLogin(store: SessionStore, bytes: Buffer, check: (session: SavedSession) => Promise<void>): Promise<Buffer<ArrayBufferLike>>;
export declare function loginBrowser(command: string, home: string, bundled: string): string;
export declare function signIn(store: SessionStore, command: string, ready: (finish: () => void) => void): Promise<Buffer<ArrayBufferLike>>;
//# sourceMappingURL=login.d.ts.map