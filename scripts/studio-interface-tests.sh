#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="${BUILD_DIR:-$PWD/.build}/PhotoTest"
dest="${1:-$build/Views}"
mkdir -p "$build" "$dest"
cp Resources/Russian.json "$build/"
files=(Language Filling StudioModel StudioRaster StudioDrawing StudioGesture StudioDocument StudioViewport StudioBoard StudioPointing StudioInput StudioEditor StudioPanels StudioProperties StudioCommit StudioFiles StudioVault StudioRecognition VisionReply StudioTranslate StudioReadingPanel KeyCombo StudioOptions StudioCenter StudioWindows StudioDelivery StudioReader StudioLibrary StudioLibraryActions CloudModel CloudHTTP CloudS3 CloudDrive CloudTransfer CloudLogin CloudVault CloudDesk CloudCards)
sources=()
for name in "${files[@]}"; do sources+=("Sources/$name.swift"); done
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-cache-path "$build/../Modules" \
  -whole-module-optimization -Onone -module-name StudioInterfaceTests "${sources[@]}" \
  Tests/StudioInterfaceTests.swift -o "$build/StudioInterfaceTests"
"$build/StudioInterfaceTests" "$dest" "${2:-ru}"
