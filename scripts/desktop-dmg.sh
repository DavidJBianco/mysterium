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
icon="$PWD/bin/artwork/Mysterium-installer.icns"
hdiutil create -fs HFS+ -format UDRW -volname Mysterium -srcfolder bin/desktop "$stage/editable.dmg"
hdiutil attach -nobrowse -mountpoint "$volume" "$stage/editable.dmg"
mounted=true
cp "$icon" "$volume/.VolumeIcon.icns"
SetFile -a C "$volume"
hdiutil detach "$volume"
mounted=false

image="$stage/Mysterium.dmg"
hdiutil convert "$stage/editable.dmg" -format UDZO -o "$image"
hdiutil verify "$image"
hdiutil attach -readonly -nobrowse -mountpoint "$volume" "$image"
mounted=true
cmp "$icon" "$volume/.VolumeIcon.icns"
test "$(GetFileInfo -aC "$volume")" = 1
codesign --verify --strict "$volume/Mysterium.app"
hdiutil detach "$volume"
mounted=false

swift -module-cache-path bin/swift-cache scripts/desktop-icons.swift --set-icon "$icon" "$image"
test "$(GetFileInfo -aC "$image")" = 1
mv -f "$image" bin/Mysterium.dmg
