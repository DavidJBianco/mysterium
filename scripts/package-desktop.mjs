import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFile, cp, mkdir, mkdtemp, readFile, rename, rm, writeFile } from "node:fs/promises";
import { basename, dirname, join, resolve } from "node:path";
import { chromium } from "playwright";
import { releaseVersion } from "./release-version.mjs";

// Pin a standalone runtime. Homebrew's node executable needs libraries on the build machine.
const runtime = "node-v24.24.0-darwin-arm64";
const checksum = "a729e07b7a04780eaf657544ab0a6d6c25a64a06f835cbc4caf50d9fe4126e14";
const archive = resolve(process.env.MYSTERIUM_NODE_ARCHIVE || "bin/" + runtime + ".tar.gz");
const run = (command, ...args) => execFileSync(command, args, { stdio: "inherit" });
const digest = async file => createHash("sha256").update(await readFile(file)).digest("hex");

const stage = await mkdtemp(resolve("bin/build-"));
const app = join(stage, "Mysterium.app");
const contents = join(app, "Contents");
const mac = join(contents, "MacOS");
const resources = join(contents, "Resources");
try {
  await mkdir(mac, { recursive: true });
  await mkdir(resources);
  await copyFile("bin/artwork/Mysterium.icns", join(resources, "Mysterium.icns"));
  await copyFile("companion/artwork/Menu.svg", join(resources, "Menu.svg"));
  if (!process.env.MYSTERIUM_NODE_ARCHIVE && await digest(archive).catch(() => "") !== checksum) {
    const download = join(stage, "runtime.tar.gz");
    run("curl", "--fail", "--location", "--proto", "=https", "--max-time", "180",
      "-o", download, "https://nodejs.org/dist/v24.24.0/" + runtime + ".tar.gz");
    if (await digest(download) !== checksum) throw new Error("Node archive checksum mismatch");
    await rename(download, archive);
  }
  if (await digest(archive) !== checksum) throw new Error("Node archive checksum mismatch");
  run("tar", "-xzf", archive, "-C", stage, runtime + "/bin/node", runtime + "/LICENSE");
  await copyFile(join(stage, runtime, "bin/node"), join(mac, "node"));
  await copyFile(join(stage, runtime, "LICENSE"), join(resources, "Node-LICENSE"));
  run("codesign", "--verify", "--strict", join(mac, "node"));
  for (const name of ["MysteriumMenu", "mysterium"]) await copyFile("bin/" + name, join(mac, name));
  const metadata = JSON.parse(await readFile("package.json"));
  const lock = JSON.parse(await readFile("package-lock.json"));
  const { version, shortVersion, build } = releaseVersion(metadata, lock);
  const copy = (source, dest, filter) => cp(source, dest, { recursive: true, verbatimSymlinks: true, filter });
  for (const path of ["package.json", "LICENSE", "third_party"]) await copy(path, join(resources, path));
  await copy("dist", join(resources, "dist"), path => !path.endsWith(".map") && !path.endsWith(".d.ts"));
  for (const [path, dependency] of Object.entries(lock.packages)) {
    if (!path || dependency.dev) continue;
    await copy(path, join(resources, path), file => file === path || basename(file) !== "node_modules");
  }
  const revision = JSON.parse(await readFile("node_modules/playwright-core/browsers.json"))
    .browsers.find(browser => browser.name === "chromium").revision;
  let browser = chromium.executablePath();
  while (basename(browser) !== "chromium-" + revision) {
    if (dirname(browser) === browser) throw new Error("Install the locked Playwright Chromium build.");
    browser = dirname(browser);
  }
  // Preserve Chromium's framework symlinks and signatures. Exclude cache validation markers.
  const platform = "chrome-mac-arm64";
  const destination = join(resources, "browsers", basename(browser), platform);
  await mkdir(dirname(destination), { recursive: true });
  run("ditto", join(browser, platform), destination);

  await writeFile(join(contents, "Info.plist"), `<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.davidjbianco.Mysterium</string>
<key>CFBundleExecutable</key><string>MysteriumMenu</string>
<key>CFBundleIconFile</key><string>Mysterium.icns</string>
<key>CFBundleName</key><string>Mysterium</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>${shortVersion}</string>
<key>CFBundleVersion</key><string>${build}</string>
<key>MysteriumVersion</key><string>${version}</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>15.0</string>
</dict></plist>\n`);
  run("codesign", "--force", "--sign", "-", app);
  run("codesign", "--verify", "--strict", app);
  await mkdir("bin/desktop", { recursive: true });
  await rm("bin/desktop/Mysterium.app", { recursive: true, force: true });
  await rename(app, "bin/desktop/Mysterium.app");
} finally {
  await rm(stage, { force: true, recursive: true });
}
