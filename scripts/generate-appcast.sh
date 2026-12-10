#!/usr/bin/env bash
# Signs a release DMG with Sparkle's Ed25519 key and writes dist/appcast.xml.
#
# Prerequisites (one-time setup):
#   1. Run Sparkle's key generator (after one xcodebuild resolves Sparkle):
#        .factory/derived-data/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_keys --account mcprig
#   2. Copy the printed SUPublicEDKey into project.yml (SPARKLE_PUBLIC_ED_KEY).
#   3. Export the private key for CI or local signing:
#        generate_keys --account mcprig -x /dev/stdout
#
# Usage:
#   TAG=v1.0.0 \
#   SPARKLE_ED_PRIVATE_KEY="<base64-private-key>" \
#   ./scripts/generate-appcast.sh [path-to-dmg] [path-to-release-notes.md]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

TAG="${TAG:?Set TAG (e.g. v1.0.0)}"
VERSION="${VERSION:-${TAG#v}}"
DMG_PATH="${1:-$ROOT_DIR/dist/MCPRig-${VERSION}-arm64.dmg}"
NOTES_PATH="${2:-}"
DOWNLOAD_URL="${DOWNLOAD_URL:-https://github.com/danvega/mcprig/releases/download/${TAG}/$(basename "$DMG_PATH")}"
APP_PATH="$ROOT_DIR/.factory/derived-data/Build/Products/Release/MCP Rig.app"
SPARKLE_BIN="$ROOT_DIR/.factory/derived-data/SourcePackages/artifacts/sparkle/Sparkle/bin"
OUT_FEED="$ROOT_DIR/dist/appcast.xml"

fail() { echo "ERROR: $*" >&2; exit 1; }

[ -n "${SPARKLE_ED_PRIVATE_KEY:-}" ] || fail "SPARKLE_ED_PRIVATE_KEY is not set."
[ -x "$SPARKLE_BIN/sign_update" ] || fail "Sparkle sign_update not found at $SPARKLE_BIN. Run ./scripts/build-dmg.sh first."
[ -f "$DMG_PATH" ] || fail "DMG not found at $DMG_PATH."
[ -d "$APP_PATH" ] || fail "MCP Rig.app not found at $APP_PATH."

PLIST="$APP_PATH/Contents/Info.plist"
SHORT_VER="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
BUILD_NUM="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
MIN_OS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$PLIST")"
PUBLIC_KEY="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$PLIST" 2>/dev/null || true)"
[ -n "$PUBLIC_KEY" ] || fail "SUPublicEDKey is empty in Info.plist. Set SPARKLE_PUBLIC_ED_KEY in project.yml first."

DERIVED_PUB="$(printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | xcrun swift -e '
import CryptoKit
import Foundation
let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
    .trimmingCharacters(in: .whitespacesAndNewlines)
guard let raw = Data(base64Encoded: text), raw.count >= 32,
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw.prefix(32)) else { exit(1) }
print(key.publicKey.rawRepresentation.base64EncodedString())
')" || fail "SPARKLE_ED_PRIVATE_KEY is not a valid base64 Ed25519 private key."

[ "$DERIVED_PUB" = "$PUBLIC_KEY" ] || fail "SPARKLE_ED_PRIVATE_KEY does not match SUPublicEDKey in MCP Rig.app!"

ATTRIBUTES="$(printf '%s' "$SPARKLE_ED_PRIVATE_KEY" | "$SPARKLE_BIN/sign_update" --ed-key-file - "$DMG_PATH")"
case "$ATTRIBUTES" in
  *sparkle:edSignature=*length=*) ;;
  *) fail "sign_update did not return expected signature attributes: $ATTRIBUTES" ;;
esac

if [ -n "$NOTES_PATH" ] && [ -f "$NOTES_PATH" ]; then
  NOTES_HTML="$(sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' "$NOTES_PATH" | awk '
    function close_list() { if (in_list) { print "</ul>"; in_list = 0 } }
    /^## /  { close_list(); print "<h3>" substr($0, 4) "</h3>"; next }
    /^- /   { if (!in_list) { print "<ul>"; in_list = 1 } print "<li>" substr($0, 3) "</li>"; next }
    /^$/    { close_list(); next }
            { close_list(); print "<p>" $0 "</p>" }
    END     { close_list() }')"
else
  NOTES_HTML="<p>MCP Rig ${SHORT_VER} release. See <a href=\"https://github.com/danvega/mcprig/releases/tag/${TAG}\">release notes on GitHub</a>.</p>"
fi

mkdir -p "$(dirname "$OUT_FEED")"
cat > "$OUT_FEED" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>MCP Rig Updates</title>
    <link>https://getmcprig.com/appcast.xml</link>
    <description>Automatic updates for MCP Rig on macOS.</description>
    <language>en</language>
    <item>
      <title>MCP Rig ${SHORT_VER}</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>${BUILD_NUM}</sparkle:version>
      <sparkle:shortVersionString>${SHORT_VER}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>${MIN_OS}</sparkle:minimumSystemVersion>
      <description><![CDATA[${NOTES_HTML}]]></description>
      <enclosure url="${DOWNLOAD_URL}" type="application/octet-stream" ${ATTRIBUTES} />
    </item>
  </channel>
</rss>
XML

xmllint --noout "$OUT_FEED" || fail "Generated appcast.xml is not valid XML."
echo "Wrote signed Sparkle appcast to $OUT_FEED for MCP Rig ${SHORT_VER} (build ${BUILD_NUM})."
echo "Copy $OUT_FEED -> mcprig-site/appcast.xml and deploy to https://getmcprig.com/appcast.xml."
