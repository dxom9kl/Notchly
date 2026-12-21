#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
BUILD="${BUILD_DIR:-$PWD/.build}"
mkdir -p "$BUILD"
APP="${1:-$BUILD/Notchly.app}"
DEST="$APP/Contents"
mkdir -p "$DEST/MacOS" "$DEST/Resources"
if [[ "${REGENERATE_ICON:-0}" == 1 ]]; then
    mkdir -p "$BUILD/Notchly.iconset"
    swiftc -swift-version 5 -module-cache-path "$BUILD/Modules" Icon.swift -o "$BUILD/icon"
    "$BUILD/icon" "$BUILD/Notchly.iconset"
    iconutil -c icns "$BUILD/Notchly.iconset" -o Resources/Notchly.icns
fi
cp Resources/{Dusk.jpg,Notchly.icns} "$DEST/Resources/"
for locale in uk en; do
    mkdir -p "$DEST/Resources/$locale.lproj"
    cp "Resources/$locale.lproj/InfoPlist.strings" "$DEST/Resources/$locale.lproj/"
done
cp Info.plist "$DEST/"
ARCHS="${ARCHS:-$(uname -m)}"
parts=()
for arch in $ARCHS; do
    case "$arch" in arm64|x86_64) ;; *) echo "Unsupported CPU: $arch" >&2; exit 1 ;; esac
    part="$BUILD/Notchly-$arch"
    swiftc -swift-version 5 -target "$arch-apple-macos14.0" -module-cache-path "$BUILD/Modules" \
        -O -whole-module-optimization -module-name Notchly Sources/*.swift -o "$part"
    parts+=("$part")
done
lipo -create "${parts[@]}" -output "$DEST/MacOS/Notchly"
chmod +x "$DEST/MacOS/Notchly"
# Cloud folders sometimes attach Finder metadata to the new bundle.
xattr -d com.apple.FinderInfo "$APP" 2>/dev/null || true
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "$APP"
