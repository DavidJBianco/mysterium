# Live read-only testing

Live tests are a local release gate, not a GitHub Actions job. They make
authenticated, read-only requests to D&D Beyond. The suite never performs a
fresh login, clicks account controls, fills forms, or modifies D&D Beyond data.

Invoking `make live-test`, `make live-test-host`, or `make test-release` is the
explicit opt-in. No additional authorization environment flag is required.

## Desktop release suite

On an Apple Silicon Mac, install `pdfinfo` (Poppler) for PDF checks. Build
the candidate with `make desktop-dmg` and verify the checksum. This offline
stage installs, replaces and launches the packaged app in a disposable
location. GitHub Actions stops at offline verification.

For authorized live checks, quit all other copies and open the candidate at
`bin/desktop/Mysterium.app`. Check **Help → Technical details → Running copy**
to verify the path.
Sign in through the app. Run `make test-release` to run the host offline
suite followed by the [read-only checks below](#coverage-and-privacy).
`make live-test` and `make live-test-desktop` run only the desktop live stage.
They use the existing candidate's stdio relay and the running companion.
They never initiate login, open Keychain directly or export state. Stop if
the server is unavailable or signed out. Do not rebuild the app under a
running candidate.

For the separately authorized manual desktop sign-in check, confirm the
Keychain explanation appears before the first prompt. Check both installed
Chrome and the bundled fallback with disposable profiles, confirm that the
login page loads, then finish sign-in and look for **Session verified**.
Quit and reopen to check session reuse. Record only the browser choice,
prompt counts and pass or fail. Never record passwords or browser state.

## Host diagnostic suite

The secondary host suite requires an external Playwright storage-state file:

```bash
MYSTERIUM_SESSION_PATH=/absolute/path/to/session.json make live-test-host
```

The path must identify an existing file outside the repository. Do not copy it
into a fixture, build folder, log, CI secret, or artifact.

## Coverage and privacy

The suite reuses one MCP server/browser context and runs sequentially. It
checks session restoration, normalized character list/API retrieval, bounded
portrait image delivery when configured, rendered character-sheet PDF export
and bounded byte reconstruction, normalized campaign list/detail envelopes and
permission-safe availability states, generic page navigation and cursor
retrieval, bounded MCP image screenshot capture, global search result bounds,
Legacy classification, safe sourcebook-location shape, one public catalog
monster lookup and rendered
stat-block shape, library listing, sourcebook book/chapter
outlines, bounded chapter content, deterministic chapter and section cursor
continuation, section retrieval by ID and unique heading, image metadata shape,
and viewport screenshot delivery without filesystem persistence.

Assertions inspect shapes only. Test output must not contain names, IDs,
private URLs, character JSON or PDF contents, stat-block prose, campaign or sourcebook text, cookies, or the
session path. On failure, the suite prints only allowlisted diagnostics such as
the failing tool, error category, HTTP status, redacted D&D Beyond endpoint,
and safe error code; successful tests remain quiet. The PDF is reconstructed
only in the existing mode-restricted host temporary directory, checked against
its reported size and SHA-256, `%PDF-` signature, and `pdfinfo` page count, then
deleted unconditionally. Account-dependent cases
are explicitly skipped when the account has no character, campaign, or
sourcebook; a release remains blocked unless those required skips are accepted
and recorded as an exception.

Campaign live assertions never request invite or administration links. The
detail call exercises the default private-note policy but inspects only the
availability variant; it never logs or snapshots note content.

Fresh interactive login remains a manual release check. Mysterium exposes no
generic click or fill tool; any future mutation workflow requires separately
authorized write-only coverage and disposable, verifiably safe account state.

## Mutating live-test isolation

The repository currently has no mutating live tests. If an explicitly
authorized write workflow gains live coverage, keep it out of both read-only
commands above. Expose separate host and desktop Make targets named
`make live-test-write-host` and `make live-test-write`, and require a dedicated
write-test authorization flag in addition to the normal live-session
prerequisites.

Keep any write-test runner independent of the read-only suite. Before
either write command is run, its documentation must identify the exact account
changes, disposable-data requirements, dry run, before/after checks, cleanup,
and expected partial-failure behavior. A write suite is never part of the
default release gate unless the user explicitly authorizes that exact run.

## Release record

Add a record like this to the `dev` to `main` release PR:

```text
Live test commit: <full commit SHA>
Command: make test-release
Result: pass | fail
Skips: none | <structural test names and approved reason>
Manual fresh-login check: pass | not run with approved exception
Desktop candidate path verified and checksum passed: yes | no
```

Never paste the real session path or any returned account content into the PR.

## Historical release verification

### v1.1.0

- Release PR: [#22](https://github.com/DavidJBianco/mysterium/pull/22)
- Release commit: `3c0367b0252ae5c784ef7a9658dc15ddd0077597`
- Local release gate: `make test-release` passed at candidate commit
  `9425c72b62b9109f02756c0ab2a49a07e37f7741` with 19 live tests passed,
  0 failed, and 0 skipped. The non-live Docker MCP Toolkit routed-profile
  check was skipped because its runtime was unavailable; its offline catalog
  contract check passed.
- GitHub Release: [v1.1.0](https://github.com/DavidJBianco/mysterium/releases/tag/v1.1.0),
  targeting the exact release commit. All five helper archives passed their
  published checksums, contained the expected executable and `LICENSE`, and
  the published catalog pinned `ghcr.io/davidjbianco/mysterium:v1.1.0`.
- Published image index:
  `sha256:02c0dc7d50e51f3258599b69e3a90784ffbf22d0beb8a95f67c05d484ad9ddf3`.
  Its `linux/amd64` and `linux/arm64` manifests were pulled by immutable
  digest and each passed the six production-image hardening and runtime smoke
  tests. The amd64 test ran under Docker emulation on an arm64 host.
- Both architecture manifests have attached SPDX SBOM and SLSA provenance
  statements. Their OCI labels identify version `1.1.0`, the MIT license, the
  repository source, and the exact release commit. Runtime checks confirmed
  the non-root `mcp` user and expected entrypoint, and found no session,
  credential, test, or repository material in the image.
