#!/bin/bash
# Compile the fixture binaries with ./test.sh ShotsTests StudioFilesTests StudioVisionTests.
# Restrict only these processes and the Vision worker. No system network settings change.
set -euo pipefail
cd "$(dirname "$0")/.."
build="${BUILD_DIR:-$PWD/.build}"
test -x /usr/bin/sandbox-exec || { echo "This Mac does not provide sandbox-exec." >&2; exit 1; }
profile='(version 1) (allow default) (deny network-outbound (remote ip)) (deny network-inbound (local ip))'
for target in ShotsTests StudioFilesTests StudioVisionTests; do
    if [[ ! -x "$build/$target" ]]; then
        echo "Missing $target. Run ./test.sh ShotsTests StudioFilesTests StudioVisionTests first." >&2
        exit 1
    fi
    /usr/bin/sandbox-exec -p "$profile" "$build/$target"
done
