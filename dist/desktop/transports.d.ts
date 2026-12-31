import type { BrowserScope } from "../index.js";
import type { BrowserExecutor } from "../browser-operations.js";
interface LocalOptions {
    socket: string;
    http?: {
        port: number;
        token: string;
    };
    client: () => (BrowserScope | BrowserExecutor) & {
        close(): void;
    };
    count?: (clients: number) => void;
}
export declare function serveLocal(options: LocalOptions): Promise<{
    close: () => void;
    disconnect: () => void;
    address: string | import("node:net").AddressInfo | null | undefined;
}>;
export {};
//# sourceMappingURL=transports.d.ts.map