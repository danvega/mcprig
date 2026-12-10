# Switchboard

> **The Proxyman / TablePlus of MCP.**  
> One native macOS app to manage, secure in Keychain, profile-switch, sync across IDEs, and inspect every Model Context Protocol (MCP) server on your Mac.

---

## Highlights

* **7-Client Auto-Discovery & Lossless JSON5 Engine**: Claude Desktop, Claude Code, Cursor, Windsurf, VS Code (`servers`), Zed (`context_servers`), and Antigravity. Preserves unrelated keys, unrecognized server entries, dotfile symlinks, and `0600` file permissions.
* **macOS Keychain Secrets Vault**: Scans env vars, HTTP headers, and CLI args for plaintext credentials; previews redacted unified diffs before migration; scrubs raw tokens from backups; injects secrets strictly in memory via `switchboard-proxy` (fail-closed if missing).
* **Add, Edit & Cross-Client Sync (`⌘N` / `⌘E`)**: Add servers with direct Keychain secret entry (zero plaintext ever written to disk) and copy any server across other AI clients with automatic schema translation.
* **Server Profiles & Context-Window Budget**: Switch profiles (*Spring & Java Dev*, *Creator & Content*, *Minimal*) from the main window or **Menu Bar Extra**, previewing exact context-window token savings and redacted unified diffs before writing.
* **Live MCP Traffic Inspector & Server Prober**: Intercept stdio JSON-RPC 2.0 traffic with exact latency (ms), calibrated token accounting, line-buffered stderr redaction, `flock`-locked `0600` JSONL logs, and one-click redacted trace export.
* **Switchboard Doctor (`switchboard-proxy doctor`)**: Instant 0–100 MCP health grade (`A+`–`F`) diagnosing exposed secrets, malformed JSON, missing binaries, cross-client config drift, and context-window bloat.
* **Command Palette (`⌘K`) & Quick Presets (`⌘N`)**: Fuzzy-jump to any server, profile, or action in milliseconds, or add popular MCP servers (GitHub, Postgres, Playwright, Stripe, Linear, DVaaS) in 1 click.
* **Built-in Switchboard MCP Server (`switchboard-proxy mcp`)**: Let Claude Code or Claude Desktop query your MCP setup (`list_clients`, `audit_secrets`, `estimate_context_budget`, `list_profiles`, `get_recent_traffic`, `run_doctor`) directly over stdio.
* **Safe Demo Workspace**: Launches safely in an isolated Demo Workspace until you toggle to **Live Mac Scan** (`⇧⌘M`).

---

## Quick Start

### Run the Built App
```bash
open .factory/derived-data/Build/Products/Release/Switchboard.app
```

### Build & Verify Everything (Personal Software Factory)
```bash
./scripts/factory-gate.sh
```

### Package a macOS DMG
```bash
# Local unsigned test DMG
./scripts/build-dmg.sh

# Signed & notarized release DMG
DEVELOPER_ID_APP="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="switchboard-notary" \
./scripts/build-dmg.sh
```

---

## CLI Usage (`switchboard-proxy`)

Bundled inside `Switchboard.app/Contents/MacOS/switchboard-proxy`:

```bash
# 1. Proxy a stdio MCP server (injects keychain:// env vars & logs redacted JSON-RPC traffic)
switchboard-proxy --server github -- npx -y @modelcontextprotocol/server-github

# 2. Audit all discovered MCP configs or run Switchboard Doctor (JSON output)
switchboard-proxy audit --home "$HOME"
switchboard-proxy doctor --home "$HOME"

# 3. Probe any stdio MCP server directly (initialize -> tools/list + token estimate)
switchboard-proxy probe --server clearing -- /Applications/Clearing.app/Contents/MacOS/clearing-mcp

# 4. Run Switchboard's built-in read-only MCP server over stdio
switchboard-proxy mcp
```

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `⌘K` | Open Command Palette (jump to any server, profile, or action) |
| `⌘1` – `⌘6` | Jump between Overview, Clients & Servers, Profiles, Secrets Vault, Live Traffic, and Backups |
| `⌘N` | Add new MCP server |
| `⌘E` | Edit selected MCP server |
| `⌘R` | Rescan all MCP client configs |
| `⇧⌘M` | Toggle Demo Workspace ↔ Live Mac Scan |
| `⌘,` | Open Settings |

---

## Architecture

* **`SwitchboardCore`** — Pure Swift 6 library with zero `SwiftUI`/`AppKit` imports (enforced by static factory gate).
* **`switchboard-proxy`** — Standalone Swift CLI binary handling stdio interception, Keychain secret injection, diagnostics, and Switchboard's built-in MCP server.
* **`Switchboard.app`** — Thin native SwiftUI + `MenuBarExtra` macOS shell targeting macOS 15+ (`arm64`).
