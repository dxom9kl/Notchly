#!/bin/bash
# Run after a universal build. This signs local artifacts only.
set -euo pipefail
cd "$(dirname "$0")"
BUILD="${BUILD_DIR:-$PWD/.build}"
app="$BUILD/Notchly.app"
tools="$BUILD/Sparkle-2.11.0/bin"
info="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$info")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
test "$(plutil -extract CFBundleIdentifier raw "$info")" = ua.obriy.notch
codesign --verify --deep --strict --all-architectures "$app"
# Every release needs this certificate. With another one people would have to give Notchly their permissions again.
certificate=f2de7c33abd1cceb2ef9c96abd69d7ccd6863ace
codesign --verify -R="identifier \"ua.obriy.notch\" and certificate leaf = H\"$certificate\"" "$app"
# Some Command Line Tools versions parse the second architecture as another file.
for arch in arm64 x86_64; do
    lipo "$app/Contents/MacOS/Notchly" -verify_arch "$arch"
    lipo "$app/Contents/Helpers/NotchlyDockTile" -verify_arch "$arch"
done
out="$BUILD/release-$version"
mkdir "$out"
name="Notchly-$version-macOS-universal"
ditto -c -k --norsrc --noextattr --keepParent "$app" "$out/$name.zip"
if [[ -n "${1:-}" ]]; then cp "$1" "$out/$name.html"; fi
"$tools/generate_appcast" --account dxom9kl.Notchly --maximum-deltas 0 --embed-release-notes \
    --download-url-prefix "https://github.com/dxom9kl/Notchly/releases/download/v$version/" \
    --link "https://github.com/dxom9kl/Notchly/releases/tag/v$version" "$out"
# People download the disk image, Sparkle the ZIP. The image comes after the feed, which may see only one archive of a version.
./installer.sh "$app" "$out/Notchly.dmg" > /dev/null
(cd "$out" && shasum -a 256 Notchly.dmg "$name.zip" > SHA256SUMS.txt)
echo "$out"
