import { type ChildProcess } from "node:child_process";
import type { BrowserExecutor, Operation } from "../browser-operations.js";
import type { SessionResult } from "./browser.js";
export type Job = {
    kind: "tool";
    client: number;
    name: Operation;
    args: unknown[];
} | {
    kind: "verify";
} | {
    kind: "login";
    command: string;
};
export type Command = {
    kind: "start";
    key: string;
    idleMs: number;
} | {
    kind: "timeout";
    idleMs: number;
} | {
    kind: "finish";
} | {
    kind: "release";
    client: number;
} | {
    kind: "request";
    id: number;
    job: Job;
};
export type Response = {
    kind: "activity";
    active: boolean;
} | {
    kind: "session";
    result: SessionResult;
} | {
    kind: "signing";
} | {
    kind: "reply";
    id: number;
    value?: unknown;
    error?: string;
};
declare function launchWorker(): ChildProcess;
export declare class BrowserWorker {
    private readonly key;
    private idleMs;
    private readonly notify;
    private readonly report;
    private readonly launch;
    private current?;
    private sequence;
    private outstandingTools;
    constructor(key: string, idleMs: number, notify: (event: string) => void, report: (result: SessionResult) => void, launch?: typeof launchWorker);
    private start;
    private send;
    private retire;
    private request;
    client(): BrowserExecutor & {
        close(): void;
    };
    checkSaved(): Promise<SessionResult>;
    login(command: string): Promise<Buffer>;
    finish(): void;
    setIdleMs(idleMs: number): void;
    close(): void;
}
export {};
//# sourceMappingURL=worker-host.d.ts.map