#!/bin/sh
# Rebuilds Resources/AppIcon.icns from scripts/make-icon.swift.
set -e
work=$(mktemp -d)
swift scripts/make-icon.swift "$work/icon.png"
mkdir "$work/AppIcon.iconset"
for size in 16 32 128 256 512; do
  sips -z $size $size "$work/icon.png" --out "$work/AppIcon.iconset/icon_${size}x${size}.png" > /dev/null
  sips -z $((size * 2)) $((size * 2)) "$work/icon.png" --out "$work/AppIcon.iconset/icon_${size}x${size}@2x.png" > /dev/null
done
iconutil -c icns "$work/AppIcon.iconset" -o Resources/AppIcon.icns
rm -rf "$work"
echo "Wrote Resources/AppIcon.icns"
