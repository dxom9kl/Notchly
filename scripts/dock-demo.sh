#!/bin/bash
# Assemble actual off-screen SwiftUI frames into a silent presentation.
set -euo pipefail
if [[ $# != 2 ]]; then
    echo "Usage: $0 <interface-test-views> <output-directory>" >&2
    exit 1
fi
src="$1"
out="$2"
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
n=0
frame() {
    local file="$1" num="$2" i
    [[ -f "$file" ]]
    for ((i=0;i<num;i++)); do
        ln -s "$(cd "$(dirname "$file")" && pwd)/$(basename "$file")" "$work/$(printf '%03d' "$n").png"
        n=$((n+1))
    done
}
for i in {0..20}; do
    repeat=1
    if [[ "$i" == 0 ]]; then repeat=11
    elif [[ "$i" == 14 ]]; then repeat=54
    elif [[ "$i" == 20 ]]; then repeat=13
    fi
    frame "$src/lift-W16-$(printf '%02d' "$i").png" "$repeat"
done
ffmpeg -y -hide_banner -loglevel error -framerate 30 -i "$work/%03d.png" -an \
    -vcodec libx264 -pix_fmt yuv420p -crf 17 -threads 3 -movflags +faststart "$out/Dock.mp4"
ffmpeg -y -hide_banner -loglevel error -framerate 30 -i "$work/%03d.png" -an \
    -filter_complex "[0:v]scale=800:-2:flags=lanczos,split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
    -loop 0 "$out/Dock.gif"
