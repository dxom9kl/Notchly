#!/bin/bash
# ImageIO only decodes WebP on some systems. Build the Google encoder for both
# supported CPUs with the Apple SDK. No installer or system library is needed.
set -euo pipefail
build="$1"
arch="$2"
case "$arch" in arm64|x86_64) ;; *) exit 1 ;; esac
version=1.6.0
base="libwebp-$version"
mkdir -p "$build"
cd "$build"
archive="$base.tar.gz"
if [[ ! -e "$archive" ]]; then
    curl --proto '=https' --retry 3 --fail --location --silent --show-error \
        "https://storage.googleapis.com/downloads.webmproject.org/releases/webp/$archive" -o "$archive.part"
    mv "$archive.part" "$archive"
fi
echo "e4ab7009bf0629fd11982d4c2aa83964cf244cffba7347ecd39019a9e38c4564  $archive" | shasum -a 256 -c -
if [[ -e "$base/$arch/libwebp.a" && -e "$base/$arch/module.modulemap" ]]; then exit 0; fi
tar -xzf "$archive" "$base/src" "$base/sharpyuv" "$base/COPYING" "$base/PATENTS"
mkdir -p "$base/$arch"
cd "$base/$arch"
printf '%s\0' ../src/{dec,dsp,enc,utils}/*.c ../sharpyuv/*.c |
    xargs -0 -P 4 -n 4 clang -O2 -DNDEBUG -fvisibility=hidden -target "$arch-apple-macos14.0" -I.. -c
ar -rcs libwebp.a ./*.o
echo 'module CWebP { header "../src/webp/encode.h" export * }' >module.modulemap
