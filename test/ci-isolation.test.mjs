import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import test from "node:test";
import { execFileSync } from "node:child_process";

test("Artificium dependencies use locked release assets with the expected build and runtime scopes", async () => {
  const manifest = JSON.parse(await readFile(new URL("../package.json", import.meta.url), "utf8"));
  const { packages } = JSON.parse(await readFile(new URL("../package-lock.json", import.meta.url), "utf8"));
  for (const kind of ["build", "desktop", "server", "clients"]) {
    const name = "artificium-" + kind;
    const dev = kind === "build" || kind === "desktop";
    const entry = packages["node_modules/" + name];
    const url = `https://github.com/DavidJBianco/Artificium/releases/download/${entry.version}/${name}-${entry.version}.tgz`;
    assert.equal(manifest[dev ? "devDependencies" : "dependencies"][name], url);
    assert.equal(entry.resolved, url);
    assert.equal(Boolean(entry.dev), dev);
    assert.match(entry.integrity, /^sha512-[A-Za-z0-9+/]{86}==$/);
  }
});

test("offline safeguard: GitHub workflows cannot invoke authenticated tests", async () => {
  const workflowDirectory = new URL("../.github/workflows/", import.meta.url);
  const files = await readdir(workflowDirectory);
  const contents = await Promise.all(
    files.filter((file) => /\.ya?ml$/.test(file)).map((file) => readFile(new URL(file, workflowDirectory), "utf8"))
  );

  for (const content of contents) {
    assert.doesNotMatch(content, /npm run test:live|make live-test|make test-release|MYSTERIUM_SESSION_PATH/);
  }
});

test("offline safeguard: CI installs the locked Playwright version before its browser", async () => {
  const workflowDirectory = new URL("../.github/workflows/", import.meta.url);
  const files = await readdir(workflowDirectory);
  for (const file of files.filter((name) => /\.ya?ml$/.test(name))) {
    const content = await readFile(new URL(file, workflowDirectory), "utf8");
    const browserInstall = content.indexOf("npx playwright install");
    if (browserInstall < 0) continue;
    const lockedDependencies = content.lastIndexOf("make deps", browserInstall);
    assert.ok(lockedDependencies >= 0, `${file} must install locked dependencies before Playwright browsers`);
  }
});

test("release assets exclude the unsupported npm archive", async () => {
  const workflow = await readFile(
    new URL("../.github/workflows/release.yml", import.meta.url),
    "utf8"
  );
  assert.doesNotMatch(workflow, /npm pack|\.tgz\b/);
  assert.ok(workflow.indexOf("make desktop-dmg") < workflow.indexOf("git tag --annotate"));
  for (const verb of ["upload", "create"]) {
    assert.ok(workflow.includes('gh release ' + verb + ' "$TAG" bin/Mysterium.dmg bin/Mysterium.dmg.sha256 LICENSE'));
  }
});

test("CI exercises the minimum engine, both Node lines and both macOS installers", async () => {
  const ci = await readFile(new URL("../.github/workflows/ci.yml", import.meta.url), "utf8");
  assert.match(ci, /node-version: 22\.13\.0[\s\S]+make test-clean-install/);
  const cold = await readFile(new URL("./clean-install.sh", import.meta.url), "utf8");
  assert.match(cold, /npm_config_cache=.*npm_config_engine_strict=true[\s\S]+make deps[\s\S]+make test-compat/);
  assert.match(ci, /node: 22\b[\s\S]+node: 24\b[\s\S]+node-version: \$\{\{ matrix.node \}\}[\s\S]+make test-core/);
  assert.match(ci, /os: macos-15[\s\S]+os: macos-26[\s\S]+runs-on: \$\{\{ matrix.os \}\}/);
});

test("CI and release verify the installed app and never publish container images", async () => {
  for (const name of ["ci", "release"]) {
    const workflow = await readFile(new URL('../.github/workflows/' + name + '.yml', import.meta.url), "utf8");
    assert.ok(workflow.includes(name === "ci" ? "runs-on: ${{ matrix.os }}" : "runs-on: macos-15"));
    assert.match(workflow, /make desktop-dmg/);
    assert.match(workflow, /shasum -a 256 -c Mysterium\.dmg\.sha256/);
    assert.doesNotMatch(workflow, /docker|ghcr\.io|packages: write|Host Auth Helper|cmd\/mysterium-auth|make test-helper/i);
  }
});

test("release creation and retries keep prereleases out of Latest", async () => {
  const workflow = await readFile(new URL("../.github/workflows/release.yml", import.meta.url), "utf8");
  const step = workflow.split("      - name: Create or update GitHub release")[1].split("        run: |")[1];
  // Run only the publishing step with a shell stub and no external commands or credentials.
  const publish = (tag, exists) => execFileSync("/bin/bash", ["-ec", `
    gh() {
      if [[ "$2" == view ]]; then [[ "$EXISTS" == true ]]; return; fi
      echo "$@"
    }
    ${step}
  `], { encoding: "utf8", env: { PATH: "", TAG: tag, EXISTS: String(exists), GITHUB_SHA: "test" } });
  const alpha = publish("v2.0.0-alpha.1", false);
  assert.match(alpha, /release create v2\.0\.0-alpha\.1 .*--notes-file releases\/v2\.0\.0-alpha\.1\.md --prerelease --latest=false/);
  assert.match(publish("v2.0.0-beta.2", true), /release edit v2\.0\.0-beta\.2 --prerelease --latest=false\nrelease upload/);
  assert.match(publish("v9.8.7", false), /--generate-notes/);
  for (const exists of [true, false]) {
    assert.doesNotMatch(publish("v2.0.0", exists), /--prerelease|--latest=false|release edit/);
  }
});
