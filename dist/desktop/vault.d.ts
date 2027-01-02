import type { BrowserContextOptions } from "playwright";
export type SavedSession = Exclude<BrowserContextOptions["storageState"], string | undefined>;
export interface SessionStore {
    load(): Promise<SavedSession>;
    seal(bytes: Buffer): Buffer;
    commit(sealed: Buffer): Promise<void>;
    forget(): Promise<void>;
}
export declare function privateDirectory(directory: string): Promise<void>;
export declare function sessionStore(directory: string, key: Buffer): SessionStore;
//# sourceMappingURL=vault.d.ts.map