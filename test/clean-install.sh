#!/bin/sh
# A cold install intentionally needs access to the locked public dependencies.
# Keep the normal working tree, dependency cache and generated files untouched.
set -eu
scratch=$(mktemp -d "${TMPDIR:-/tmp}/mysterium-install.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
mkdir -p "$scratch/scripts" "$scratch/test/support"
cp Makefile package.json package-lock.json tsconfig*.json "$scratch/"
cp -R src apps "$scratch/"
cp scripts/build-viewers.mjs "$scratch/scripts/"
cp test/transport-browser.test.mjs test/client-setup-browser.test.mjs "$scratch/test/"
cp test/support/tool-manifest.mjs "$scratch/test/support/"
(
    cd "$scratch"
    export npm_config_cache="$PWD/cache" npm_config_engine_strict=true
    npm_config_ignore_scripts=true npm_config_audit=false make deps
    make test-compat
)
