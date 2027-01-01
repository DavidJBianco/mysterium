import { once } from "node:events";
import { createServer as socketServer } from "node:net";
import type { BrowserScope } from "../index.js";
import type { BrowserExecutor } from "../browser-operations.js";

interface LocalOptions {
  socket: string;
  http?: { port: number; token: string };
  client: () => (BrowserScope | BrowserExecutor) & { close(): void };
  count?: (clients: number) => void;
}

async function createLocalHost(options: LocalOptions) {
  const [{ createHost }, { createServer }, { CharacterPdfStore }] = await Promise.all([
    import("artificium-server"), import("../index.js"), import("../tools/character-pdf.js"),
  ]);
  // Discovery can replace an SDK server without replacing its connection.
  const readers = new WeakMap<AbortSignal, {
    browser: ReturnType<LocalOptions["client"]>;
    pdf: InstanceType<typeof CharacterPdfStore>;
  }>();
  const report = () => options.count?.(host.count);
  const host = createHost({
    limit: 12, requestLimit: 64, maxBytes: 1024 * 1024, stdioIdleMs: false, httpIdleMs: 60 * 60 * 1000,
    onOpen: report, onClose: report,
    create({ signal, instanceSignal }) {
      signal.throwIfAborted();
      let reader = readers.get(signal);
      if (!reader) {
        const browser = options.client();
        reader = { browser, pdf: new CharacterPdfStore() };
        readers.set(signal, reader);
        signal.addEventListener("abort", () => {
          readers.delete(signal);
          browser.close();
        }, { once: true });
      }
      return createServer(reader.browser, { characterPdfStore: reader.pdf, signal: instanceSignal });
    },
  });
  return host;
}

export async function serveLocal(options: LocalOptions) {
  let generation = 0;
  let changing = false;
  let stopped = false;
  let loading: ReturnType<typeof createLocalHost> | undefined;
  let host: undefined | Awaited<ReturnType<typeof createLocalHost>>;
  // A stdio-only menu should not load the SDK or browser tools until first use.
  const load = () => loading ??= createLocalHost(options).then(value => host = value);
  const local = socketServer(socket => {
    socket.on("error", () => socket.destroy());
    if (stopped || changing) return socket.destroy();
    const current = generation;
    void load().then(value => {
      if (current !== generation) socket.destroy();
      else value.accept(socket);
    }).catch(() => socket.destroy());
  });

  async function changeAccount(commit: () => Promise<void>) {
    if (stopped || changing) throw new Error("Account change in progress.");
    changing = true;
    try {
      generation++;
      host?.invalidate();
      await commit();
    } finally {
      changing = false;
    }
  }

  async function close() {
    local.close();
    stopped = true;
    generation++;
    await host?.close();
  }
  try {
    await once(local.listen(options.socket), "listening");
    let address;
    if (options.http) {
      const listener = await load();
      const url = new URL(await listener.listenHttp({
        ...options.http, legacy: "stateful", modern: false, localhost: true, capacityStatus: 503,
        authorize: () => !stopped && !changing,
      }));
      address = { address: url.hostname, port: Number(url.port), family: "IPv4" };
    }
    return { close, changeAccount, address };
  } catch (error) {
    await close();
    throw error;
  }
}
