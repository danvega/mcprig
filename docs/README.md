# MCP Rig Documentation

Welcome to the **MCP Rig** user guide — everything you need to install, secure, manage, and debug Model Context Protocol (MCP) servers on macOS.

## User Guides

| Guide | What you'll learn |
| --- | --- |
| **[Getting Started](getting-started.md)** | Install the `.dmg`, understand Live Mac vs. Demo Workspace, supported AI clients & config file paths, and automatic Sparkle updates. |
| **[Secrets Vault & macOS Keychain](secrets-vault.md)** | Find plaintext API keys hiding in AI dotfiles, preview exact diffs, move secrets into macOS Keychain, and understand `mcprig-proxy`. |
| **[Playground & Auth Debugging](playground-and-auth.md)** | Test local & remote `stdio` and Streamable HTTP servers, debug OAuth 2.1 + PKCE, run Protocol Audits, and save smoke tests. |
| **[Discover, Profiles & Pruning](profiles-and-discover.md)** | Install verified servers across multiple clients, reclaim context-window tokens with Profiles, and safely remove unused servers. |
| **[Troubleshooting & Recovery](troubleshooting.md)** | Fix common server connection/PATH issues, restore 1-click automatic Backups, and run `mcprig-proxy` CLI diagnostics. |

---

## Keyboard Shortcuts

| Shortcut | Action |
| --- | --- |
| `⌘K` | Open Command Palette (jump to any server, profile, section, or help link) |
| `⌘N` | Add New MCP Server |
| `⌘E` | Edit Selected Server |
| `⌘R` | Rescan All 11 AI Client Configs |
| `⌘1` – `⌘9` | Switch Sidebar Sections |
| `⇧⌘I` | Open Playground |
| `⇧⌘M` | Toggle Live Mac / Demo Workspace |
| `⌘+` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Reset Console, JSON, Traffic & Diff Text Size |
| `⌘,` | Open Settings |

---

## Feedback, Questions & Support

MCP Rig is free and open source for individual developers under the [GNU AGPLv3](../LICENSE).

- **Questions, ideas, or general feedback:** [GitHub Discussions](https://github.com/danvega/mcprig/discussions)
- **Found a bug?** [Report a Bug](https://github.com/danvega/mcprig/issues/new?template=bug_report.yml) *(or choose **Help → Report a Bug…** in MCP Rig to auto-fill your app and macOS version)*
- **Want a new feature or client adapter?** [Request a Feature](https://github.com/danvega/mcprig/issues/new?template=feature_request.yml)
- **Security vulnerability?** Report privately via [GitHub Security Advisories](https://github.com/danvega/mcprig/security/advisories/new) — see [SECURITY.md](../SECURITY.md)
