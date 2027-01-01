#!/bin/bash
# Runs all tests, or only the named ones: ./test.sh PowerTests ClockTests
set -euo pipefail
cd "$(dirname "$0")"
BUILD="${BUILD_DIR:-$PWD/.build}"
mkdir -p "$BUILD"
only=" $* "

# Overlap compilation only. Test programs still execute in declaration
# order so fixtures, defaults and pasteboards remain isolated.
arch="$(uname -m)"
parallel=1
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    parallel=3
elif [[ "$(sysctl -n hw.memsize 2>/dev/null || echo 0)" -ge 17179869184 ]]; then
    parallel=2
fi
case "${NOTCHLY_TEST_JOBS:-}" in 1|2|3) parallel="$NOTCHLY_TEST_JOBS" ;; esac
first=0
next=0
trap 'wait || true' EXIT

# The full Intel CI job builds the app immediately after the tests. Prepare
# its terminal library on the fourth core while the test programs compile.
terminal_pid=""
if [[ "${GITHUB_ACTIONS:-}" == true && "$#" == 0 && "${arch}" == x86_64 ]]; then
    bash scripts/terminal.sh "$BUILD" x86_64 &
    terminal_pid=$!
fi

finish_test() {
    local name="${names[$first]}"
    wait "${compilers[$first]}"
    first=$((first+1))
    if [[ "$name" == LanguageTests ]]; then
        # Bundle.main resolves the catalog beside the standalone test tool.
        cp Resources/Russian.json "$BUILD/Russian.json"
    fi
    echo "Run $name"
    "$BUILD/$name"
}

run() {
    local name="$1"
    shift
    [[ "$only" == "  " || "$only" == *" $name "* ]] || return 0
    swiftc -whole-module-optimization -Onone -swift-version 5 -module-cache-path "$BUILD/Modules" -target "${arch}-apple-macos14.0" \
        "$@" "Tests/$name.swift" -o "$BUILD/$name" &
    compilers[$next]=$!
    names[$next]="$name"
    next=$((next+1))
    if (( next - first >= parallel )); then finish_test; fi
}

