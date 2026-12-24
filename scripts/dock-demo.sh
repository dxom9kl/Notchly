#!/bin/bash
# Assemble actual off-screen SwiftUI frames into a silent presentation.
set -euo pipefail
if [[ $# -lt 2 || $# -gt 3 ]] || [[ "$#" == 3 && "$3" != hud ]]; then
    echo "Usage: $0 <interface-test-views> <output-directory> [hud]" >&2
    exit 1
fi
src=$(cd "$1" && pwd)
out="$2"
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
n=0
frame() {
    local file="$1" num="$2" i
    [[ -f "$file" ]]
    for ((i=0;i<num;i++)); do
        ln -s "$file" "$work/$(printf '%03d' "$n").png"
        n=$((n+1))
    done
}
title=Dock
scenes=(lift-W16)
if [[ "${3:-}" == hud ]]; then
    title=Индикаторы
    scenes=(hud-light hud-finished)
fi
for scene in "${scenes[@]}"; do
    for i in {0..20}; do
        repeat=1
        if [[ "$i" == 0 ]]; then repeat=11
        elif [[ "$i" == 14 ]]; then repeat=54
        elif [[ "$i" == 20 ]]; then repeat=13
        fi
        frame "$src/$scene-$(printf '%02d' "$i").png" "$repeat"
    done
done
ffmpeg -y -hide_banner -loglevel error -framerate 30 -i "$work/%03d.png" -an \
    -vcodec libx264 -pix_fmt yuv420p -crf 17 -threads 3 -movflags +faststart "$out/$title.mp4"
ffmpeg -y -hide_banner -loglevel error -framerate 30 -i "$work/%03d.png" -an \
    -filter_complex "[0:v]scale=800:-2:flags=lanczos,split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5:diff_mode=rectangle" \
    -loop 0 "$out/$title.gif"
