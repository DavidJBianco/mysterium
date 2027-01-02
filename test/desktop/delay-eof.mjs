// Test-only preload for MenuCheck. Bound the hold even if the harness crashes.
import { existsSync, writeFileSync } from "node:fs";
import { join } from "node:path";
process.stdin.prependOnceListener("end", () => {
  const home = process.env.HOME;
  const until = Date.now() + 8000;
  const signal = new Int32Array(new SharedArrayBuffer(4));
  writeFileSync(join(home, "draining"), "", { flag: "wx" });
  while (existsSync(join(home, "hold")) && Date.now() < until) Atomics.wait(signal, 0, 0, 20);
});
