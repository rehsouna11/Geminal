#!/bin/sh
# Builds a universal Geminal.app and zips it for GitHub Releases: dist/Geminal-<version>.zip
set -e
cd "$(dirname "$0")"
UNIVERSAL=1 NO_INSTALL=1 ./build.sh
mkdir -p dist
ZIP=dist/Geminal-$(cat VERSION).zip
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent Geminal.app "$ZIP"
lipo -archs Geminal.app/Contents/MacOS/Geminal
echo "$ZIP  $(du -h "$ZIP" | cut -f1)"
