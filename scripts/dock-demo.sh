#!/bin/bash
# Assemble actual off-screen SwiftUI frames into a silent presentation.
set -euo pipefail
if [[ $# -lt 2 || $# -gt 3 ]] || [[ "$#" == 3 && "$3" != hud && "$3" != pet ]]; then
    echo "Usage: $0 <interface-test-views> <output-directory> [hud|pet]" >&2
    exit 1
fi
src=$(cd "$1" && pwd)
out="$2"
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [[ "${3:-}" == pet ]]; then
    root=$(cd "$(dirname "$0")/.." && pwd)
    swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
        "$root/Sources/HamsterSprite.swift" "$root/scripts/HamsterDemo.swift" -o "$work/pet"
    "$work/pet" "$src/lift-W16-00.png" | ffmpeg -y -v error -f rawvideo -s 960x500 -pix_fmt rgba -r 24 -i - \
        -an -c:v libx264 -threads 2 -pix_fmt yuv420p -crf 14 -movflags +faststart "$out/Nova.mp4"
    ffmpeg -y -v error -i "$out/Nova.mp4" -an -filter_complex \
        "[0:v]fps=12,scale=720:-2:flags=lanczos,split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=4:diff_mode=rectangle" \
        -loop 0 "$out/Nova.gif"
    exit 0
fi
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
    scenes=(hud-sound hud-light hud-active hud-ask hud-question hud-finished)
fi
for scene in "${scenes[@]}"; do
    for i in {0..20}; do
        repeat=1
        if [[ "$scene" == hud-* ]]; then
            # 300 frames total. Keep the sample question visible long
            # enough to read it before the checkmark returns.
            case "$i" in
                0) repeat=3 ;;
                14)
                    case "$scene" in
                        hud-sound|hud-light) repeat=21 ;;
                        hud-active|hud-ask) repeat=20 ;;
                        hud-question) repeat=46 ;;
                        hud-finished) repeat=34 ;;
                    esac ;;
                20) repeat=2 ;;
            esac
        elif [[ "$i" == 0 ]]; then repeat=11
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
