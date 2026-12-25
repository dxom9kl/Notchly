#!/bin/bash
# Verify and archive the local universal Preview. Never launch the app, touch
# the release feed, look up a signing identity, or write to /Applications.
set -euo pipefail

if [[ $# != 2 || "$1" != */"Notchly Preview.app" || ! -d "$1" ]]; then
    echo 'usage: bash scripts/preview-package.sh "<path>/Notchly Preview.app" <new-directory>' >&2
    exit 2
fi
# Only package the build described by this checkout. An earlier Preview
# can have the same marketing version but different input behavior.
manifest="$(cd "$(dirname "$0")/.." && pwd -P)/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw -o - "$manifest")
build=$(plutil -extract CFBundleVersion raw -o - "$manifest")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
app="$(cd "$1" && pwd -P)"
parent="$(cd "$(dirname "$2")" && pwd -P)"
out="$parent/$(basename "$2")"
case "$out/" in
    "$app/"*|/Applications/*) echo "Choose a separate output directory" >&2; exit 2 ;;
esac
[[ ! -e "$out" && ! -L "$out" ]] || { echo "Output already exists" >&2; exit 2; }

field() { plutil -extract "$2" raw -o - "$1/Contents/Info.plist"; }
require_field() {
    [[ "$(field "$1" "$2")" == "$3" ]] || { echo "Unexpected $2" >&2; exit 1; }
}
verify_preview() {
    local bundle="$1" binary="$1/Contents/MacOS/Notchly" arch
    require_field "$bundle" CFBundleIdentifier ua.obriy.notch.preview2
    require_field "$bundle" CFBundleDisplayName "Notchly Preview"
    require_field "$bundle" CFBundleExecutable Notchly
    require_field "$bundle" CFBundleShortVersionString "$version"
    require_field "$bundle" CFBundleVersion "$build"
    require_field "$bundle" NotchlyPreview true
    require_field "$bundle" SUEnableAutomaticChecks false
    require_field "$bundle" CFBundleURLTypes.0.CFBundleURLSchemes.0 notchly-studio-preview
    require_field "$bundle" CFBundleDocumentTypes.2.LSHandlerRank Alternate
    for arch in arm64 x86_64; do
        lipo "$binary" -verify_arch "$arch"
        codesign -d --arch "$arch" -vv "$bundle" 2>&1 | grep -Fx 'Signature=adhoc' >/dev/null
    done
    codesign --verify --deep --strict --all-architectures "$bundle"
    local r="$bundle/Contents/Resources"
    for item in Notchly.icns NotchlyFiles.png NotchlyMark.png NotchlyMusic.png ZXC.png ZXCIcons.png Russian.json \
                Phosphor/License.txt Glasswork-LICENSE.txt Sparkle-LICENSE.txt SwiftTerm-LICENSE.txt WebP-LICENSE.txt \
                ru.lproj/InfoPlist.strings en.lproj/InfoPlist.strings uk.lproj/InfoPlist.strings; do
        [[ -s "$r/$item" ]] || { echo "Missing resource: $item" >&2; exit 1; }
    done
}
verify_preview "$app"
name="Notchly-Preview-$version-$build-universal.zip"
stage=$(mktemp -d "$parent/.notchly-preview.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/files" "$stage/check"
ditto -c -k --norsrc --noextattr --keepParent "$app" "$stage/files/$name"
ditto -x -k --norsrc --noextattr "$stage/files/$name" "$stage/check"
copy="$stage/check/Notchly Preview.app"
verify_preview "$copy"
cmp "$app/Contents/MacOS/Notchly" "$copy/Contents/MacOS/Notchly"
(
    cd "$stage/files"
    shasum -a 256 "$name" > SHA256SUMS
    shasum -a 256 -c SHA256SUMS
)
mkdir "$out"
mv "$stage/files/$name" "$stage/files/SHA256SUMS" "$out/"
echo "$out/$name"
