#!/bin/sh
# The mounted volume needs its own custom icon flag. A Finder file icon alone
# can disappear when the disk image is copied or downloaded.
set -eu
stage=$(mktemp -d "$PWD/bin/dmg-XXXXXXXX")
volume="$stage/volume"
mounted=false
cleanup() {
    if [ "$mounted" = true ]; then
        hdiutil detach "$volume" || return 1
    fi
    rm -rf "$stage"
}
trap cleanup EXIT
layout() {
    uv run --cache-dir bin/uv-cache --locked --script scripts/installer-layout.py "$1" "$volume"
}
icon="$PWD/bin/artwork/Mysterium-installer.icns"
tiffutil -cathidpicheck bin/artwork/installer.png bin/artwork/installer@2x.png -out "$stage/installer.tiff"
hdiutil create -fs HFS+ -format UDRW -volname Mysterium -srcfolder bin/desktop "$stage/editable.dmg"
hdiutil attach -nobrowse -mountpoint "$volume" "$stage/editable.dmg"
mounted=true
cp "$icon" "$volume/.VolumeIcon.icns"
SetFile -a C "$volume"
ln -s /Applications "$volume/Applications"
mkdir "$volume/.background"
cp "$stage/installer.tiff" "$volume/.background/installer.tiff"
layout write
hdiutil detach "$volume"
mounted=false

image="$stage/Mysterium.dmg"
hdiutil convert "$stage/editable.dmg" -format UDZO -o "$image"
hdiutil verify "$image"
hdiutil attach -readonly -nobrowse -mountpoint "$volume" "$image"
mounted=true
cmp "$icon" "$volume/.VolumeIcon.icns"
test "$(GetFileInfo -aC "$volume")" = 1
cmp "$stage/installer.tiff" "$volume/.background/installer.tiff"
layout check
codesign --verify --strict "$volume/Mysterium.app"
test "$(readlink "$volume/Applications")" = /Applications

# Exercise a clean copy and whole-bundle replacement in a disposable folder.
# Never write through the mounted Applications symlink.
mkdir "$stage/Applications"
installed="$stage/Applications/Mysterium.app"
ditto "$volume/Mysterium.app" "$installed"
codesign --verify --strict "$installed"
# A whole-bundle upgrade must not retain files from an older version.
touch "$installed/Contents/Resources/old-version-marker"
mv "$installed" "$stage/previous.app"
ditto "$volume/Mysterium.app" "$installed"
hdiutil detach "$volume"
mounted=false

# Check the installed bundle only after the source volume has gone away.
test ! -e "$installed/Contents/Resources/old-version-marker"
codesign --verify --strict "$installed"
bin/menu-check "$installed/Contents"
MYSTERIUM_TEST_APP="$installed" node --test test/desktop/package.mjs

swift -module-cache-path bin/swift-cache scripts/desktop-icons.swift --set-icon "$icon" "$image"
test "$(GetFileInfo -aC "$image")" = 1
(cd "$stage" && shasum -a 256 Mysterium.dmg > Mysterium.dmg.sha256)
mv -f "$image" "$stage/Mysterium.dmg.sha256" bin/
