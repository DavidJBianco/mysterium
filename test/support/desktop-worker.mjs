import { chromium } from "playwright";
import { DesktopBrowser } from "../../dist/desktop/browser.js";
import { runWorker } from "../../dist/desktop/worker.js";
import { installSyntheticRoutes } from "./synthetic-routes.mjs";

runWorker((store, idleMs, activity) => new DesktopBrowser(store, idleMs,
  () => chromium.launch({ headless: true, executablePath: process.env.TEST_CHROMIUM }), async context => {
    await context.setOffline(true);
    await installSyntheticRoutes(context);
    await context.route("**/held-read", async route => {
      // The parent will retire this worker with one navigation in flight
      // and a second request queued on the same browser context.
      process.send({ kind: "held-read" });
      await new Promise(resolve => process.once("disconnect", resolve));
      await route.abort().catch(() => {});
    });
    await context.route("https://www.dndbeyond.com/", route => route.abort("internetdisconnected"));
    await context.route("**/session-expired", route =>
      route.fulfill({ contentType: "text/html", body: "<a href='/login'>Sign In</a>" }));
  }, activity), async (store, command) => {
    if (command === "cancel") throw new Error("Cancelled");
    const synthetic = await store.load();
    synthetic.cookies[0].value = "replacement-only";
    return store.seal(Buffer.from(JSON.stringify(synthetic)));
  });

process.on("message", command => {
  if (command.job?.args?.[0]?.url?.endsWith("/queued-read")) process.send({ kind: "queued-read" });
});
