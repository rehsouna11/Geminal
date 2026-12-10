#!/bin/sh
# Builds Geminal.app next to this script.
set -e
cd "$(dirname "$0")"
# UNIVERSAL=1 builds for Apple Silicon and Intel (used for releases).
if [ -n "$UNIVERSAL" ]; then
  swift build -c release --arch arm64 --arch x86_64 > .build/universal.log 2>&1 || { cat .build/universal.log; exit 1; }
  BIN=.build/out/Products/Release
else
  swift build -c release
  BIN=.build/release
fi
VERSION=$(cat VERSION)
BUILD=$(( $(cat .build-number 2>/dev/null || echo 0) + 1 ))
echo $BUILD > .build-number
APP=Geminal.app/Contents
mkdir -p $APP/MacOS $APP/Resources
rm -f $APP/MacOS/Geminal   # new file, so a running copy is not disturbed
cp $BIN/Geminal $APP/MacOS/
cp -R $BIN/*.bundle $APP/Resources/ 2>/dev/null || true
cp CHANGELOG.md $APP/Resources/
cp Resources/completions.json $APP/Resources/
cp icon/AppIcon.icns $APP/Resources/
cat > $APP/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Geminal</string>
<key>CFBundleIdentifier</key><string>local.geminal</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>CFBundleName</key><string>Geminal</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>NSHumanReadableCopyright</key><string>Terminal engine: SwiftTerm (MIT)</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - Geminal.app
echo "Geminal $VERSION (build $BUILD)"

# Install into /Applications (NO_INSTALL=1 skips). Copied beside the old one first, then swapped,
# so a copy that is running keeps working until it is quit.
if [ -z "$NO_INSTALL" ]; then
  rm -rf /Applications/Geminal.app.new
  ditto Geminal.app /Applications/Geminal.app.new
  rm -rf /Applications/Geminal.app
  mv /Applications/Geminal.app.new /Applications/Geminal.app
  echo "Installed in /Applications. Quit Geminal (⌘Q) and open it again to use this build."
fi
