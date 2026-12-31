.DEFAULT_GOAL := help

BIN_DIR ?= bin
AUTH_HELPER := $(BIN_DIR)/mysterium-auth
AUTH_HELPER_ABS := $(abspath $(AUTH_HELPER))
DEPS_STAMP := node_modules/.package-lock.json
override PACKAGE_VERSION := $(shell node -p "require('./package.json').version")
AUTH_LDFLAGS = -s -w -X main.version=$(PACKAGE_VERSION)

.PHONY: help deps build build-server helper sync-auth-version check-auth-version check audit test test-core test-offline test-browser test-helper test-release live-test-host live-test login run

help:
	@printf '%s\n' \
		'make deps         Install the locked Node dependencies when needed' \
		'make desktop-icons  Render the app, installer and menu bar artwork' \
		'make desktop      Build the Apple Silicon menu bar app' \
		'make desktop-test Build and exercise the app without a session' \
		'make desktop-dmg  Test and package the local macOS disk image' \
		'make live-test-desktop  Run read-only tests through a running signed-in companion' \
		'make build        Build the host server, viewers and authentication helper' \
		'make helper       Build $(AUTH_HELPER) for the current host' \
		'make check        Run lint and type checks' \
		'make test         Run offline host and browser tests' \
		'make test-core    Alias for make test' \
		'make test-browser Run only the synthetic browser UI tests' \
		'make test-release Run offline tests and the opt-in desktop live suite' \
		'make live-test    Run the opt-in, read-only desktop live suite' \
		'make live-test-host  Run the opt-in host live suite' \
		'make audit        Audit production npm dependencies' \
		'make login        Build local artifacts and start browser login' \
		'make run          Run the host server over stdio' \
		'' \
		'Overrides: BIN_DIR=<directory>'

deps: $(DEPS_STAMP)

$(DEPS_STAMP): package.json package-lock.json
	npm ci

build: build-server helper

build-server: deps
	npm run build

helper: sync-auth-version
	node -e "require('node:fs').mkdirSync(process.argv[1], { recursive: true })" "$(BIN_DIR)"
	go -C cmd/mysterium-auth build -trimpath -ldflags "$(AUTH_LDFLAGS)" -o "$(AUTH_HELPER_ABS)" .

sync-auth-version:
	node scripts/sync-auth-version.mjs

check-auth-version:
	node scripts/sync-auth-version.mjs --check

check: deps
	npm run lint
	npm run typecheck

audit: deps
	npm audit --audit-level=high --omit=dev

test: check test-helper test-offline

test-core: test

test-offline: build-server
	npm run test:offline
	npm run test:browser:only

test-browser: build-server
	npm run test:browser:only

test-helper: check-auth-version
	node -e "require('node:fs').mkdirSync(process.argv[1], { recursive: true })" "$(BIN_DIR)"
	go -C cmd/mysterium-auth build -trimpath -ldflags "$(AUTH_LDFLAGS)" -o "$(AUTH_HELPER_ABS)" .
	go -C cmd/mysterium-auth test ./...
	go -C cmd/mysterium-auth vet ./...

# The live checks use the signed-in candidate without overwriting its bundle.
test-release: test
	$(MAKE) live-test-desktop

live-test-host: build-server
	MYSTERIUM_LIVE_TRANSPORT=host npm run test:live

live-test: live-test-desktop

login: build
	"./$(AUTH_HELPER)" login

run:
	@$(MAKE) build-server >&2
	@node dist/index.js

.PHONY: desktop-icons desktop desktop-test desktop-dmg
desktop-icons:
	mkdir -p bin/artwork
	swift -module-cache-path bin/swift-cache scripts/desktop-icons.swift bin/artwork
	iconutil -c icns bin/artwork/Mysterium.iconset -o bin/artwork/Mysterium.icns
	iconutil -c icns bin/artwork/Mysterium-installer.iconset -o bin/artwork/Mysterium-installer.icns

desktop: build-server desktop-icons
	test "$$(uname -s)-$$(uname -m)" = Darwin-arm64
	mkdir -p bin
	go -C cmd/mysterium-auth build -tags desktop -trimpath -ldflags "-s -w" -o "$(CURDIR)/bin/mysterium" .
	swiftc -parse-as-library -target arm64-apple-macosx15.0 -O -module-cache-path "$(CURDIR)/bin/swift-cache" companion/macos/*.swift -o bin/MysteriumMenu
	node scripts/package-desktop.mjs

bin/menu-check: $(filter-out companion/macos/Keychain.swift,$(wildcard companion/macos/*.swift)) test/desktop/MenuCheck.swift
	mkdir -p bin
	swiftc -parse-as-library -D MENU_CHECK -module-cache-path "$(CURDIR)/bin/swift-cache" $^ -o $@

desktop-test: desktop bin/menu-check
	bin/menu-check "$(CURDIR)/bin/desktop/Mysterium.app/Contents"
	node --test test/desktop/package.mjs

desktop-dmg: desktop bin/menu-check
	sh scripts/desktop-dmg.sh

.PHONY: live-test-desktop
live-test-desktop: deps
	test -x bin/desktop/Mysterium.app/Contents/MacOS/mysterium
	MYSTERIUM_LIVE_TRANSPORT=desktop npm run test:live
