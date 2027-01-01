// Invoked only by the native dashboard, outside the MCP server and its workers.
import { applyClient, inspectClient } from "artificium-clients";
import { readFileSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
function relayCommand(path) {
    const bundled = join(dirname(process.execPath), "mysterium");
    if (typeof path !== "string" || path.normalize() !== bundled.normalize())
        throw new Error("Invalid relay");
    // Foundation and Node can spell the same macOS filename differently. Preserve
    // the reviewed spelling only when it identifies this exact bundled helper.
    const actual = statSync(bundled, { bigint: true });
    const reviewed = statSync(path, { bigint: true });
    if (!actual.isFile() || reviewed.dev !== actual.dev || reviewed.ino !== actual.ino)
        throw new Error("Invalid relay");
    return path;
}
function run() {
    const request = JSON.parse(readFileSync(0, "utf8"));
    const home = homedir();
    let target;
    switch (request.client) {
        case "codex":
            target = { client: "codex", home, codexHome: process.env.CODEX_HOME };
            break;
        case "claude-desktop":
            target = { client: "claude-desktop", home };
            break;
        case "claude-code":
            target = { client: "claude-code", project: request.project };
            break;
        default: throw new Error("Unknown client");
    }
    const setup = {
        ...target, name: "mysterium",
        connection: {
            transport: "stdio", command: relayCommand(request.command),
            // Preserve the exact shape of the existing manual registrations.
            ...(target.client === "codex" ? {} : { args: [] }),
        },
    };
    if (request.action === "inspect")
        return inspectClient(setup);
    return applyClient(setup, request.revision, request.action, join(home, ".config", "mysterium", "desktop", "client-backups"));
}
try {
    process.umask(0o077);
    process.stdout.write(JSON.stringify(run()));
}
catch {
    // Settings and parser diagnostics may contain private client data.
    process.exitCode = 1;
}
//# sourceMappingURL=client-setup.js.map