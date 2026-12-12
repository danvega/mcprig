# Security Policy

MCP Rig handles sensitive developer credentials, AI client configuration files, and local MCP server processes. We take security issues seriously and appreciate responsible disclosure.

## Supported Versions

| Version | Supported |
| ------- | --------- |
| `1.x` (latest release) | Yes |
| `< 1.0` | No |

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues or discussions.**

Instead, please use GitHub's private vulnerability reporting:

- **Preferred:** Open a private report at [GitHub Security Advisories](https://github.com/danvega/mcprig/security/advisories/new)

Include as much detail as possible:

- MCP Rig version and macOS version
- Affected component (e.g., `mcprig-proxy`, Keychain secret migration, config writer, OAuth PKCE debugger, Sparkle updater)
- Steps to reproduce or proof-of-concept
- Potential impact

We aim to acknowledge reports within 48 hours and coordinate a fix and release promptly.

## Security Architecture Highlights

- **100% Local-First:** Zero cloud accounts, zero telemetry, zero remote storage of your configs or tokens.
- **macOS Keychain Injection:** Migrated secrets are stored in your local macOS Keychain and injected strictly into child process memory at launch via `mcprig-proxy` — never written back to client JSON/TOML files or traffic logs.
- **Symlink-Safe Atomic Writes:** Every client config write preserves permissions (`0600`), creates a timestamped backup first, and scrubs plaintext values from backups when migrating secrets.
- **Signed & Notarized Releases:** Official `.dmg` releases are Developer ID signed, Apple-notarized, and verified via Sparkle 2 Ed25519 signatures over HTTPS.
