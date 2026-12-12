# Getting Started

MCP Rig is a native SwiftUI macOS application (macOS 15 Sequoia+, Apple Silicon) that discovers, secures, manages, and tests Model Context Protocol (MCP) servers across all of your AI coding clients — 100% locally with zero cloud accounts and zero telemetry.

## 1. Install MCP Rig

1. Download the latest signed & Apple-notarized `.dmg` from **[getmcprig.com/download](https://getmcprig.com/download)** or **[GitHub Releases](https://github.com/danvega/mcprig/releases/latest)**.
2. Open `MCPRig-<version>-arm64.dmg` and drag **MCP Rig.app** into your **Applications** folder.
3. Launch **MCP Rig** from Applications, Spotlight, or Raycast.

### Automatic Updates (Sparkle 2)

Signed releases verify updates cryptographically with Ed25519 signatures over HTTPS via `getmcprig.com/appcast.xml`.

- Check manually anytime from **MCP Rig → Check for Updates…**
- Configure automatic checks and downloads in **Settings → Updates** (`⌘,`).

---

## 2. Live Mac vs. Demo Workspace

By default, MCP Rig opens in your **Live Mac** workspace and performs a read-only scan of your installed AI clients.

- **Want to explore safely first?** Click the workspace switcher at the bottom-left of the sidebar (or press `⇧⌘M`) to switch to the **Demo Workspace**. Demo Workspace uses realistic sample configs in an isolated sandbox and never touches your real files or Keychain.
- **Done with demos?** Turn on **Hide Demo Workspace** in **Settings → General** (or via `⌘K`) to hide the switcher until you want it again.

---

## 3. Supported AI Clients (11)

MCP Rig auto-discovers and safely reads/writes configurations for 11 macOS AI clients, preserving unrelated keys, symlinks, JSONC comments, and `0600` file permissions:

| Client | Config Path | Format / Key |
| --- | --- | --- |
| **Claude Desktop** | `~/Library/Application Support/Claude/claude_desktop_config.json` | JSON (`mcpServers`) |
| **Claude Code** | `~/.claude.json` | JSON (`mcpServers`) |
| **Cursor** | `~/.cursor/mcp.json` | JSON (`mcpServers`) |
| **Windsurf** | `~/.codeium/windsurf/mcp_config.json` | JSON (`mcpServers`) |
| **VS Code** | `~/Library/Application Support/Code/User/mcp.json` | JSON (`servers`) |
| **Zed** | `~/.config/zed/settings.json` | JSON (`context_servers`) |
| **Antigravity** | `~/.gemini/antigravity/mcp_config.json` | JSON (`mcpServers`) |
| **Codex CLI** | `~/.codex/config.toml` | TOML (`mcp_servers`) |
| **Gemini CLI** | `~/.gemini/settings.json` | JSON (`mcpServers`) |
| **OpenCode** | `~/.config/opencode/opencode.json` | JSON (`mcp`) |
| **Raycast** | `~/.config/raycast/mcp-config.json` | JSON (`mcpServers`) |

> [!TIP]
> Every time MCP Rig writes a change to any client config, it first creates a timestamped `0600` backup under `~/.mcprig/backups` and writes atomically. You can roll back any change in one click from the **Backups** view.

---

## 4. Your First 3 Minutes in MCP Rig

1. **Check Overview & MCP Rig Doctor:** See how many clients and servers are active, your estimated context-window token footprint, and your 0–100 workstation health grade.
2. **Audit Secrets Vault:** Review any plaintext API keys, Bearer tokens, or database passwords flagged across your client configs and move `stdio` env secrets into macOS Keychain.
3. **Try Playground or Discover:** Connect directly to a local MCP server you're building, or browse verified servers in **Discover**.

Next: [Secrets Vault & macOS Keychain →](secrets-vault.md)
