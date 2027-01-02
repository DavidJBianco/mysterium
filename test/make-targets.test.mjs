import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import test from "node:test";

function dryRun(target) {
  return spawnSync("make", ["-n", target], {
    cwd: new URL("..", import.meta.url),
    encoding: "utf8",
  });
}

function occurrences(value, pattern) {
  return [...value.matchAll(pattern)].length;
}

test("make test builds and runs the offline host suite without Docker", () => {
  const result = dryRun("test");
  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /npm run build/);
  assert.doesNotMatch(result.stdout, /go -C|mysterium-auth/);
  assert.match(result.stdout, /npm run test:offline/);
  assert.match(result.stdout, /npm run test:browser:only/);
  assert.doesNotMatch(result.stdout, /\bdocker\b|test:live/i);
  assert.equal(dryRun("test-core").stdout, result.stdout);
});

test("make test-release runs offline checks and the signed-in desktop suite", () => {
  const result = dryRun("test-release");
  assert.equal(result.status, 0, result.stderr);
  assert.equal(occurrences(result.stdout, /npm run test:browser:only/g), 1);
  assert.equal(occurrences(result.stdout, /MYSTERIUM_LIVE_TRANSPORT=desktop npm run test:live/g), 1);
  assert.doesNotMatch(result.stdout, /docker|package-desktop/);
  assert.match(dryRun("live-test-host").stdout, /MYSTERIUM_LIVE_TRANSPORT=host npm run test:live/);
});

test("targeted Make tests build only the artifacts they exercise", () => {
  const browser = dryRun("test-browser");
  assert.equal(browser.status, 0, browser.stderr);
  assert.match(browser.stdout, /npm run build/);
  assert.match(browser.stdout, /npm run test:browser:only/);
  assert.doesNotMatch(browser.stdout, /docker build|go -C/);

  for (const target of ["build", "desktop-test", "desktop-dmg"]) {
    const result = dryRun(target);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /npm run build/);
    assert.doesNotMatch(result.stdout, /docker|test:live|mysterium-auth/);
    if (target === "build") {
      assert.doesNotMatch(result.stdout, /go -C|swiftc/);
    } else {
      for (const command of ["build", "test", "vet"]) {
        assert.ok(result.stdout.includes("go -C cmd/mysterium " + command));
      }
    }
    if (target === "desktop-dmg") assert.match(result.stdout, /sh scripts\/desktop-dmg.sh/);
  }
  for (const target of ["image", "test-image", "test-docker", "release-catalog", "helper", "test-helper", "login", "sync-auth-version", "check-auth-version"]) {
    assert.notEqual(dryRun(target).status, 0, target);
  }
});

test("the obsolete make test-all target is removed", () => {
  const result = dryRun("test-all");
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /No rule to make target/);
});

test("local migration checks stay offline and separate from the default suite", () => {
  for (const target of ["test-upgrade", "test-rollback", "test-stress", "test-compat"]) {
    const result = dryRun(target);
    assert.equal(result.status, 0, result.stderr);
    assert.doesNotMatch(result.stdout, /test:live|MYSTERIUM_LIVE|test-release/);
    if (target === "test-stress") assert.match(result.stdout, /MYSTERIUM_STRESS=1/);
    else if (target === "test-compat") assert.match(result.stdout, /transport-browser.*client-setup-browser/);
    else assert.ok(result.stdout.includes("node test/desktop/transition.mjs " + target));
  }
  assert.doesNotMatch(dryRun("test").stdout, /transition\.mjs|MYSTERIUM_STRESS/);
});
