import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

import { releaseVersion } from "../scripts/release-version.mjs";
import { PACKAGE_VERSION } from "../dist/version.js";

test("the MCP server version comes from package.json", async () => {
  const packageJson = JSON.parse(
    await readFile(new URL("../package.json", import.meta.url), "utf8")
  );
  const packageLock = JSON.parse(
    await readFile(new URL("../package-lock.json", import.meta.url), "utf8")
  );

  assert.equal(PACKAGE_VERSION, packageJson.version);
  assert.equal(releaseVersion(packageJson, packageLock).version, PACKAGE_VERSION);
  assert.equal(packageJson.license, "MIT");
  assert.equal(packageLock.packages[""].license, "MIT");
  assert.match(
    PACKAGE_VERSION,
    /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z.-]+)?$/
  );
});

test("release metadata keeps prerelease labels out of Apple version fields", () => {
  const check = (version, build = 2, previous, lockVersion = version) => releaseVersion(
    { version, macOSBuild: build }, { version, packages: { "": { version: lockVersion } } }, previous
  );
  for (const version of ["2.0.0-alpha.1", "2.0.0-beta.10", "2.0.0-rc.1", "2.0.0"]) {
    assert.deepEqual(check(version, 2, { version: "1.2.0" }), { version, shortVersion: "2.0.0", build: 2 });
  }
  for (const invalid of ["2.0", "2.0.0-", "2.0.0-alpha..1", "2.0.0-alpha.01", "2.0.0-<tag>"]) {
    assert.throws(() => check(invalid), /Invalid release/);
  }
  assert.throws(() => check("2.0.0", 0), /positive integer/);
  assert.throws(() => check("2.0.0", 2, { version: "2.0.0-alpha.1", macOSBuild: 2 }), /increment/);
  assert.throws(() => check("2.0.0", 3, { version: "2.0.0", macOSBuild: 2 }), /Change the version/);
  assert.throws(() => check("2.0.0", 3, undefined, "1.2.0"), /versions differ/);
});

test("the repository includes the canonical MIT license terms", async () => {
  const license = await readFile(new URL("../LICENSE", import.meta.url), "utf8");
  assert.deepEqual(license.split("\n", 5), [
    "MIT License",
    "",
    "Copyright (c) 2026 DavidJBianco and Mysterium contributors",
    "Portions Copyright (c) 2026 ddb-mcp contributors",
    "",
  ]);
  assert.match(license, /Permission is hereby granted, free of charge/);
  assert.match(license, /THE SOFTWARE IS PROVIDED "AS IS"/);
  assert.doesNotMatch(license, /<year>|<copyright holders>/);
});

test("the generated read-only PDF viewer is self-contained and licensed", async () => {
  const packageJson = JSON.parse(await readFile(new URL("../package.json", import.meta.url), "utf8"));
  assert.equal(packageJson.devDependencies["@modelcontextprotocol/server-pdf"], undefined);
  assert.equal(packageJson.devDependencies["pdfjs-dist"], "6.2.108");
  assert.equal(packageJson.devDependencies["vite-plugin-singlefile"], "2.3.0");

  const viewer = await readFile(new URL("../dist/apps/character-pdf-viewer.html", import.meta.url), "utf8");
  assert.ok(viewer.length > 1_000_000);
  assert.match(viewer, /Mysterium PDF Viewer/);
  assert.match(viewer, /Download PDF/);
  assert.match(viewer, /Search this PDF/);
  assert.doesNotMatch(viewer, /Copy (?:text|JSON|image)|Download PNG/);
  assert.doesNotMatch(viewer, /<script[^>]+src=|<link[^>]+href=/i);

  for (const name of [
    "NOTICE.md",
    "modelcontextprotocol-ext-apps-LICENSE.txt",
    "pdfjs-dist-LICENSE.txt",
    "standard-schema-LICENSE.txt",
    "zod-LICENSE.txt",
  ]) {
    const license = await readFile(new URL(`../third_party/pdf-viewer/${name}`, import.meta.url), "utf8");
    assert.ok(license.length > 100, `${name} must contain its attribution or license text`);
  }
});

test("the generated stat-block viewer is self-contained and licensed", async () => {
  const packageJson = JSON.parse(await readFile(new URL("../package.json", import.meta.url), "utf8"));
  assert.equal(packageJson.devDependencies.html2canvas, "^1.4.1");
  assert.equal(packageJson.devDependencies.esbuild, undefined);
  assert.equal(packageJson.devDependencies.vite, "6.4.3");

  const viewer = await readFile(new URL("../dist/apps/stat-block-viewer.html", import.meta.url), "utf8");
  assert.ok(viewer.length > 100_000);
  assert.match(viewer, /Mysterium Stat Block Viewer/);
  assert.match(viewer, /Download PNG/);
  assert.doesNotMatch(viewer, /<script[^>]+src=|<link[^>]+href=/i);
  assert.doesNotMatch(viewer, /https:\/\/(?:unpkg|cdn)\./i);

  for (const name of ["NOTICE.md", "html2canvas-LICENSE.txt", "bundled-dependencies-LICENSES.txt"]) {
    const notice = await readFile(new URL(`../third_party/stat-block-viewer/${name}`, import.meta.url), "utf8");
    assert.ok(notice.length > 100);
  }
});
