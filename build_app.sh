#!/bin/bash
# Builds VibeAirbag.app (menu bar agent, no Dock icon) into ./build and signs it.
#   ./build_app.sh                         native architecture, ad-hoc signature
#   UNIVERSAL=1 ./build_app.sh             arm64 + x86_64
#   SIGN_ID="Developer ID Application: …" ./build_app.sh   hardened runtime + timestamp (for notarization)
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="VibeAirbag"
BUNDLE_ID="${BUNDLE_ID:-com.lihaila.vibeairbag}"
SIGN_ID="${SIGN_ID:--}"
VERSION="$(grep -o 'static let version = "[^"]*"' Sources/VibeAirbag/Config.swift | cut -d'"' -f2)"
BUILD_NUMBER="$(date +%Y%m%d%H%M)"

ARCH_FLAGS=()
if [ "${UNIVERSAL:-0}" = "1" ]; then ARCH_FLAGS=(--arch arm64 --arch x86_64); fi

echo "==> swift build -c release ${ARCH_FLAGS[*]:-}"
swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

APP="build/${APP_NAME}.app"
echo "==> Assembling ${APP}"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp Scripts/vibe-airbag-hook.sh Scripts/vibe-airbag-mcp.py "$APP/Contents/Resources/"
chmod 755 "$APP/Contents/MacOS/$APP_NAME" "$APP/Contents/Resources/"*.sh "$APP/Contents/Resources/"*.py
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# UI translations: en (keys), zh-Hans, ja, ko. Regenerate with tools/strings.py.
cp -R Resources/Localizations/*.lproj "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>VibeAirbag</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>${APP_NAME}</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key>
    <array><string>en</string><string>zh-Hans</string><string>ja</string><string>ko</string></array>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSHumanReadableCopyright</key><string>© 2026 Lihai La LLC. MIT License. Runs 100% locally.</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [ "$SIGN_ID" = "-" ]; then
  echo "==> Ad-hoc codesigning"
  codesign --force --deep --sign - --timestamp=none "$APP"
else
  echo "==> Signing with: $SIGN_ID"
  # Hardened runtime + secure timestamp are required for notarization. No entitlements needed:
  # the app only uses loopback networking, IOKit power assertions and signals to the user's own processes.
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP/Contents/Resources/vibe-airbag-hook.sh" "$APP/Contents/Resources/vibe-airbag-mcp.py"
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
fi
codesign --verify --deep --strict "$APP"

echo "==> Done: $(pwd)/$APP"
echo "    Run:     open '$APP'"
echo "    Install: cp -R '$APP' /Applications/"
