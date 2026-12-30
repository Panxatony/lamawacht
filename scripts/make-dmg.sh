#!/bin/sh
# Baut die App und verpackt sie als "build/Lamawacht-<Version>.dmg".
set -eu
cd "$(dirname "$0")/.."

./scripts/build-app.sh
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
DMG="build/Lamawacht-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

ditto build/Lamawacht.app "$STAGE/Lamawacht.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname Lamawacht -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
hdiutil verify "$DMG" >/dev/null 2>&1
echo "Fertig: $DMG"
