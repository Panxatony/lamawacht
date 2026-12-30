#!/bin/sh
# Builds "build/Lamawacht.app". Signs ad hoc, or with $CODESIGN_IDENTITY.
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
for CATALOG in Localizable InfoPlist; do
    xcrun xcstringstool compile "Resources/$CATALOG.xcstrings" --output-directory "$APP/Contents/Resources"
done
if [ -n "${CODESIGN_IDENTITY:-}" ]; then
    # Notarization requires the hardened runtime and a secure timestamp.
    codesign --force --options runtime --timestamp --sign "$CODESIGN_IDENTITY" "$APP"
else
    codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"
echo "Done: $APP"
