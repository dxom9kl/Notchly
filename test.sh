#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
BUILD="${BUILD_DIR:-$PWD/.build}"
mkdir -p "$BUILD"
swiftc -swift-version 5 -module-cache-path "$BUILD/Modules" -target "$(uname -m)-apple-macos14.0" Sources/OutputDevices.swift Sources/YouTube.swift Tests/MediaTests.swift -o "$BUILD/MediaTests"
"$BUILD/MediaTests"
swiftc -swift-version 5 -module-cache-path "$BUILD/Modules" -target "$(uname -m)-apple-macos14.0" Sources/Language.swift Sources/SectionID.swift Tests/LanguageTests.swift -o "$BUILD/LanguageTests"
"$BUILD/LanguageTests"
swiftc -swift-version 5 -module-cache-path "$BUILD/Modules" -target "$(uname -m)-apple-macos14.0" Sources/Language.swift Sources/SectionID.swift Sources/PanelOptions.swift Tests/OptionsTests.swift -o "$BUILD/OptionsTests"
"$BUILD/OptionsTests"
swiftc -swift-version 5 -module-cache-path "$BUILD/Modules" -target "$(uname -m)-apple-macos14.0" Sources/ClockPhoto.swift Tests/ClockTests.swift -o "$BUILD/ClockTests"
"$BUILD/ClockTests"
