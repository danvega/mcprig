# Secrets Vault & macOS Keychain

Most AI clients store MCP server credentials as **plaintext values** inside hidden config files like `~/.claude.json`, `~/.cursor/mcp.json`, or `~/.codex/config.toml`.

## Why Plaintext MCP Secrets Are Risky

- **Readable by any local script:** Any `npm`/`pip` postinstall hook or untrusted CLI tool running under your user account can silently read AI config files.
- **Accidental leaks:** Raw tokens easily slip into dotfiles Git repos, Time Machine backups, support logs, or screen-shares.
- **Broad blast radius:** Long-lived API keys and Bearer tokens typically work without interactive prompts.

---

## What Secrets Vault Detects

MCP Rig automatically scans every discovered client configuration for:

- Sensitive environment variable keys (e.g., `*_API_KEY`, `*_TOKEN`, `*_SECRET`, `*_PASSWORD`, `GITHUB_PERSONAL_ACCESS_TOKEN`, `STRIPE_API_KEY`, `LINEAR_API_KEY`)
- Known token prefixes (GitHub `ghp_`/`github_pat_`, Stripe `sk_`, OpenAI/Anthropic `sk-`, Slack `xox*`, Bearer tokens, JWTs, etc.)
- Plaintext passwords embedded inside database connection URLs (e.g., `DATABASE_URL=postgres://user:password@host/db`)
- Plaintext HTTP `Authorization` / `X-API-Key` headers on remote HTTP servers
- Sensitive values passed directly in CLI arguments

---

## Moving `stdio` Secrets into macOS Keychain

For any `stdio` MCP server with exposed environment variables:

1. Open **Secrets Vault** in the sidebar.
2. Click **Preview & Move** on a single secret, or **Preview Migration** at the top right to migrate multiple exposed secrets at once.
3. Review the **redacted unified diff** showing the exact JSON/TOML changes before anything is written.
4. Confirm the migration.

### What Happens Under the Hood

1. **Stored in macOS Keychain:** The raw secret is saved securely to your local macOS Keychain under service `com.danvega.mcprig`.
2. **Config Replaced with Reference:** Your client config's plaintext value is replaced with a safe placeholder reference such as:
   ```text
   keychain://mcprig/github/GITHUB_PERSONAL_ACCESS_TOKEN
   ```
3. **Wrapped with `mcprig-proxy`:** The server launch command is wrapped with MCP Rig's bundled `mcprig-proxy` binary:
   ```text
   /Applications/MCP Rig.app/Contents/MacOS/mcprig-proxy --server github -- npx -y @modelcontextprotocol/server-github
   ```
4. **Injected Strictly in Memory:** When Claude Desktop, Cursor, or another client starts the server, `mcprig-proxy` reads the secret from macOS Keychain and injects it directly into the child process environment in memory — never writing it back to disk or traffic logs.
5. **Backups Scrubbed:** MCP Rig automatically creates a backup before editing and scrubs raw secret values from backup copies so the plaintext credential does not linger on disk.

---

## Plaintext HTTP Headers (`Authorization`, `X-API-Key`)

Remote HTTP MCP servers are contacted directly by the AI client (not launched via `stdio`), so `mcprig-proxy` cannot intercept their HTTP headers automatically.

When Secrets Vault detects a plaintext HTTP header:

- Use **Edit Server** or **View Config** to switch the server to **OAuth 2.1** (if supported by the server), use client-supported environment variable interpolation, or rotate/remove the server if you no longer use it.

---

## Rolling Back or Unwrapping a Server

- **Unwrap Proxy:** Select any server in **Clients & Servers** and click **Unwrap Proxy** to remove the `mcprig-proxy` wrapper.
- **Restore Backup:** Open **Backups** in the sidebar to inspect unified diffs and restore any previous client config snapshot in one click.

Next: [Playground & Auth Debugging →](playground-and-auth.md)
