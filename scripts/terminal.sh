#!/bin/bash
# Build SwiftTerm as a static library with the same compiler and target as
# Notchly. Only the library sources are compiled, never package plug-ins or CLIs.
set -euo pipefail
BUILD="$1"
arch="$2"
case "$arch" in arm64|x86_64) ;; *) exit 1 ;; esac
version=1.21.0
dist="$BUILD/SwiftTerm-$version"
archive="$dist.tar.gz"
mkdir -p "$BUILD"
if [[ ! -f "$archive" ]]; then
    curl --fail --silent --show-error --location --retry 3 --proto '=https' \
        "https://codeload.github.com/migueldeicaza/SwiftTerm/tar.gz/refs/tags/v$version" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "c419a6dec7f5ad24510c647ae8386a49a2c5a4f8cb17005a240b4d46217f8028  $archive" | shasum -a 256 -c -
out="$dist/$arch"
# swiftmodule files also depend on the SDK, even if the Swift compiler is unchanged.
compiler_stamp() {
    swiftc -version 2>/dev/null
    printf '%s\n' "${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
}
if [[ -e "$out/libSwiftTerm.a" && -e "$out/SwiftTerm.swiftmodule" && -f "$out/toolchain" ]] &&
        compiler_stamp | cmp -s - "$out/toolchain"; then
    exit 0
fi
tar -xzf "$archive" -C "$BUILD" "SwiftTerm-$version/Sources/SwiftTerm" "SwiftTerm-$version/LICENSE"
mkdir -p "$out"
# Equivalent release metadata for the library's version response.
echo "enum SwiftTermBuildInfo { static let branch: String? = nil, tag = \"v$version\", version = \"$version\" }" > "$out/BuildInfo.swift"
files=()
while IFS= read -r -d '' source; do files+=("$source"); done < <(find "$dist/Sources/SwiftTerm" -type f -name '*.swift' -print0)
swiftc -parse-as-library -swift-version 5 -target "$arch-apple-macos14.0" -module-cache-path "$BUILD/Modules" \
    -O -whole-module-optimization -module-name SwiftTerm -emit-module -emit-module-path "$out/SwiftTerm.swiftmodule" \
    -emit-library -static "$out/BuildInfo.swift" "${files[@]}" -o "$out/libSwiftTerm.a"
compiler_stamp > "$out/toolchain"
