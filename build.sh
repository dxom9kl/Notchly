#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
BUILD="${BUILD_DIR:-$PWD/.build}"
mkdir -p "$BUILD"
APP="${1:-$BUILD/Notchly.app}"
DEST="$APP/Contents"
mkdir -p "$DEST/MacOS" "$DEST/Resources" "$DEST/Frameworks" "$DEST/Helpers"
# Verify the pinned distribution before extracting the framework and release tools.
archive="$BUILD/Sparkle-2.11.0.tar.xz"
if [[ ! -f "$archive" ]]; then
    curl --fail --location --silent --show-error --retry 3 --proto '=https' \
        https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-2.11.0.tar.xz -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e  $archive" | shasum -a 256 -c -
sparkle="$BUILD/Sparkle-2.11.0"
mkdir -p "$sparkle"
tar -xf "$archive" -C "$sparkle" Sparkle.framework LICENSE bin
ditto --noextattr --norsrc "$sparkle/Sparkle.framework" "$DEST/Frameworks/Sparkle.framework"
cp "$sparkle/LICENSE" "$DEST/Resources/Sparkle-LICENSE.txt"
cp Resources/Glasswork-LICENSE.txt "$DEST/Resources/"
# Synced build directories can retain Finder metadata on nested XPC bundles between builds.
xattr -rd com.apple.FinderInfo "$DEST/Frameworks/Sparkle.framework" 2>/dev/null || true
codesign --verify --strict --deep "$DEST/Frameworks/Sparkle.framework"
if [[ "${REGENERATE_ICON:-0}" == 1 ]]; then
    rm -rf "$BUILD/Notchly.iconset"
    mkdir -p "$BUILD/Notchly.iconset"
    swiftc -swift-version 5 -module-cache-path "$BUILD/Modules" Icon.swift -o "$BUILD/icon"
    "$BUILD/icon" Resources/NotchlyMark.png "$BUILD/Notchly.iconset"
    iconutil -c icns "$BUILD/Notchly.iconset" -o Resources/Notchly.icns
fi
cp Resources/{Notchly.icns,NotchlyMark.png,NotchlyMusic.png,NotchlyFiles.png,ZXC.png,ZXCIcons.png} "$DEST/Resources/"
# The plugin that passes the limits of Claude on.
ditto --noextattr --norsrc Resources/claude-plugin "$DEST/Resources/claude-plugin"
ditto --noextattr --norsrc Resources/Phosphor "$DEST/Resources/Phosphor"
ditto --noextattr --norsrc Resources/Widgets "$DEST/Resources/Widgets"
cp Resources/Russian.json "$DEST/Resources/"
for locale in uk en ru; do
    mkdir -p "$DEST/Resources/$locale.lproj"
    cp "Resources/$locale.lproj/InfoPlist.strings" "$DEST/Resources/$locale.lproj/"
done
cp Info.plist "$DEST/"
channel=NOTCHLY_RELEASE
# Preview builds use their own defaults and never contact the public update feed.
if [[ "${NOTCHLY_PREVIEW:-0}" == 1 ]]; then
    channel=NOTCHLY_PREVIEW
    plutil -replace CFBundleDisplayName -string "Notchly Preview" "$DEST/Info.plist"
    plutil -replace CFBundleName -string "Notchly Preview" "$DEST/Info.plist"
    plutil -replace CFBundleIdentifier -string "ua.obriy.notch.preview2" "$DEST/Info.plist"
    plutil -replace SUEnableAutomaticChecks -bool NO "$DEST/Info.plist"
    plutil -insert NotchlyPreview -bool YES "$DEST/Info.plist"
    plutil -replace CFBundleURLTypes.0.CFBundleURLSchemes.0 -string notchly-studio-preview "$DEST/Info.plist"
    plutil -replace CFBundleDocumentTypes.2.LSHandlerRank -string Alternate "$DEST/Info.plist"
fi
ARCHS="${ARCHS:-$(uname -m)}"
parts=()
helpers=()
for arch in $ARCHS; do
    case "$arch" in arm64|x86_64) ;; *) echo "Unsupported CPU: $arch" >&2; exit 1 ;; esac
    bash scripts/terminal.sh "$BUILD" "$arch"
    bash scripts/webp.sh "$BUILD" "$arch"
    webp="$BUILD/libwebp-1.6.0"
    cat "$webp/COPYING" "$webp/PATENTS" > "$DEST/Resources/WebP-LICENSE.txt"
    term="$BUILD/SwiftTerm-1.21.0"
    cp "$term/LICENSE" "$DEST/Resources/SwiftTerm-LICENSE.txt"
    part="$BUILD/Notchly-$arch"
    optimization=(-whole-module-optimization)
    if [[ "${GITHUB_ACTIONS:-}" == true && "$arch" == x86_64 ]]; then
        # The hosted Intel Mac has four cores and a 35 minute job budget.
        # Split the frontend work across them and keep -O for every source.
        # Use the same explicit object paths for the compiler batches and linker.
        # Some Swift drivers otherwise produce -2.o files but try to link -1.o.
        objects=$(mktemp -d "$BUILD/Notchly-objects.XXXXXXXX")
        trap 'rm -rf "$objects"' EXIT
        python3 - "$objects" Sources/*.swift <<'PY'
import json, pathlib, sys
folder = pathlib.Path(sys.argv[1])
outputs = {source: {"object": str(folder / (pathlib.Path(source).stem + ".o"))} for source in sys.argv[2:]}
(folder / "outputs.json").write_text(json.dumps(outputs))
PY
        optimization=(-enable-batch-mode -driver-batch-count 4 -j 4 -output-file-map "$objects/outputs.json")
    fi
    swiftc -D "$channel" -swift-version 5 -target "$arch-apple-macos14.0" -module-cache-path "$BUILD/Modules" \
        -I Sources/Realtime -I "$term/$arch" -L "$term/$arch" -lSwiftTerm \
        -I "$webp/$arch" -L "$webp/$arch" -lwebp \
        -F "$DEST/Frameworks" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
        -O "${optimization[@]}" -module-name Notchly Sources/*.swift -o "$part"
    parts+=("$part")
    swiftc -swift-version 5 -target "$arch-apple-macos14.0" -module-cache-path "$BUILD/Modules" -O Helpers/DockTile.swift -o "$BUILD/DockTile-$arch"
    helpers+=("$BUILD/DockTile-$arch")
done
lipo -create "${parts[@]}" -output "$DEST/MacOS/Notchly"
lipo -create "${helpers[@]}" -output "$DEST/Helpers/NotchlyDockTile"
chmod +x "$DEST/MacOS/Notchly" "$DEST/Helpers/NotchlyDockTile"
# Builds with the same certificate are one app to macOS, so an update keeps the permissions that people gave.
# Only the maintainer has the certificate. Every other build is signed ad hoc.
identity=""
if [[ "${NOTCHLY_PREVIEW:-0}" != 1 ]]; then
    identity=$(security find-identity -p codesigning 2>/dev/null | awk '/"Notchly Signing"/ { hash = $2 } END { print hash }')
fi
# Clear metadata last. File Provider can tag nested Sparkle apps and XPC services too.
chflags -R nohidden "$APP"
xattr -rd com.apple.FinderInfo "$APP" 2>/dev/null || true
# Plug-ins of other apps run in the helper. With a name of its own it has none of the permissions that people gave Notchly.
codesign --force --sign "${identity:--}" --identifier ua.obriy.notch.docktile "$DEST/Helpers/NotchlyDockTile"
codesign --force --sign "${identity:--}" "$APP"
codesign --verify --all-architectures --deep --strict "$APP"
echo "$APP"
