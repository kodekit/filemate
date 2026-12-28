#!/bin/bash
# Builds build/FileMate.app and a disk image. Needs macOS 26 with Xcode or its command line tools.
#
#   ARCH=arm64 Scripts/build-app.sh            build for Apple silicon (default: x86_64)
#   SIGN_IDENTITY="Developer ID …" Scripts/…   sign with a certificate (default: local signature)
#
# To give the app an icon, save it as Resources/AppIcon.icns.
set -euo pipefail
cd "$(dirname "$0")/.."

ARCH="${ARCH:-x86_64}"
IDENTITY="${SIGN_IDENTITY:--}"
VERSION="$(cat VERSION)"
APP="build/FileMate.app"

swift build -c release --arch "$ARCH" --product FileMate
BINARY="$(swift build -c release --arch "$ARCH" --show-bin-path)/FileMate"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/FileMate"
strip -rSTx "$APP/Contents/MacOS/FileMate"
cp Resources/Info.plist "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$VERSION" "$APP/Contents/Info.plist"
if [[ -f Resources/AppIcon.icns ]]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/"
    plutil -insert CFBundleIconFile -string AppIcon "$APP/Contents/Info.plist"
fi

codesign --force --options runtime --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
DMG="build/FileMate-$VERSION-$ARCH.dmg"
rm -f "$DMG"
hdiutil create -quiet -volname FileMate -srcfolder "$STAGE" -format ULMO "$DMG"

du -sh "$APP" "$DMG"
