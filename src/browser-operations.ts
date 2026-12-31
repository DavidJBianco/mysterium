import type { BrowserContext } from "playwright";
import { getCharacter, getCharacterPortrait, listCharacters } from "./tools/character.js";
import { acquireCharacterPdf } from "./tools/character-pdf.js";
import { getCampaign, listMyCampaigns } from "./tools/campaign.js";
import { listLibrary, readBook } from "./tools/library.js";
import { capturePageScreenshot, readPage } from "./tools/navigate.js";
import { search } from "./tools/search.js";
import { extractStatBlock, getStatBlock, resolveStatBlock, type StatBlockRequest } from "./tools/stat-block.js";

// Only these operations cross the private desktop worker boundary. MCP validation,
// per-connection capabilities and PDF handles stay with the long-lived server.
const operations = {
  getCharacter, getCharacterPortrait, listCharacters, acquireCharacterPdf,
  getCampaign, listMyCampaigns, listLibrary, readBook, capturePageScreenshot,
  readPage, search, extractStatBlock, getStatBlock,
  async viewStatBlock(context: BrowserContext, request: StatBlockRequest) {
    const resolution = await resolveStatBlock(context, request);
    const statBlock = resolution.kind === "resolved"
      ? await extractStatBlock(context, resolution.candidate.id, resolution.candidate.url)
      : undefined;
    return { resolution, statBlock };
  },
};

export type Operation = keyof typeof operations;
export type Arguments<K extends Operation> = Parameters<(typeof operations)[K]> extends [BrowserContext, ...infer A] ? A : never;
export type Result<K extends Operation> = Promise<Awaited<ReturnType<(typeof operations)[K]>>>;

export interface BrowserExecutor {
  execute<K extends Operation>(name: K, args: Arguments<K>): Result<K>;
}

export function perform<K extends Operation>(context: BrowserContext, name: K, args: Arguments<K>): Result<K> {
  if (!Object.hasOwn(operations, name)) throw new Error("Unknown browser operation.");
  const operation = operations[name] as unknown as (context: BrowserContext, ...args: Arguments<K>) => Result<K>;
  return operation(context, ...args);
}