run MediaTests Sources/OutputDevices.swift Sources/YouTube.swift Sources/MediaOptions.swift
run VideoViewerTests Sources/Language.swift Sources/VideoFiles.swift Sources/VideoViewer.swift
run WaveTests Sources/Language.swift Sources/MediaOptions.swift Sources/SoundWave.swift
run LanguageTests Sources/Language.swift Sources/SectionID.swift
run OptionsTests Sources/Language.swift Sources/SectionID.swift Sources/PanelOptions.swift Sources/MediaOptions.swift Sources/KeyCombo.swift Sources/Marks.swift
run ClockTests Sources/ClockPhoto.swift
run DockTileTests Sources/DockTile.swift Sources/SpareIcon.swift
run DockTests Sources/Language.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/DockGeometry.swift
run NativeDockTests Sources/Language.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/DockGeometry.swift Sources/NativeDockLayout.swift Sources/WindowModel.swift Sources/DockLease.swift
run DockCarryTests Sources/Language.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/DockGeometry.swift Sources/DockCarry.swift
run AirPodsTests Sources/OutputDevices.swift Sources/AirPods.swift
run MonitorTests Sources/SystemMonitor.swift
run SmartShelfTests Sources/SmartShelf.swift
run ShelfActionsTests Sources/ShelfActions.swift Sources/StudioCommit.swift
run BubbleWorkspaceTests Sources/BubbleWorkspace.swift Sources/TransferCopies.swift Sources/StudioCommit.swift Sources/ShelfActions.swift
run TransferCopiesTests Sources/TransferCopies.swift Sources/StudioCommit.swift
run TransferImagesTests Sources/StudioCommit.swift Sources/TransferImages.swift
run BubbleRoutesTests Sources/BubbleRoutes.swift
run PowerTests Sources/Power.swift
run DownloadsTests Sources/Downloads.swift
run NotchHoverTests Sources/NotchHover.swift
run ClipboardTests Sources/Clipboard.swift
run AppsTests Sources/AppCatalog.swift
run MenuBarTests Sources/MenuBarPlaces.swift Sources/SystemIcon.swift Sources/AppCatalog.swift Sources/MenuVisibility.swift Sources/MenuStatusOwners.swift Sources/MenuMicrophone.swift Sources/Language.swift
run AgentsTests Sources/AgentUsage.swift Sources/AgentFileIndex.swift Sources/AgentSources.swift
run AgentActivityTests Sources/AgentUsage.swift Sources/AgentQuestion.swift Sources/AgentActivity.swift Sources/AgentFileIndex.swift Sources/AgentOrigin.swift Sources/AgentActivityMonitor.swift
run AgentQuestionTests Sources/AgentUsage.swift Sources/AgentQuestion.swift Sources/AgentActivity.swift Sources/AgentFileIndex.swift Sources/AgentOrigin.swift Sources/AgentActivityMonitor.swift
run LiveHamsterTests Sources/AgentUsage.swift Sources/AgentQuestion.swift Sources/AgentActivity.swift Sources/LiveHamster.swift Sources/AgentPixels.swift
run BubbleTests Sources/Language.swift Sources/SectionID.swift Sources/PanelOptions.swift Sources/MediaOptions.swift Sources/KeyCombo.swift Sources/Marks.swift Sources/Shake.swift
run InstallationTests Sources/Installation.swift
run AccessibilityTests Sources/AccessibilityApp.swift
run LyricsTests Sources/Lyrics.swift
run VolumeTests Sources/InputSafety.swift Sources/Volume.swift Sources/Brightness.swift
run ShotsTests Sources/Language.swift Sources/SectionID.swift Sources/PanelOptions.swift Sources/MediaOptions.swift Sources/KeyCombo.swift Sources/Marks.swift Sources/ScreenShooter.swift Sources/Shots.swift Sources/VisionReply.swift
run KeysTests Sources/Keys.swift
run OutputsTests Sources/InputSafety.swift Sources/Volume.swift Sources/Brightness.swift Sources/SoundOutputs.swift Sources/OutputDevices.swift Sources/MenuDevices.swift Sources/AirPods.swift Sources/Power.swift
run SwipeTests Sources/Swipe.swift
run WindowTests Sources/Language.swift Sources/WindowModel.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/WindowFlightPlan.swift
run WidgetTimeTests Sources/Language.swift Sources/WidgetTime.swift
run PublicDataTests Sources/WidgetPublicData.swift
run AgentTotalsTests Sources/AgentFileIndex.swift Sources/AgentTotals.swift
if [[ "$only" == "  " || "$only" == *" StudioTests "* ]]; then
    bash scripts/webp.sh "$BUILD" "${arch}"
    webp="$BUILD/libwebp-1.6.0/${arch}"
