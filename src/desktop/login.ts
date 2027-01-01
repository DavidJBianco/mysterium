import { spawn } from "node:child_process";
import { once } from "node:events";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { MAX_SESSION_BYTES, validateStorageState } from "../session-state.js";
import { DesktopBrowser } from "./browser.js";
import type { SavedSession, SessionStore } from "./vault.js";

export async function acceptLogin(store: SessionStore, bytes: Buffer, check: (session: SavedSession) => Promise<void>) {
  const state = validateStorageState(bytes) as unknown as SavedSession;
  await check(state);
  return store.seal(bytes);
}

async function verify(session: SavedSession) {
  const browser = new DesktopBrowser({ load: async () => session });
  try {
    await browser.client().run(async () => {});
  } finally {
    await browser.close();
  }
}

// Only the native sign-in dialog selects an installed, signature-checked Chrome.
// The control pipe accepts fixed choices, never arbitrary executable paths.
export function loginBrowser(command: string, home: string, bundled: string): string {
  if (command === "login") return bundled;
  if (command !== "login-chrome" && command !== "login-user-chrome") throw new Error("Unknown login browser.");
  const base = command === "login-chrome" ? "/" : home;
  return join(base, "Applications", "Google Chrome.app", "Contents", "MacOS", "Google Chrome");
}

async function capture(command: string, ready: (finish: () => void) => void) {
  const { chromium } = await import("playwright");
  const helper = spawn(join(dirname(process.execPath), "mysterium"), [
    "--login", loginBrowser(command, homedir(), chromium.executablePath()),
  ], {
    stdio: ["pipe", "ignore", "ignore", "pipe"],
  });
  const output = helper.stdio[3];
  if (!output || !("read" in output)) throw new Error("Missing sign-in pipe.");
  const chunks: Buffer[] = [];
  let size = 0;
  output.on("data", (chunk: Buffer) => {
    size += chunk.length;
    if (size > MAX_SESSION_BYTES) helper.kill();
    else chunks.push(chunk);
  });
  helper.stdin?.on("error", () => {});
  ready(() => helper.stdin?.end("\n"));
  const [code] = await once(helper, "close");
  if (code !== 0 || size > MAX_SESSION_BYTES) throw new Error("Sign-in failed.");
  return Buffer.concat(chunks);
}

export async function signIn(store: SessionStore, command: string, ready: (finish: () => void) => void) {
  const bytes = await capture(command, ready);
  return acceptLogin(store, bytes, verify);
}
