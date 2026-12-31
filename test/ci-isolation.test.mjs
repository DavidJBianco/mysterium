import assert from "node:assert/strict";
import { readFile, readdir } from "node:fs/promises";
import test from "node:test";
import { execFileSync } from "node:child_process";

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

test("CI and release verify the installed app and never publish container images", async () => {
  for (const name of ["ci", "release"]) {
    const workflow = await readFile(new URL('../.github/workflows/' + name + '.yml', import.meta.url), "utf8");
    assert.match(workflow, /runs-on: macos-15[\s\S]+make desktop-dmg/);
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
