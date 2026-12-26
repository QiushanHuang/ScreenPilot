#!/bin/bash
# Build the README animation on macOS with Swift and ImageMagick 7.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v magick >/dev/null
out=".build/screen-tour"
mkdir -p "$out/frames" docs/images
swiftc -O -module-cache-path "$out/cache" scripts/render-screen-tour.swift -o "$out/render"
"$out/render" "$out/frames" --palette
"$out/render" "$out" 0

# The whole loop shares a single color map. Leave one entry for transparent
# deltas, and avoid temporal noise in the parts of the desk that stay still.
magick "$out"/frames/{000,018,023,028,036,080,124,200,225,277,304}.png \
    -alpha off -resize 720x160 +append +dither -colors 255 -unique-colors "$out/palette.png"
# Keep the encoder's working set bounded on small laptops.
parts=()
for ((n=0; n<8; ++n)); do
    group=()
    for ((j=n*44; j<(n+1)*44; ++j)); do
        group+=("$(printf '%s/frames/%03d.png' "$out" "$j")")
    done
    part="$out/part$n.gif"
    magick -delay 4 -dispose None "${group[@]}" -alpha off +dither -remap "$out/palette.png" \
        -layers OptimizeFrame -layers OptimizeTransparency -strip "$part"
    parts+=("$part")
done
magick "${parts[@]}" -loop 0 -strip "$out/screen-tour.gif"
cp "$out/000.png" docs/images/screen-tour.png
cp "$out/screen-tour.gif" docs/images/
ls -lh docs/images/screen-tour.{png,gif}
