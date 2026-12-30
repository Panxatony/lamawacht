#!/bin/sh
# Builds the app and packages it as "build/Lamawacht-<version>.dmg".
# For a release, set $CODESIGN_IDENTITY (Developer ID Application) and $NOTARY_PROFILE
# (keychain profile of notarytool); app and DMG are then signed, notarized and stapled.
set -eu
cd "$(dirname "$0")/.."

if [ -n "${NOTARY_PROFILE:-}" ] && [ -z "${CODESIGN_IDENTITY:-}" ]; then
    echo "NOTARY_PROFILE needs CODESIGN_IDENTITY" >&2
    exit 1
fi

# notarytool can exit with 0 for a rejected upload; stapling then fails and stops the script.
notarize() { xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait; }

./scripts/build-app.sh
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
DMG="build/Lamawacht-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

if [ -n "${NOTARY_PROFILE:-}" ]; then
    ZIP="$(mktemp -d)/Lamawacht.zip"
    ditto -c -k --keepParent build/Lamawacht.app "$ZIP"
    notarize "$ZIP"
    rm -r "$(dirname "$ZIP")"
    xcrun stapler staple build/Lamawacht.app
fi

ditto build/Lamawacht.app "$STAGE/Lamawacht.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname Lamawacht -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null 2>&1
if [ -n "${CODESIGN_IDENTITY:-}" ]; then codesign --force --timestamp --sign "$CODESIGN_IDENTITY" "$DMG"; fi
if [ -n "${NOTARY_PROFILE:-}" ]; then
    notarize "$DMG"
    xcrun stapler staple "$DMG"
fi
echo "Done: $DMG"
