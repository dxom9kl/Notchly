#!/bin/bash
# Makes the installer: a disk image whose window shows where to drag the hamster.
# Usage: ./installer.sh [Notchly.app] [Notchly.dmg]
set -euo pipefail
cd "$(dirname "$0")"
BUILD="${BUILD_DIR:-$PWD/.build}"
app="${1:-$BUILD/Notchly.app}"
image="${2:-$BUILD/Notchly.dmg}"
codesign --verify --all-architectures --deep --strict "$app"
swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos14.0" -module-cache-path "$BUILD/Modules" \
    DiskImage.swift Sources/Night.swift -o "$BUILD/diskimage"

work=$(mktemp -d "$BUILD/installer.XXXXXX")
eject() { hdiutil detach -quiet "$work/volume" 2>/dev/null; }
trap 'eject || true; rm -rf "$work"' EXIT
mkdir -m 755 "$work/content"
ditto --norsrc --noextattr "$app" "$work/content/Notchly.app"
ln -s /Applications "$work/content/Applications"
cp Resources/Notchly.icns "$work/content/.VolumeIcon.icns"
"$BUILD/diskimage" "$work/content"

hdiutil create -quiet -volname Notchly -srcfolder "$work/content" -fs HFS+ -format UDRW "$work/draft.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$work/volume" "$work/draft.dmg"
# With this mark the volume shows the hamster instead of a white disk.
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$work/volume"
# HFS+ keeps the mark of hidden files where a signature may have nothing, and macOS would call a downloaded app damaged.
codesign --verify --all-architectures --deep --strict "$work/volume/Notchly.app"
# Spotlight or a virus scanner can still be looking at the volume.
for _ in 1 2 3 4 5; do eject && break; sleep 1; done
rm -f "$image"
hdiutil convert -quiet "$work/draft.dmg" -format ULMO -o "$image"
hdiutil verify -quiet "$image"
echo "$image"
