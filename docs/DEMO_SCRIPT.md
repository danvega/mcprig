# Switchboard — 90-Second Launch Demo Script (YouTube / X)

## Hook (0:00 – 0:12)
* **Screen:** Terminal showing 4 messy JSON files open side by side (`claude_desktop_config.json`, `~/.claude.json`, `~/.cursor/mcp.json`, Zed `settings.json`).
* **Voiceover:** "If you use MCP servers across Claude Code, Claude Desktop, and Cursor, you probably have API keys sitting in plaintext JSON and 30,000 tokens of unused tool schemas burning every single prompt. So I built **Switchboard** — a native Mac app that's basically Proxyman for MCP."

## Beat 1: Overview & Doctor Health Score (0:12 – 0:28)
* **Screen:** Switchboard main window opens → Overview KPI cards + Switchboard Doctor grade (`C` → `67/100`) highlighting exposed secrets and high context load.
* **Voiceover:** "The moment you open Switchboard, it discovers all 7 MCP clients on your Mac, scores your setup with Switchboard Doctor, and shows exactly which servers are eating your context window."

## Beat 2: One-Click Keychain Migration with Diff Preview (0:28 – 0:45)
* **Screen:** Click **Preview Migration** → `SecretMigrationPreviewSheet` displays clean redacted unified diffs → click **Move to Keychain & Apply** → Exposed Secrets drops to `0`, Doctor score jumps!
* **Voiceover:** "No more API keys in JSON. Switchboard previews the exact diff, scrubs your backup, moves credentials into macOS Keychain, and injects them only in memory at launch."

## Beat 3: Menu Bar Profile Switch + Command Palette `⌘K` (0:45 – 1:02)
* **Screen:** Click Menu Bar icon → switch to **Minimal / Low-Token** (saves 25K+ tokens!) → hit `⌘K` → jump straight to `github` → **Copy to Other Clients** (Claude Desktop → Cursor + Zed).
* **Voiceover:** "Switch profiles from your Menu Bar to slash context overhead, or hit Command-K to jump anywhere and sync servers across Cursor, VS Code, and Zed automatically."

## Beat 4: Live Traffic Inspector & Built-in MCP (1:02 – 1:22)
* **Screen:** Live Traffic Inspector showing `tools/list` (14.2K tok, 382ms) + `tools/call` with `[REDACTED:KEYCHAIN]` in pretty JSON → terminal running `switchboard-proxy mcp` inside Claude Code answering *"What's my MCP health grade?"*
* **Voiceover:** "Inspect every JSON-RPC frame with latency and token counts — all automatically redacted — and even query Switchboard from Claude Code using its own built-in MCP server."

## CTA (1:22 – 1:30)
* **Screen:** Switchboard app icon + `danvega.dev/projects` URL.
* **Voiceover:** "100% native Swift, local-first, \$49 one-time with a 14-day trial and safe Demo Workspace. Link in the description."
