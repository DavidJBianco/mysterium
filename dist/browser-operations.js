import { getCharacter, getCharacterPortrait, listCharacters } from "./tools/character.js";
import { acquireCharacterPdf } from "./tools/character-pdf.js";
import { getCampaign, listMyCampaigns } from "./tools/campaign.js";
import { listLibrary, readBook } from "./tools/library.js";
import { capturePageScreenshot, readPage } from "./tools/navigate.js";
import { search } from "./tools/search.js";
import { extractStatBlock, getStatBlock, resolveStatBlock } from "./tools/stat-block.js";
// Only these operations cross the private desktop worker boundary. MCP validation,
// per-connection capabilities and PDF handles stay with the long-lived server.
const operations = {
    getCharacter, getCharacterPortrait, listCharacters, acquireCharacterPdf,
    getCampaign, listMyCampaigns, listLibrary, readBook, capturePageScreenshot,
    readPage, search, extractStatBlock, getStatBlock,
    async viewStatBlock(context, request) {
        const resolution = await resolveStatBlock(context, request);
        const statBlock = resolution.kind === "resolved"
            ? await extractStatBlock(context, resolution.candidate.id, resolution.candidate.url)
            : undefined;
        return { resolution, statBlock };
    },
};
export function perform(context, name, args) {
    if (!Object.hasOwn(operations, name))
        throw new Error("Unknown browser operation.");
    const operation = operations[name];
    return operation(context, ...args);
}
//# sourceMappingURL=browser-operations.js.map