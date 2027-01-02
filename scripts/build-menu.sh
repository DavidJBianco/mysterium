#!/bin/sh
set -eu
export ARTIFICIUM_SOURCE="$PWD/node_modules/artificium-desktop"
case "$1" in
    MysteriumMenu) output=bin/MysteriumMenu ;;
    MenuCheck) output=bin/menu-check ;;
    *) exit 1 ;;
esac
# Separate targets ensure the test executable cannot link the real Keychain adapter.
mkdir -p bin
project=$(mktemp -d "$PWD/bin/menu-package.XXXXXXXX")
isolation="$project/swiftpm"
trap 'rm -rf "$project"' EXIT
mkdir -p "$project/Sources/MysteriumMenu" "$project/Sources/MenuCheck"
cp companion/Package.swift "$project/"
for file in companion/macos/*.swift; do
    cp "$file" "$project/Sources/MysteriumMenu/"
    if [ "$file" != companion/macos/Keychain.swift ]; then cp "$file" "$project/Sources/MenuCheck/"; fi
done
cp test/desktop/MenuCheck.swift "$project/Sources/MenuCheck/"
build() {
    swift build --package-path "$project" --cache-path "$isolation/cache" \
        --security-path "$isolation/security" --config-path "$isolation/config" \
        --disable-automatic-resolution -c release --product "$product" "$@"
}
product="$1"
build
mv -f "$(build --show-bin-path)/$product" "$output"
