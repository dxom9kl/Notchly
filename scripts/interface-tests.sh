#!/bin/bash
# Builds a UI test executable against the same static and dynamic libraries
# as the app. Run ./build.sh once so the dependencies are present.
set -euo pipefail
cd "$(dirname "$0")/.."
BUILD="${BUILD_DIR:-$PWD/.build}"
arch="$(uname -m)"
term="$BUILD/SwiftTerm-1.21.0/$arch"
sparkle="$BUILD/Sparkle-2.11.0"
webp="$BUILD/libwebp-1.6.0/$arch"
dest="$BUILD/UI-Test"
out="${1:-$dest/Views}"
mkdir -p "$dest" "$out"
if [[ ! -e "$term/libSwiftTerm.a" || ! -e "$sparkle/Sparkle.framework" ]]; then
    echo "First build the app for $arch to prepare SwiftTerm and Sparkle." >&2
    exit 1
fi
sources=()
for source in Sources/*.swift; do
    [[ "$source" == Sources/App.swift ]] || sources+=("$source")
done
cp Resources/{NotchlyMark,NotchlyMusic,NotchlyFiles,ZXC,ZXCIcons}.png Resources/Russian.json "$dest/"
ditto --noextattr --norsrc Resources/Phosphor "$dest/Phosphor"
ditto --noextattr --norsrc Resources/Widgets "$dest/Widgets"
swiftc -D NOTCHLY_TEST_FIXTURES -swift-version 5 -target "$arch-apple-macos14.0" -module-cache-path "$BUILD/Modules" \
    -I Sources/Realtime -I "$term" -L "$term" -lSwiftTerm -I "$webp" -L "$webp" -lwebp -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker "$sparkle" \
    -whole-module-optimization -Onone -module-name DockInterfaceTests "${sources[@]}" \
    Tests/DockInterfaceTests.swift -o "$dest/DockInterfaceTests"
"$dest/DockInterfaceTests" "$out"
