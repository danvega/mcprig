#!/usr/bin/env bash
set -euo pipefail

# Release & App Bundle Preflight Checker
# Generates Xcode project (if project.yml exists), compiles unsigned Debug/Release
# macOS .app bundle, and audits Info.plist, entitlements, and binary integrity.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if [ ! -f project.yml ]; then
  echo "[preflight] No project.yml found — skipping Xcode app bundle check."
  exit 0
fi

APP_NAME="$(python3 -c '
import re
txt = open("project.yml").read()
m = re.search(r"^name:\s*(\S+)", txt, re.M)
print(m.group(1) if m else "App")
')"

PRODUCT_NAME="$(python3 -c '
import re
txt = open("project.yml").read()
m = re.search(r"PRODUCT_NAME:\s*\"?([^\n\"]+)\"?", txt)
print(m.group(1).strip() if m else "")
')"
if [ -z "$PRODUCT_NAME" ]; then
  PRODUCT_NAME="$APP_NAME"
fi

echo "[preflight] Generating Xcode project via XcodeGen for $APP_NAME ($PRODUCT_NAME)..."
xcodegen generate --spec project.yml

DERIVED="$ROOT_DIR/.factory/derived-data"
mkdir -p "$DERIVED"

echo "[preflight] Building macOS .app bundle via xcodebuild..."
xcodebuild \
  -project "${APP_NAME}.xcodeproj" \
  -scheme "$APP_NAME" \
  -configuration Release \
  -derivedDataPath "$DERIVED" \
  -destination 'platform=macOS,arch=arm64' \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  build | tail -n 30

APP_PATH="$DERIVED/Build/Products/Release/${PRODUCT_NAME}.app"
if [ ! -d "$APP_PATH" ]; then
  echo "[preflight] ERROR: Expected app bundle not found at $APP_PATH"
  exit 1
fi

PLIST="$APP_PATH/Contents/Info.plist"
echo "[preflight] Auditing Info.plist at $PLIST..."
for key in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion LSMinimumSystemVersion CFBundleExecutable SUFeedURL; do
  val="$(/usr/libexec/PlistBuddy -c "Print :$key" "$PLIST" 2>/dev/null || true)"
  if [ -z "$val" ]; then
    echo "[preflight] ERROR: Missing required Info.plist key: $key"
    exit 1
  fi
  echo "  ✓ $key = $val"
done

if [ ! -d "$APP_PATH/Contents/Frameworks/Sparkle.framework" ]; then
  echo "[preflight] ERROR: Sparkle.framework not embedded in $APP_PATH/Contents/Frameworks/"
  exit 1
fi
echo "  ✓ Sparkle.framework embedded"

BIN_NAME="$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$PLIST")"
BIN_PATH="$APP_PATH/Contents/MacOS/$BIN_NAME"
if [ ! -x "$BIN_PATH" ]; then
  echo "[preflight] ERROR: Executable missing at $BIN_PATH"
  exit 1
fi

echo "[preflight] Verifying binary architecture..."
file "$BIN_PATH"

echo "[preflight] Checking entitlements file..."
if [ -f "App/${APP_NAME}.entitlements" ]; then
  plutil -lint "App/${APP_NAME}.entitlements"
fi

echo "[preflight] PASSED — ${APP_NAME}.app built and verified cleanly."
