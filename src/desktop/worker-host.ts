import { fork, type ChildProcess } from "node:child_process";
import type { Arguments, BrowserExecutor, Operation, Result } from "../browser-operations.js";
import type { SessionResult } from "./browser.js";

export type Job =
  | { kind: "tool"; client: number; name: Operation; args: unknown[] }
  | { kind: "verify" }
  | { kind: "login"; command: string };

export type Command =
  | { kind: "start"; key: string; idleMs: number }
  | { kind: "timeout"; idleMs: number }
  | { kind: "finish" }
  | { kind: "release"; client: number }
  | { kind: "request"; id: number; job: Job };

export type Response =
  | { kind: "activity"; active: boolean }
  | { kind: "session"; result: SessionResult }
  | { kind: "signing" }
  | { kind: "reply"; id: number; value?: unknown; error?: string };

interface Worker {
  child: ChildProcess;
  active: boolean;
  pending: Map<number, { resolve(value: unknown): void; reject(error: Error): void }>;
}

function launchWorker() {
  return fork(new URL("./worker.js", import.meta.url), [], {
    stdio: ["ignore", "ignore", "inherit", "ipc"], serialization: "advanced", execArgv: [],
  });
}

// One private child for all connections. Client IDs survive idle shutdown, but
// pages and contexts belong to one worker generation only.
export class BrowserWorker {
  private current?: Worker;
  private sequence = 0;
  private outstandingTools = 0;

  constructor(
    private readonly key: string,
    private idleMs: number,
    private readonly notify: (event: string) => void,
    private readonly report: (result: SessionResult) => void,
    private readonly launch = launchWorker,
  ) {}

  private start() {
    const worker: Worker = { child: this.launch(), active: false, pending: new Map() };
    this.current = worker;
    const lost = () => this.retire(worker);
    worker.child.once("error", lost);
    worker.child.once("exit", lost);
    worker.child.once("disconnect", lost);
    worker.child.on("message", (message: Response) => {
      if (this.current !== worker) return;
      switch (message.kind) {
        case "activity":
          worker.active = message.active;
          this.notify(message.active ? "active" : "idle");
          break;
        case "session": this.report(message.result); break;
        case "signing": this.notify("signing"); break;
        case "reply": {
          const call = worker.pending.get(message.id);
          worker.pending.delete(message.id);
          if (message.error !== undefined) call?.reject(new Error(message.error));
          else call?.resolve(message.value);
          break;
        }
      }
      // Don't race a new request with the old context's idle notification.
      if (!worker.active && !worker.pending.size) this.retire(worker);
    });
    this.send(worker, { kind: "start", key: this.key, idleMs: this.idleMs });
    return worker;
  }

  private send(worker: Worker, command: Command) {
    try {
      worker.child.send(command, error => { if (error) this.retire(worker); });
    } catch {
      this.retire(worker);
    }
  }

  private retire(worker: Worker) {
    if (this.current !== worker) return;
    this.current = undefined;
    if (worker.active) this.notify("idle");
    for (const call of worker.pending.values()) call.reject(new Error("Browser worker stopped. Retry the request."));
    worker.pending.clear();
    if (worker.child.connected) worker.child.disconnect();
  }

  private async request(job: Job): Promise<unknown> {
    const worker = this.current ?? this.start();
    if (!this.current) throw new Error("Could not start the browser worker. Please retry.");
    const id = ++this.sequence;
    return new Promise((resolve, reject) => {
      worker.pending.set(id, { resolve, reject });
      this.send(worker, { kind: "request", id, job });
    });
  }

  client(): BrowserExecutor & { close(): void } {
    const client = ++this.sequence;
    let closed = false;
    return {
      execute: <K extends Operation>(name: K, args: Arguments<K>) => {
        if (closed) return Promise.reject(new Error("Client disconnected."));
        // MCP cancellation can free a transport slot before Playwright finishes.
        // Count queued and active tool jobs until the worker replies or retires.
        if (this.outstandingTools >= 64) {
          return Promise.reject(new Error("Browser busy. This request was not started. Try again in a few seconds."));
        }
        this.outstandingTools++;
        return this.request({ kind: "tool", client, name, args })
          .finally(() => { this.outstandingTools--; }) as Result<K>;
      },
      close: () => {
        closed = true;
        if (this.current) this.send(this.current, { kind: "release", client });
      },
    };
  }

  checkSaved() { return this.request({ kind: "verify" }) as Promise<SessionResult>; }
  login(command: string) { return this.request({ kind: "login", command }) as Promise<Buffer>; }
  finish() { if (this.current) this.send(this.current, { kind: "finish" }); }

  setIdleMs(idleMs: number) {
    this.idleMs = idleMs;
    if (this.current) this.send(this.current, { kind: "timeout", idleMs });
  }

  close() { if (this.current) this.retire(this.current); }
}
