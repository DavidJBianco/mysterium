import type { ClientBrowser } from "./browser.js";
interface LocalOptions {
    socket: string;
    http?: {
        port: number;
        token: string;
    };
    client: () => ClientBrowser;
    count?: (clients: number) => void;
}
export declare function serveLocal(options: LocalOptions): Promise<{
    close: () => void;
    disconnect: () => void;
    address: string | import("node:net").AddressInfo | null | undefined;
}>;
export {};
//# sourceMappingURL=transports.d.ts.map