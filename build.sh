#!/bin/sh
# Builds HızlıMac. Needs only the Xcode Command Line Tools (xcode-select --install).
#   ./build.sh               build for this Mac and install to ~/Applications
#   ./build.sh --universal   build for both Intel and Apple silicon
#   ./build.sh --no-install  leave the app in build/
set -eu
cd "$(dirname "$0")"
VERSION=1.6.0
ARCHS=$(uname -m)
DEST="$HOME/Applications"
for a in "$@"; do
  case "$a" in
    --universal) ARCHS="x86_64 arm64" ;;
    --no-install) DEST="" ;;
    *) sed -n '2,5p' "$0"; exit 1 ;;
  esac
done

APP=build/HizliMac.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
APPS=""; HELPERS=""
for A in $ARCHS; do
  T="$A-apple-macosx14.0"
  clang -Wall -Wextra -O2 -target "$T" -c src/smc.c -o "build/smc-$A.o"
  clang -Wall -Wextra -O2 -target "$T" src/helper.c "build/smc-$A.o" -framework IOKit -o "build/helper-$A"
  swiftc -O -parse-as-library -target "$T" -import-objc-header src/smc.h src/HizliMac.swift "build/smc-$A.o" -o "build/HizliMac-$A"
  APPS="$APPS build/HizliMac-$A"; HELPERS="$HELPERS build/helper-$A"
done
lipo -create $APPS -output "$APP/Contents/MacOS/HizliMac"
lipo -create $HELPERS -output "$APP/Contents/Resources/local.hizlimac.fan"
cp assets/HizliMac.icns assets/runner.png src/helper.sh "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>HizliMac</string>
<key>CFBundleIdentifier</key><string>local.hizlimac</string>
<key>CFBundleName</key><string>HızlıMac</string>
<key>CFBundleDisplayName</key><string>HızlıMac</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>CFBundleIconFile</key><string>HizliMac</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict></plist>
P
codesign --force -s - "$APP/Contents/Resources/local.hizlimac.fan"
codesign --force -s - "$APP"

if [ -n "$DEST" ]; then
  mkdir -p "$DEST"; rm -rf "$DEST/HizliMac.app"; ditto "$APP" "$DEST/HizliMac.app"
  echo "Installed: $DEST/HizliMac.app"
else
  echo "Built: $APP"
fi
