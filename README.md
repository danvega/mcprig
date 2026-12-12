# MCP Rig

[![CI](https://github.com/danvega/mcprig/actions/workflows/ci.yml/badge.svg)](https://github.com/danvega/mcprig/actions/workflows/ci.yml)
[![Latest Release](https://img.shields.io/github/v/release/danvega/mcprig?label=release&color=2563eb)](https://github.com/danvega/mcprig/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/danvega/mcprig/total?label=downloads&color=16a34a)](https://github.com/danvega/mcprig/releases)
[![License: AGPL v3](https://img.shields.io/github/license/danvega/mcprig?color=ea580c)](LICENSE)
[![Platform: macOS 15+ Apple Silicon](https://img.shields.io/badge/macOS-15%2B%20Apple%20Silicon-111827?logo=apple&logoColor=white)](https://github.com/danvega/mcprig/releases/latest)
[![Swift 6.0](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://swift.org)
[![GitHub Stars](https://img.shields.io/github/stars/danvega/mcprig?color=eab308)](https://github.com/danvega/mcprig/stargazers)

**The native macOS workbench for your Model Context Protocol (MCP) servers.**  
[Website (getmcprig.com)](https://getmcprig.com) · [Download v1.0.0 (.dmg)](https://getmcprig.com/download) · [Documentation](docs/README.md) · [Discussions](https://github.com/danvega/mcprig/discussions) · [All Releases](https://github.com/danvega/mcprig/releases) · [Contributing](CONTRIBUTING.md)

> [!NOTE]
> **Free & Open Source:** MCP Rig is free and open source under the [GNU AGPLv3](LICENSE) (zero telemetry, zero cloud accounts, 100% local on your Mac).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.webp">
  <img src="docs/images/overview-light.webp" alt="MCP Rig Overview dashboard showing exposed secrets, context-token footprint, and the Doctor health score">
</picture>

---

## Why MCP Rig?

AI coding tools scatter raw GitHub, Stripe, database, and API tokens across plaintext JSON and TOML files in different corners of your Mac. **MCP Rig** gives you one native SwiftUI control center to:

* **Lock Down Plaintext Secrets (macOS Keychain Secrets Vault):** Automatically scans environment variables, HTTP headers, and CLI args across all 11 AI clients, previews redacted unified diffs, migrates raw secrets into macOS Keychain (`keychain://mcprig/...`), scrubs backups, and injects credentials strictly in memory at launch via `mcprig-proxy`.
* **Discover & Install MCP Servers:** Browse 26+ curated verified developer servers offline or search the live Official MCP Registry (`registry.modelcontextprotocol.io`). See which clients already have each server installed, test-drive any server in Playground first, or install into multiple clients at once with Keychain protection.
* **Manage All 11 AI Clients:** Auto-discovers Claude Desktop, Claude Code, Cursor, Windsurf, VS Code, Codex CLI, Gemini CLI, Zed, Raycast, OpenCode, and Antigravity — preserving unrelated keys, symlinks, comments, and `0600` permissions with atomic backups & 1-click rollback.
* **Built-In Native MCP Playground:** Test local or remote MCP servers (`stdio` JAR/Node/Python/Docker/binaries and Streamable HTTP) without installing them into a client first. Includes an **OAuth 2.1 + PKCE (S256) Debugger** (RFC 9728 / RFC 8414 / RFC 7591 / JWT `aud` linter), **`stdout` Corruption Detector**, **0–100 Protocol & Schema Audit**, **Saved Tool Test Suites (`Run All`)**, **Reconnect Schema Diff**, and a redacted wire console.
* **Server Profiles & Context-Window Budget:** Group servers into task-focused profiles (*Spring & Java Dev*, *Creator & Content*, *Minimal*) and switch from the app or macOS Menu Bar to reclaim tens of thousands of context tokens.
* **Live Traffic, Rug-Pull Shield & Process Watchdog:** Inspect redacted JSON-RPC 2.0 calls with millisecond latency, detect SHA-256 tool schema changes, reap orphaned stdio processes, and run **MCP Rig Doctor (`mcprig-proxy doctor`)** for a 0–100 workstation health grade.

---

## Screenshots

<table>
  <tr>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/secrets-vault-dark.webp">
        <img src="docs/images/secrets-vault-light.webp" alt="Secrets Vault listing plaintext API keys found in Claude Code, Cursor, and VS Code configs">
      </picture>
      <p align="center"><b>Secrets Vault.</b> Find plaintext keys and move them into macOS Keychain.</p>
    </td>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/discover-dark.webp">
        <img src="docs/images/discover-light.webp" alt="Discover view with verified MCP servers and Official MCP Registry search">
      </picture>
      <p align="center"><b>Discover.</b> Browse verified servers or search the Official MCP Registry.</p>
    </td>
  </tr>
  <tr>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/playground-dark.webp">
        <img src="docs/images/playground-light.webp" alt="Playground connected to a coffee-orders MCP server, showing its tools and saved tests">
      </picture>
      <p align="center"><b>Playground.</b> Test any MCP server before you install it.</p>
    </td>
    <td width="50%">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/profiles-dark.webp">
        <img src="docs/images/profiles-light.webp" alt="Server Profiles view with task-focused profiles and their token cost">
      </picture>
      <p align="center"><b>Profiles.</b> Switch server sets and save context tokens.</p>
    </td>
  </tr>
</table>

---

## Download

Download the latest signed & Apple-notarized macOS `.dmg` (Apple Silicon, macOS 15+) from **[GitHub Releases](https://github.com/danvega/mcprig/releases/latest)** — automatic updates are powered by **Sparkle 2**.

---

## Documentation & Feedback

- **[User Documentation](docs/README.md):** [Getting Started](docs/getting-started.md) · [Secrets Vault & Keychain](docs/secrets-vault.md) · [Playground & Auth Debugging](docs/playground-and-auth.md) · [Discover, Profiles & Pruning](docs/profiles-and-discover.md) · [Troubleshooting](docs/troubleshooting.md)
- **Questions, ideas, & general feedback:** [GitHub Discussions](https://github.com/danvega/mcprig/discussions)
- **Report a bug or request a feature:** [GitHub Issues](https://github.com/danvega/mcprig/issues/new/choose) *(or **Help → Report a Bug…** inside MCP Rig)*
- **Security vulnerabilities:** See [SECURITY.md](SECURITY.md) for private reporting via GitHub Security Advisories

---

## Build & Run from Source

Requires macOS 15+ (Apple Silicon), Xcode 16+ / Swift 6, `xcodegen`, and `swiftlint`.

```bash
# Run all 6 verification gates (hygiene, SwiftLint, strict Swift 6 build, tests, evals, .app build)
./scripts/factory-gate.sh

# Launch the built Release app
open ".factory/derived-data/Build/Products/Release/MCP Rig.app"
```

### Package a macOS DMG

```bash
# Local DMG
./scripts/build-dmg.sh

# Signed & notarized release DMG
DEVELOPER_ID_APP="Developer ID Application: Your Name (TEAMID)" \
NOTARY_PROFILE="mcprig-notary" \
./scripts/build-dmg.sh
```

---

## Local Playground Auth Sandbox

Want to test all 5 Playground auth modes (Bearer Token, API Key, Basic Auth, OAuth 2.1 + PKCE S256 with browser consent, Client Credentials M2M, and JWT `aud` mismatch warnings) without configuring external providers?

```bash
python3 scripts/auth-sandbox-server.py
```

---

## CLI Usage (`mcprig-proxy`)

Bundled inside `MCP Rig.app/Contents/MacOS/mcprig-proxy`:

```bash
# 1. Proxy a stdio MCP server (injects keychain:// env vars & logs redacted JSON-RPC traffic)
mcprig-proxy --server github -- npx -y @modelcontextprotocol/server-github

# 2. Audit all discovered MCP configs or run MCP Rig Doctor (JSON output)
mcprig-proxy audit --home "$HOME"
mcprig-proxy doctor --home "$HOME"

# 3. Probe any stdio MCP server directly (initialize -> tools/list + token estimate)
mcprig-proxy probe --server demo -- /path/to/my-mcp-server

# 4. Run MCP Rig's built-in read-only MCP server over stdio
mcprig-proxy mcp
```

---

## Architecture

* **`MCPRigCore`** — Pure Swift 6 library with zero `SwiftUI`/`AppKit` imports (enforced by static factory gate).
* **`mcprig-proxy`** — Standalone Swift CLI binary handling stdio interception, Keychain secret injection, diagnostics, and MCP Rig's built-in MCP server.
* **`MCP Rig.app`** — Native SwiftUI + `MenuBarExtra` macOS app targeting macOS 15+ (`arm64`).

## License

GNU Affero General Public License v3.0 (AGPL-3.0) — Copyright © 2026 [Dan Vega](https://danvega.dev). See [LICENSE](LICENSE).
