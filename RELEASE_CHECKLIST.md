# MCP Rig v1.0 Release Checklist

Use this checklist before publishing MCP Rig commercially (\$49 Indie License / Setapp).

## 1. Factory Verification (Automated)
- [ ] Run `./scripts/factory-gate.sh` — confirm all 6 gates PASS (0 hygiene violations, 0 SwiftLint strict warnings, Swift 6 `-warnings-as-errors`, unit tests, behavioral evals, Release `.app` bundle).
- [ ] Confirm `MCP Rig.app/Contents/Resources/AppIcon.icns` renders cleanly in Finder, Dock, and About window.

## 2. Signing & Notarization
- [ ] Set your Apple Developer Team ID and Developer ID Application certificate:
  ```bash
  xcrun notarytool store-credentials "mcprig-notary" \
    --apple-id "you@example.com" \
    --team-id "YOUR_TEAM_ID" \
    --password "app-specific-password"
  ```
- [ ] Run signed + notarized DMG build:
  ```bash
  DEVELOPER_ID_APP="Developer ID Application: Dan Vega (YOUR_TEAM_ID)" \
  NOTARY_PROFILE="mcprig-notary" \
  VERSION="1.0.0" \
  ./scripts/build-dmg.sh
  ```
- [ ] Verify Gatekeeper acceptance on a clean test user account:
  ```bash
  spctl --assess --type execute --verbose=4 dist/MCPRig-1.0.0-arm64.dmg
  ```
- [ ] Confirm shared Keychain item read between signed `MCP Rig.app` and `mcprig-proxy` with zero macOS ACL popups.

## 3. Auto-Updates & Commerce (Optional Post-Beta)
- [ ] Wire Sparkle 2 EdDSA public key & `SUFeedURL` into `App/Info.plist` for seamless direct-download updates.
- [ ] Connect Lemon Squeezy / Gumroad / Paddle license verification (offline-grace-period cached activation).
- [ ] Record a 90-second launch demo showing:
  1. Discovering exposed plaintext API keys across Claude Desktop + Claude Code + Cursor.
  2. One-click diff preview + Keychain migration.
  3. Menu-bar profile switch slashing 25K+ context-window tokens.
  4. Live JSON-RPC traffic inspection with automatic `[REDACTED:KEYCHAIN]` masking.
  5. Asking Claude Code to inspect MCP Rig via `mcprig-proxy mcp`.
