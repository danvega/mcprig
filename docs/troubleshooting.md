# Troubleshooting & Recovery

## Common Issues

### Playground says "Server doesn't appear to be running" (HTTP)

- Confirm your local HTTP MCP server is started and listening on the exact port and path (for example, `http://localhost:8080/mcp`).
- Check if the server uses `/mcp` vs. `/sse` or requires a trailing slash.
- If the server requires authentication, click **Auth** in Playground and configure Bearer Token, API Key, Basic Auth, or OAuth 2.1.

### `stdio` server fails to start ("command not found" for `npx`, `uvx`, `node`, `java`, etc.)

macOS GUI apps inherit a minimal system `PATH` rather than your interactive shell profile (`~/.zshrc`).

- MCP Rig automatically checks common developer paths (`/opt/homebrew/bin`, `/usr/local/bin`, `~/.sdkman/candidates/java/current/bin`, `~/.nvm/...`, `~/.local/bin`), and **MCP Rig Doctor** flags any command missing from trusted `PATH`.
- **Fix:** Use the full absolute path to the executable (find it with `which npx`, `which uvx`, or `which java` in Terminal) in **Clients & Servers → Edit Server**.

### `stdio` server connects then immediately errors (`stdout` corruption)

The MCP `stdio` transport reserves `stdout` strictly for JSON-RPC 2.0 messages. If a server prints startup banners or logs (`console.log(...)`, `System.out.println(...)`, Spring Boot ASCII banner) to `stdout`, clients fail to parse the stream.

- **Fix:** Redirect all server logging to `stderr` (for Spring Boot, set `spring.main.banner-mode=off` and `logging.pattern.console=` or log to a file). Playground's **stdout Corruption Detector** shows the exact offending lines.

### macOS Keychain prompts repeatedly for access

- When migrating or resolving a `keychain://` secret for the first time, click **Always Allow** in the macOS Keychain dialog for `mcprig-proxy` so future server launches are seamless.
- If you reinstalled an ad-hoc development build, macOS treats the new binary signature as distinct and will prompt once again. Official signed releases from GitHub Releases maintain a consistent Developer ID signature across updates.

### Client config flagged as "Invalid JSON" or "Contains JSONC comments"

- MCP Rig refuses to overwrite a corrupted JSON file so it never destroys your settings.
- Fix the syntax error (trailing comma, missing brace) using **View Config** or restore the last known-good version from **Backups**.

### Sparkle "Check for Updates…" is disabled

- Automatic updates are active on signed release `.app` bundles downloaded from [GitHub Releases](https://github.com/danvega/mcprig/releases).
- Local `swift build` or unsigned Xcode debug builds intentionally disable Sparkle checks (explained in **Settings → Updates**).

---

## Restoring Automatic Backups

Every time MCP Rig edits any client config, it writes a timestamped `0600` backup to `~/.mcprig/backups` first.

1. Open **Backups** in the sidebar.
2. Select a backup snapshot to inspect the exact diff against your current config.
3. Click **Restore Backup** to roll back immediately.

---

## CLI Diagnostics (`mcprig-proxy`)

You can run MCP Rig's diagnostics directly from Terminal (great for attaching redacted output to a bug report):

```bash
# Run MCP Rig Doctor (0–100 health score & findings in JSON)
"/Applications/MCP Rig.app/Contents/MacOS/mcprig-proxy" doctor --home "$HOME"

# Audit discovered clients and masked secret findings
"/Applications/MCP Rig.app/Contents/MacOS/mcprig-proxy" audit --home "$HOME"

# Probe a stdio MCP server directly
"/Applications/MCP Rig.app/Contents/MacOS/mcprig-proxy" probe --server my-server -- npx -y @modelcontextprotocol/server-filesystem /tmp
```

---

## Still Stuck? Get Help or Report a Bug

- **Ask a question or search past threads:** [GitHub Discussions](https://github.com/danvega/mcprig/discussions)
- **Report a bug:** Open **Help → Report a Bug…** inside MCP Rig (auto-fills your app and macOS versions) or use the [Bug Report form](https://github.com/danvega/mcprig/issues/new?template=bug_report.yml).
- **Important:** Never paste raw API keys, Bearer tokens, or passwords into GitHub Issues or Discussions.
