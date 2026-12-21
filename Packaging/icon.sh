#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
icons="$work/AppIcon.iconset"
mkdir -p "$icons"
for points in 16 32 128 256 512; do
    for scale in 1 2; do
        size=$((points * scale))
        suffix=""
        if [[ $scale == 2 ]]; then suffix="@2x"; fi
        rsvg-convert -w "$size" -h "$size" -o "$icons/icon_${points}x${points}${suffix}.png" AppIcon.svg
    done
done
iconutil -c icns "$icons" -o AppIcon.icns
