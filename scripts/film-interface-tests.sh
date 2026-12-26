#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="${BUILD_DIR:-$PWD/.build}/FilmTest"
dest="${1:-$build/Views}"
mkdir -p "$build" "$dest"
cp Resources/Russian.json "$build/"
files=(Language Filling SliderSteps StudioModel FilmModel FilmTimeline StudioRaster StudioDrawing FilmRenderer FilmSource FilmSound FilmExportEngine FilmLiveWriter FilmProject KeyCombo StudioOptions FilmSession StudioGesture StudioViewport StudioDocument StudioBoard StudioPointing StudioInput StudioEditor StudioPanels StudioProperties StudioCommit StudioFiles StudioVault StudioRecognition VisionReply StudioTranslate StudioReadingPanel StudioCenter StudioWindows StudioDelivery StudioReader StudioLibrary StudioLibraryActions FilmControls FilmDelivery FilmCamera FilmTransport FilmDocument FilmActions FilmStage FilmTracks FilmWindows FilmEditor FilmInspector FilmStyles FilmSubtitles FilmSpeech CloudModel CloudHTTP CloudS3 CloudDrive CloudTransfer CloudLogin CloudVault CloudDesk CloudCards CloudPreferences)
sources=()
for name in "${files[@]}"; do sources+=("Sources/$name.swift"); done
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -module-cache-path "$build/../Modules" \
  -whole-module-optimization -Onone -module-name FilmInterfaceTests "${sources[@]}" \
  Tests/FilmFixture.swift Tests/FilmInterfaceTests.swift -o "$build/FilmInterfaceTests"
"$build/FilmInterfaceTests" "$dest" "${2:-ru}"
