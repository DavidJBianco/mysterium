import { createCipheriv, createDecipheriv, randomBytes, randomUUID } from "node:crypto";
import { lstat, mkdir, readFile, rename, rm, writeFile } from "node:fs/promises";
import { join } from "node:path";
import type { BrowserContextOptions } from "playwright";
import { MAX_SESSION_BYTES, validateStorageState } from "../session-state.js";

export type SavedSession = Exclude<BrowserContextOptions["storageState"], string | undefined>;
export interface SessionStore {
  load(): Promise<SavedSession>;
  seal(bytes: Buffer): Buffer;
  commit(sealed: Buffer): Promise<void>;
  forget(): Promise<void>;
}

export async function privateDirectory(directory: string) {
  await mkdir(directory, { recursive: true, mode: 0o700 });
  const info = await lstat(directory);
  if (!info.isDirectory() || info.uid !== process.getuid?.() || (info.mode & 0o077) !== 0) {
    throw new Error("The companion requires a private directory owned by the current user.");
  }
}

// Only the native shell touches the OS credential store. Keep the variable-size
// storage state outside it, sealed with a dedicated 256-bit installation key.
export function sessionStore(directory: string, key: Buffer): SessionStore {
  if (key.length !== 32) throw new Error("Invalid companion key.");
  const file = join(directory, "session.v1.enc");
  function open(data: Buffer) {
    const decipher = createDecipheriv("aes-256-gcm", key, data.subarray(0, 12));
    decipher.setAuthTag(data.subarray(12, 28));
    const bytes = Buffer.concat([decipher.update(data.subarray(28)), decipher.final()]);
    return validateStorageState(bytes) as unknown as SavedSession;
  }
  return {
    async load() {
      const info = await lstat(file);
      if (!info.isFile() || info.size > MAX_SESSION_BYTES + 28) throw new Error("Invalid session.");
      return open(await readFile(file));
    },
    seal(bytes) {
      validateStorageState(bytes);
      const nonce = randomBytes(12);
      const cipher = createCipheriv("aes-256-gcm", key, nonce);
      const encrypted = Buffer.concat([cipher.update(bytes), cipher.final()]);
      return Buffer.concat([nonce, cipher.getAuthTag(), encrypted]);
    },
    async commit(sealed) {
      // Authenticate the worker reply before replacing the existing file.
      open(sealed);
      const candidate = join(directory, randomUUID() + ".enc");
      try {
        await writeFile(candidate, sealed, { flag: "wx", mode: 0o600 });
        await rename(candidate, file);
      } finally {
        await rm(candidate, { force: true });
      }
    },
    async forget() {
      await rm(file, { force: true });
    },
  };
}
