#!/bin/bash
# Builds "On Deck.app" and "OnDeck-<version>.dmg" into ./build
# The version comes from CFBundleShortVersionString in Support/Info.plist.
# Needs Xcode or the Xcode Command Line Tools (xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="On Deck"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)"
# No spaces in the file name: GitHub turns spaces in release downloads into dots.
DMG_NAME="OnDeck-$VERSION.dmg"
DMG="$BUILD_DIR/$DMG_NAME"

echo "▸ Compiling On Deck ${VERSION} (release)…"
if swift build -c release --arch arm64 --arch x86_64 >/dev/null 2>&1; then
  BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
  echo "  Universal build (Apple silicon + Intel)"
else
  swift build -c release
  BIN_DIR="$(swift build -c release --show-bin-path)"
  echo "  Built for this Mac's processor"
fi

echo "▸ Assembling $APP_NAME.app…"
rm -rf "$APP" "$DMG"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Fonts"
cp "$BIN_DIR/OnDeck" "$APP/Contents/MacOS/OnDeck"
cp Support/Info.plist "$APP/Contents/Info.plist"
cp Resources/Fonts/*.ttf "$APP/Contents/Resources/Fonts/"
cp Resources/Fonts/OFL.txt "$APP/Contents/Resources/Fonts/"

echo "▸ Making the icon…"
ICONSET="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

echo "▸ Signing (ad-hoc, for this Mac)…"
codesign --force --deep --sign - "$APP"

echo "▸ Packaging ${DMG_NAME}…"
STAGE="$BUILD_DIR/dmg-stage"
rm -rf "$STAGE" && mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"

echo ""
echo "Done:"
echo "  $(pwd)/$DMG"
echo "Open the DMG and drag On Deck into Applications."
