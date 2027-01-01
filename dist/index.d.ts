import { McpServer } from "@modelcontextprotocol/server";
import type { BrowserContext } from "playwright";
import { type BrowserExecutor } from "./browser-operations.js";
import { type CharacterPortraitDependencies } from "./tools/character.js";
import { CharacterPdfStore, type CharacterPdfDependencies } from "./tools/character-pdf.js";
export type BrowserContextProvider = () => Promise<BrowserContext>;
export interface BrowserScope {
    run<T>(operation: (context: BrowserContext) => Promise<T>): Promise<T>;
}
export interface ServerOptions {
    signal?: AbortSignal;
    characterPdfStore?: CharacterPdfStore;
    characterPdfDependencies?: CharacterPdfDependencies;
    characterPortraitDependencies?: CharacterPortraitDependencies;
}
export declare function createServer(provider?: BrowserContextProvider | BrowserScope | BrowserExecutor, options?: ServerOptions): McpServer;
//# sourceMappingURL=index.d.ts.map