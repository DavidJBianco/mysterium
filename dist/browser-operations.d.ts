import type { BrowserContext } from "playwright";
import { getCharacter, getCharacterPortrait, listCharacters } from "./tools/character.js";
import { acquireCharacterPdf } from "./tools/character-pdf.js";
import { getCampaign, listMyCampaigns } from "./tools/campaign.js";
import { listLibrary, readBook } from "./tools/library.js";
import { capturePageScreenshot, readPage } from "./tools/navigate.js";
import { search } from "./tools/search.js";
import { extractStatBlock, getStatBlock, type StatBlockRequest } from "./tools/stat-block.js";
declare const operations: {
    getCharacter: typeof getCharacter;
    getCharacterPortrait: typeof getCharacterPortrait;
    listCharacters: typeof listCharacters;
    acquireCharacterPdf: typeof acquireCharacterPdf;
    getCampaign: typeof getCampaign;
    listMyCampaigns: typeof listMyCampaigns;
    listLibrary: typeof listLibrary;
    readBook: typeof readBook;
    capturePageScreenshot: typeof capturePageScreenshot;
    readPage: typeof readPage;
    search: typeof search;
    extractStatBlock: typeof extractStatBlock;
    getStatBlock: typeof getStatBlock;
    viewStatBlock(context: BrowserContext, request: StatBlockRequest): Promise<{
        resolution: import("./tools/stat-block.js").StatBlockResolution;
        statBlock: import("./tools/stat-block.js").StatBlock | undefined;
    }>;
};
export type Operation = keyof typeof operations;
export type Arguments<K extends Operation> = Parameters<(typeof operations)[K]> extends [BrowserContext, ...infer A] ? A : never;
export type Result<K extends Operation> = Promise<Awaited<ReturnType<(typeof operations)[K]>>>;
export interface BrowserExecutor {
    execute<K extends Operation>(name: K, args: Arguments<K>): Result<K>;
}
export declare function perform<K extends Operation>(context: BrowserContext, name: K, args: Arguments<K>): Result<K>;
export {};
//# sourceMappingURL=browser-operations.d.ts.map