#!/usr/bin/env bash
set -euo pipefail

# Build, optionally Developer-ID sign + notarize, and package MCP Rig.app into a macOS DMG.
#
# Local unsigned DMG test:
#   ./scripts/build-dmg.sh
#
# Signed + Notarized commercial release:
#   DEVELOPER_ID_APP="Developer ID Application: Dan Vega (TEAMID)" \
#   NOTARY_PROFILE="mcprig-notary" \
#   ./scripts/build-dmg.sh

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"
OUT_DIR="$ROOT_DIR/dist"
DERIVED="$ROOT_DIR/.factory/derived-data"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT

echo ">>> [1/4] Generating MCPRig.xcodeproj via XcodeGen"
xcodegen generate --spec project.yml

echo ">>> [2/4] Building Release MCP Rig.app (arm64)"
if [ -n "${DEVELOPER_ID_APP:-}" ]; then
  if [ -z "${DEVELOPMENT_TEAM:-}" ]; then
    echo "ERROR: DEVELOPMENT_TEAM must be set when signing with DEVELOPER_ID_APP."
    exit 1
  fi
  EXTRA_SIGN_ARGS=(
    MARKETING_VERSION="$VERSION"
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER"
    CODE_SIGN_STYLE=Manual
    DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM"
    CODE_SIGN_IDENTITY="$DEVELOPER_ID_APP"
    OTHER_CODE_SIGN_FLAGS="--timestamp --options=runtime"
  )
  if [ -n "${PROVISIONING_PROFILE_SPECIFIER:-}" ]; then
    EXTRA_SIGN_ARGS+=(PROVISIONING_PROFILE_SPECIFIER="$PROVISIONING_PROFILE_SPECIFIER")
  fi
  xcodebuild \
    -project MCPRig.xcodeproj \
    -scheme MCPRig \
    -configuration Release \
    -derivedDataPath "$DERIVED" \
    -destination 'platform=macOS,arch=arm64' \
    "${EXTRA_SIGN_ARGS[@]}" \
    build | tail -n 25
else
  xcodebuild \
    -project MCPRig.xcodeproj \
    -scheme MCPRig \
    -configuration Release \
    -derivedDataPath "$DERIVED" \
    -destination 'platform=macOS,arch=arm64' \
    MARKETING_VERSION="$VERSION" \
    CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    build | tail -n 25
fi

APP_PATH="$DERIVED/Build/Products/Release/MCP Rig.app"
if [ ! -d "$APP_PATH" ]; then
  echo "ERROR: MCP Rig.app not found at $APP_PATH"
  exit 1
fi

if [ -n "${DEVELOPER_ID_APP:-}" ]; then
  echo ">>> Signing embedded Sparkle helpers & verifying Developer ID code signature..."
  SPARKLE_FW="$APP_PATH/Contents/Frameworks/Sparkle.framework/Versions/B"
  if [ -d "$SPARKLE_FW" ]; then
    for helper in \
      "$SPARKLE_FW/XPCServices/Installer.xpc" \
      "$SPARKLE_FW/XPCServices/Downloader.xpc" \
      "$SPARKLE_FW/Autoupdate" \
      "$SPARKLE_FW/Updater.app" \
      "$APP_PATH/Contents/Frameworks/Sparkle.framework"; do
      if [ -e "$helper" ]; then
        codesign --force --sign "$DEVELOPER_ID_APP" --timestamp --options runtime "$helper"
      fi
    done
    codesign --force --sign "$DEVELOPER_ID_APP" --timestamp --options runtime --entitlements App/MCPRig.entitlements "$APP_PATH"
  fi
  codesign --verify --deep --strict --verbose=2 "$APP_PATH"
fi

echo ">>> [3/4] Preparing DMG staging folder"
mkdir -p "$OUT_DIR"
cp -R "$APP_PATH" "$STAGING/MCP Rig.app"
ln -s /Applications "$STAGING/Applications"

DMG_PATH="$OUT_DIR/MCPRig-${VERSION}-arm64.dmg"
rm -f "$DMG_PATH"

echo ">>> [4/4] Creating compressed DMG at $DMG_PATH"
hdiutil create \
  -volname "MCP Rig" \
  -srcfolder "$STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

if [ -n "${DEVELOPER_ID_APP:-}" ]; then
  echo ">>> Signing DMG with Developer ID..."
  codesign --force --sign "$DEVELOPER_ID_APP" --timestamp "$DMG_PATH"
fi

if [ -n "${NOTARY_PROFILE:-}" ]; then
  echo ">>> Submitting DMG to Apple Notary Service (Keychain profile: $NOTARY_PROFILE)..."
  xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
elif [ -n "${APPLE_API_KEY_FILE:-}" ] && [ -n "${APPLE_API_KEY_ID:-}" ] && [ -n "${APPLE_API_ISSUER_ID:-}" ]; then
  echo ">>> Submitting DMG to Apple Notary Service (App Store Connect API key)..."
  xcrun notarytool submit "$DMG_PATH" \
    --key "$APPLE_API_KEY_FILE" \
    --key-id "$APPLE_API_KEY_ID" \
    --issuer "$APPLE_API_ISSUER_ID" \
    --wait
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
fi

shasum -a 256 "$DMG_PATH" > "${DMG_PATH}.sha256"

echo "============================================================"
echo " DMG READY: $DMG_PATH"
ls -lh "$DMG_PATH"
echo "============================================================"
