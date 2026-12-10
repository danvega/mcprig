# Changelog

All notable changes to **Switchboard** are documented in this file.

## [1.0.0] — 2026-12-10

### Added
* **7-Client Auto-Discovery & Lossless JSON5 Engine**: Claude Desktop, Claude Code, Cursor, Windsurf, VS Code (`servers`), Zed (`context_servers`), and Antigravity. Preserves unknown top-level keys, unrecognized server schemas, dotfile symlinks, and `0600` POSIX permissions.
* **Switchboard Doctor (`MCPDoctorService` + `switchboard-proxy doctor`)**: Instant 0–100 health score (`A+`–`F`) diagnosing plaintext secrets, malformed JSON, missing executables, cross-client config drift, context-window token bloat, broken Keychain references, and JSONC comment notices.
* **macOS Keychain Secrets Vault & Migration Preview**: Detects plaintext secrets in env vars, HTTP headers, and CLI arguments; previews redacted unified diffs before migration; scrubs raw secrets out of timestamped `0600` backups; injects secrets strictly in memory via `switchboard-proxy`.
* **Add / Edit / Delete / Cross-Client Sync (`⌘N` / `⌘E`)**: Quick presets for GitHub, Filesystem, PostgreSQL, Playwright, Stripe, Linear, DVaaS, and Switchboard MCP; direct Keychain secret entry; 1-click Copy to Other Clients with automatic schema translation and Keychain ref cloning.
* **Command Palette (`⌘K`)**: Keyboard-first Raycast/Linear-style fuzzy command launcher for jumping to servers, previewing profiles, migrating secrets, and running actions.
* **Server Profiles & Menu Bar Extra**: Context-window budget bar, redacted unified diff preview with exact token savings, batch rollback on error, and 1-click Menu Bar profile switching.
* **Live MCP Traffic Inspector & Direct Server Prober**: Bidirectional stdio JSON-RPC 2.0 proxy with latency correlation, token accounting, per-server token breakdown pills, line-buffered UTF-8-safe stderr redaction, `O_APPEND | O_NOFOLLOW` + `flock` bounded log compaction, and redacted trace export.
* **Built-in Switchboard MCP Server (`switchboard-proxy mcp`)**: Exposes 6 read-only, masked-only diagnostic tools (`list_clients`, `audit_secrets`, `estimate_context_budget`, `list_profiles`, `get_recent_traffic`, `run_doctor`).
* **Indie License Manager & Commercial Packaging**: Offline-first trial/license activation (`Settings → License`), custom 10-size macOS squircle App Icon, and automated Developer ID signed/notarized DMG pipeline (`scripts/build-dmg.sh`).
