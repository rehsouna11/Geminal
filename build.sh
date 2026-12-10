#!/bin/sh
# Builds GridTerm.app next to this script.
set -e
cd "$(dirname "$0")"
swift build -c release
VERSION=$(cat VERSION)
BUILD=$(( $(cat .build-number 2>/dev/null || echo 0) + 1 ))
echo $BUILD > .build-number
APP=GridTerm.app/Contents
mkdir -p $APP/MacOS $APP/Resources
rm -f $APP/MacOS/GridTerm   # new file, so a running copy is not disturbed
cp .build/release/GridTerm $APP/MacOS/
cp -R .build/release/*.bundle $APP/Resources/ 2>/dev/null || true
cp CHANGELOG.md $APP/Resources/
cp Resources/completions.json $APP/Resources/
cp icon/AppIcon.icns $APP/Resources/
cat > $APP/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>GridTerm</string>
<key>CFBundleIdentifier</key><string>local.gridterm</string>
<key>CFBundleName</key><string>GridTerm</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>NSHumanReadableCopyright</key><string>Terminal engine: SwiftTerm (MIT)</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - GridTerm.app
echo "GridTerm $VERSION (build $BUILD)"

# Install into /Applications (NO_INSTALL=1 skips). Copied beside the old one first, then swapped,
# so a copy that is running keeps working until it is quit.
if [ -z "$NO_INSTALL" ]; then
  rm -rf /Applications/GridTerm.app.new
  ditto GridTerm.app /Applications/GridTerm.app.new
  rm -rf /Applications/GridTerm.app
  mv /Applications/GridTerm.app.new /Applications/GridTerm.app
  echo "Installed in /Applications. Quit GridTerm (⌘Q) and open it again to use this build."
fi
