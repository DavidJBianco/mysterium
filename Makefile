.DEFAULT_GOAL := help

DEPS_STAMP := node_modules/.package-lock.json
.PHONY: help deps build build-server check audit test test-core test-offline test-browser test-release live-test-host live-test run

help:
	@printf '%s\n' \
		'make deps         Install the locked Node dependencies when needed' \
		'make desktop-icons  Render the app, installer and menu bar artwork' \
		'make desktop      Build the Apple Silicon menu bar app' \
		'make test-desktop-helper  Test and vet the embedded Go helper' \
		'make desktop-test Build and exercise the app without a session' \
		'make desktop-dmg  Test and package the local macOS disk image' \
		'make live-test-desktop  Run read-only tests through a running signed-in companion' \
		'make build        Build the standalone server and viewers' \
		'make check        Run lint and type checks' \
		'make test         Run offline host and browser tests' \
		'make test-core    Alias for make test' \
		'make test-browser Run only the synthetic browser UI tests' \
		'make test-compat  Build and exercise desktop protocols without Chromium' \
		'make test-clean-install  Fetch locked dependencies in a fresh directory and run test-compat' \
		'make test-stress  Repeat offline worker, transport and slow-reader checks' \
		'make test-upgrade  Replace a trusted PREVIOUS_DMG with this build in a temporary folder' \
		'make test-rollback  Test upgrade and restore the trusted PREVIOUS_DMG' \
		'make test-release Run offline tests and the opt-in desktop live suite' \
		'make live-test    Run the opt-in, read-only desktop live suite' \
		'make live-test-host  Run the opt-in host live suite' \
		'make audit        Audit production npm dependencies' \
		'make run          Run the development server over stdio'

deps: $(DEPS_STAMP)

$(DEPS_STAMP): package.json package-lock.json
	npm ci

build: build-server

build-server: deps
	npm run build

check: deps
	npm run lint
	npm run typecheck

audit: deps
	npm audit --audit-level=high --omit=dev

test: check test-offline

test-core: test

test-offline: build-server
	npm run test:offline
	npm run test:browser:only

test-browser: build-server
	npm run test:browser:only

.PHONY: test-compat test-clean-install test-stress test-upgrade test-rollback

test-clean-install:
	sh test/clean-install.sh

test-compat: build-server
	node --test --test-concurrency=1 test/transport-browser.test.mjs test/client-setup-browser.test.mjs

test-stress: build-server
	@set -e; for pass in 1 2 3; do \
		echo "Stress pass $$pass of 3"; \
		MYSTERIUM_STRESS=1 node --expose-gc --test --test-concurrency=1 \
			test/desktop-browser.test.mjs test/transport-browser.test.mjs; \
	done

test-upgrade test-rollback: desktop bin/menu-check
	node test/desktop/transition.mjs $@

# The live checks use the signed-in candidate without overwriting its bundle.
test-release: test
	$(MAKE) live-test-desktop

live-test-host: build-server
	MYSTERIUM_LIVE_TRANSPORT=host npm run test:live

live-test: live-test-desktop

run:
	@$(MAKE) build-server >&2
	@node dist/index.js

.PHONY: desktop-icons desktop desktop-test desktop-dmg test-desktop-helper

test-desktop-helper:
	test -z "$$(gofmt -l cmd/mysterium)"
	go -C cmd/mysterium test ./...
	go -C cmd/mysterium vet ./...

desktop-icons:
	mkdir -p bin/artwork
	swift -module-cache-path bin/swift-cache scripts/desktop-icons.swift bin/artwork
	iconutil -c icns bin/artwork/Mysterium.iconset -o bin/artwork/Mysterium.icns
	iconutil -c icns bin/artwork/Mysterium-installer.iconset -o bin/artwork/Mysterium-installer.icns

desktop: build-server desktop-icons
	test "$$(uname -s)-$$(uname -m)" = Darwin-arm64
	mkdir -p bin
	go -C cmd/mysterium build -trimpath -ldflags "-s -w" -o "$(CURDIR)/bin/mysterium" .
	sh scripts/build-menu.sh MysteriumMenu
	node scripts/package-desktop.mjs

bin/menu-check: $(DEPS_STAMP) companion/Package.swift scripts/build-menu.sh $(wildcard companion/macos/*.swift) test/desktop/MenuCheck.swift
	sh scripts/build-menu.sh MenuCheck

desktop-test: desktop bin/menu-check test-desktop-helper
	bin/menu-check "$(CURDIR)/bin/desktop/Mysterium.app/Contents"
	node --test test/desktop/package.mjs

desktop-dmg: desktop bin/menu-check test-desktop-helper
	sh scripts/desktop-dmg.sh

.PHONY: live-test-desktop
live-test-desktop: deps
	test -x bin/desktop/Mysterium.app/Contents/MacOS/mysterium
	MYSTERIUM_LIVE_TRANSPORT=desktop npm run test:live
