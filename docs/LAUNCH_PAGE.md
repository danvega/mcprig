# Switchboard — Stop Editing Brittle MCP JSON Files by Hand

> **One native macOS app to manage, secure, profile-switch, and inspect every MCP server across every AI client on your Mac.**

---

## The Problem I Kept Hitting

After shipping built-in MCP servers in `Clearing`, `Wrap`, and `DVaaS` — and using Claude Desktop, Claude Code, Cursor, VS Code, and Zed every day — my local MCP setup turned into a mess:

1. **Five incompatible JSON files** hidden across `~/Library/Application Support`, `~/.claude.json`, `~/.cursor`, and `~/.config/zed` (`mcpServers` vs `servers` vs nested `context_servers`).
2. **Plaintext API keys sitting on disk** in every config file (`GITHUB_PERSONAL_ACCESS_TOKEN`, `STRIPE_API_KEY`, `DATABASE_URL`).
3. **30,000+ context tokens burned before I type a single word**, because twenty idle MCP tool schemas stay loaded in every session.
4. **Zero visibility when a server hangs or errors** — no latency numbers, no token breakdown, and no safe way to copy a working server from Claude Desktop into Cursor.

Developers already love native Mac tools like **Proxyman** for HTTP and **TablePlus** for databases. **Switchboard is that tool for MCP.**

---

## What Switchboard Does

* **Auto-Discovers 7 MCP Clients**: Claude Desktop, Claude Code, Cursor, Windsurf, VS Code, Zed, and Antigravity — preserving symlinks, `0600` permissions, and all unrelated keys.
* **Moves Secrets to macOS Keychain**: Flags plaintext tokens, shows an exact redacted diff preview, scrubs the pre-migration backup, and injects secrets strictly in memory at launch via `switchboard-proxy`.
* **1-Click Profiles from Your Menu Bar**: Switch between *Spring & Java Dev*, *Creator & Content*, or *Minimal / Low-Token* and reclaim 20K–40K context tokens instantly.
* **Live JSON-RPC Traffic & Token Inspector**: See every `initialize`, `tools/list`, and `tools/call` with round-trip latency (ms), estimated token cost, and automatic `[REDACTED:KEYCHAIN]` masking.
* **Switchboard Doctor (A+ to F Health Score)**: Catches exposed secrets, malformed JSON, missing binaries, and cross-client configuration drift in seconds.
* **Built-In MCP Server (`switchboard-proxy mcp`)**: Ask Claude Code *"Hey Switchboard, what's my MCP health score and which server is eating the most tokens?"*

---

## Pricing & Philosophy

* **\$49 one-time Indie License** (includes 1 year of updates, use on all your Macs).
* **100% local-first native Swift 6** — zero cloud accounts, zero telemetry, zero recurring server bills.
* **14-day free trial + built-in Demo Workspace** so you can explore every screen safely before touching a single real config file.
