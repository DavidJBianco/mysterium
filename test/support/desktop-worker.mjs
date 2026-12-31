import { chromium } from "playwright";
import { DesktopBrowser } from "../../dist/desktop/browser.js";
import { runWorker } from "../../dist/desktop/worker.js";
import { installSyntheticRoutes } from "./synthetic-routes.mjs";

runWorker((store, idleMs, activity) => new DesktopBrowser(store, idleMs,
  () => chromium.launch({ headless: true, executablePath: process.env.TEST_CHROMIUM }), async context => {
    await context.setOffline(true);
    await installSyntheticRoutes(context);
    await context.route("https://www.dndbeyond.com/", route => route.abort("internetdisconnected"));
    await context.route("**/session-expired", route =>
      route.fulfill({ contentType: "text/html", body: "<a href='/login'>Sign In</a>" }));
  }, activity));
