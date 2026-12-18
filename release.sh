#!/bin/bash
# Release build: Developer ID signature → notarization → stapling → signed + notarized DMG.
#
#   ./release.sh
#
# Needs (once): the "Developer ID Application" certificate in the keychain and notarization
# credentials stored as a keychain profile:
#   xcrun notarytool store-credentials "parrovo-notary" --apple-id <id> --team-id 9VR66834PF --password <app-specific>
# Override with SIGN_ID=… / NOTARY_PROFILE=… / UNIVERSAL=0.
set -euo pipefail
cd "$(dirname "$0")"

SIGN_ID="${SIGN_ID:-Developer ID Application: Lihai La LLC (9VR66834PF)}"
PROFILE="${NOTARY_PROFILE:-parrovo-notary}"
VERSION="$(grep -o 'static let version = "[^"]*"' Sources/VibeAirbag/Config.swift | cut -d'"' -f2)"
APP="build/VibeAirbag.app"
ZIP="build/VibeAirbag-$VERSION.zip"
DMG="build/VibeAirbag-$VERSION.dmg"

xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 || {
  echo "!! notarization profile '$PROFILE' not found (see the header of this script)"; exit 1; }

echo "==> Build + sign (universal)"
UNIVERSAL="${UNIVERSAL:-1}" SIGN_ID="$SIGN_ID" ./build_app.sh

echo "==> Notarize app"
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"       # ditto keeps symlinks and extended attributes
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"

echo "==> DMG"
STAGE="build/dmg-stage"
rm -rf "$STAGE" "$DMG"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "VibeAirbag" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ "$DMG" >/dev/null
rm -rf "$STAGE"
codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"

# Fresh zip of the stapled app too (for Homebrew casks / scripts).
rm -f "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"

echo "==> Gatekeeper check"
spctl --assess --type execute --verbose=2 "$APP"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
shasum -a 256 "$DMG" "$ZIP"
echo "==> Done: $DMG"
