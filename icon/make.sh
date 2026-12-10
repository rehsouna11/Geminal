#!/bin/sh
# Rebuilds icon/AppIcon.icns from icon/AppIcon.svg. Run it after changing the SVG.
set -e
cd "$(dirname "$0")"
TMP=$(mktemp -d)/AppIcon.iconset
mkdir -p "$TMP"
swiftc -O render.swift -o "$TMP/../render"
for s in 16 32 128 256 512; do
  "$TMP/../render" AppIcon.svg "$TMP/icon_${s}x${s}.png" $s
  "$TMP/../render" AppIcon.svg "$TMP/icon_${s}x${s}@2x.png" $((s * 2))
done
iconutil -c icns "$TMP" -o AppIcon.icns
echo "icon/AppIcon.icns updated"
