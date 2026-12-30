#!/bin/sh
# Baut "build/Lamawacht.app". Signiert ad hoc, oder mit $CODESIGN_IDENTITY.
set -eu
cd "$(dirname "$0")/.."

swift build -c release --product Lamawacht
BIN="$(swift build -c release --show-bin-path)/Lamawacht"
APP="build/Lamawacht.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN" "$APP/Contents/MacOS/Lamawacht"
mkdir -p "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Fertig: $APP"