fi
run StudioTests -I "${webp:-.}" -L "${webp:-.}" -lwebp Sources/Language.swift Sources/StudioModel.swift Sources/StudioRaster.swift Sources/StudioDrawing.swift
run OpticsTests Sources/Language.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/DockOptics.swift
run RiseTests Sources/DockRise.swift
run CareTests Sources/Language.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/DockCare.swift Sources/FriendPath.swift
run DockLeaseTests Sources/DockLease.swift
run ClearanceTests Sources/Language.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/WindowClearance.swift
run LocalWidgetTests Sources/LocalWidgetKit.swift Sources/WidgetJob.swift
run LocalWebTests Sources/LocalWidgetKit.swift Sources/LocalWebWidget.swift
run WidgetRuntimeTests Sources/LocalWidgetKit.swift Sources/WidgetJob.swift Sources/LocalWidgets.swift
run StudioGestureTests Sources/Language.swift Sources/StudioModel.swift Sources/StudioGesture.swift
run StudioBoardTests Sources/Language.swift Sources/StudioModel.swift Sources/StudioRaster.swift Sources/StudioDrawing.swift Sources/StudioGesture.swift Sources/StudioDocument.swift Sources/StudioViewport.swift Sources/StudioBoard.swift Sources/StudioPointing.swift Sources/StudioInput.swift
run StudioFilesTests Sources/Language.swift Sources/StudioModel.swift Sources/StudioRaster.swift Sources/StudioDrawing.swift Sources/StudioGesture.swift Sources/StudioViewport.swift Sources/StudioDocument.swift Sources/StudioCommit.swift Sources/StudioFiles.swift Sources/StudioVault.swift
run StudioVisionTests Sources/Language.swift Sources/StudioModel.swift Sources/StudioRaster.swift Sources/StudioDrawing.swift Sources/StudioGesture.swift Sources/StudioViewport.swift Sources/StudioDocument.swift Sources/StudioCommit.swift Sources/StudioFiles.swift Sources/StudioVault.swift Sources/StudioRecognition.swift Sources/VisionReply.swift
run StudioOptionsTests Sources/Language.swift Sources/StudioModel.swift Sources/StudioRaster.swift Sources/StudioGesture.swift Sources/StudioDrawing.swift Sources/StudioViewport.swift Sources/StudioDocument.swift Sources/KeyCombo.swift Sources/StudioOptions.swift
run StudioBoundsTests Sources/StudioBounds.swift
run StudioScrollTests Sources/StudioScroll.swift
run FilmTimelineTests Sources/Language.swift Sources/StudioModel.swift Sources/FilmModel.swift Sources/FilmTimeline.swift
run FilmExportTests Tests/FilmFixture.swift Sources/Language.swift Sources/StudioModel.swift Sources/FilmModel.swift Sources/FilmTimeline.swift Sources/StudioRaster.swift Sources/StudioDrawing.swift Sources/FilmRenderer.swift Sources/VideoFiles.swift Sources/FilmSource.swift Sources/FilmSound.swift Sources/StudioCommit.swift Sources/FilmExportEngine.swift
run FilmLiveTests Sources/Language.swift Sources/StudioModel.swift Sources/FilmModel.swift Sources/FilmTimeline.swift Sources/StudioRaster.swift Sources/StudioDrawing.swift Sources/FilmRenderer.swift Sources/VideoFiles.swift Sources/FilmSource.swift Sources/FilmSound.swift Sources/StudioCommit.swift Sources/FilmExportEngine.swift Sources/FilmLiveWriter.swift Sources/FilmProject.swift
run CloudTests Sources/Language.swift Sources/CloudModel.swift Sources/CloudHTTP.swift Sources/CloudS3.swift Sources/CloudDrive.swift Sources/CloudTransfer.swift Sources/CloudLogin.swift
run IconPackTests Sources/Language.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/IconPack.swift Sources/IconPhoto.swift
run BrowserPinTests Sources/Language.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/BrowserPins.swift
run DirectoryTests Sources/DockDirectory.swift
run SpaceBindingsTests Sources/Language.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/KeyCombo.swift Sources/SpaceBindings.swift
run DockPresenceTests Sources/DockPresence.swift Sources/Desktops.swift
run TrashTests Sources/TrashWatch.swift
run InputSafetyTests Sources/InputSafety.swift
run InputPortTests Sources/InputSafety.swift
run CommandTabTests Sources/InputSafety.swift Sources/CommandTab.swift
run AgentSessionTests Sources/AgentUsage.swift Sources/AgentQuestion.swift Sources/AgentActivity.swift Sources/AgentFileIndex.swift Sources/AgentOrigin.swift Sources/AgentActivityMonitor.swift
run QuotaChoiceTests Sources/AgentUsage.swift
run AgentHookTests Sources/AgentHook.swift
run MixerTests -I Sources/Realtime Sources/MixerPlan.swift Sources/MixerHardware.swift Sources/MixerEngine.swift Sources/OutputDevices.swift
run AgendaTests Sources/Language.swift Sources/WidgetTime.swift Sources/AgendaModel.swift Sources/AgendaStore.swift
run MeterTests Sources/MeterVolume.swift Sources/InterfaceBytes.swift
run HamsterSpriteTests Sources/HamsterSprite.swift
run AwakeMarkTests Sources/AwakeMark.swift Sources/Language.swift Sources/MenuBarPlaces.swift
run AwakePolicyTests Sources/AwakePolicy.swift Sources/AwakeController.swift
run AwakeDetectionTests Sources/AwakeDetection.swift
run DesktopLayoutTests Sources/Language.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/DesktopLayout.swift
run VoiceLibraryTests Sources/VoiceLibrary.swift
run DockUtilitiesTests Sources/DockUtilities.swift
run ClockPulseTests Sources/Language.swift Sources/DockCatalog.swift Sources/DockModel.swift Sources/ClockPulse.swift
run DockSceneTests Sources/DockSceneMotion.swift
run AgentBalanceTests Sources/Language.swift Sources/SectionID.swift Sources/PanelOptions.swift Sources/MediaOptions.swift Sources/KeyCombo.swift Sources/Marks.swift Sources/AgentUsage.swift Sources/AgentFileIndex.swift Sources/AgentSources.swift Sources/Agents.swift Sources/UpdateOffers.swift
while (( first < next )); do finish_test; done
if [[ -n "$terminal_pid" ]]; then wait "$terminal_pid"; fi
