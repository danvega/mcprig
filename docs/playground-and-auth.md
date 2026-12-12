# Playground & Auth Debugging

**Playground** (`⇧⌘I`) lets you connect directly to any local or remote MCP server — without installing it into Claude, Cursor, or another AI client first.

It works with both:

- **`stdio` servers:** Local JARs (`java -jar ...`), Node/TypeScript scripts (`npx`, `node`), Python (`uvx`, `python3`), Docker containers, or compiled native binaries.
- **Streamable HTTP servers:** Local endpoints (e.g., Spring AI on `http://localhost:8080/mcp`) and remote hosted MCP endpoints (`https://...`).

---

## Connecting & Testing

1. Choose **stdio** or **HTTP** at the top of Playground, or pick a saved/installed server from the quick-pick dropdown.
2. Click **Connect**. MCP Rig runs the MCP `initialize` handshake and fetches the server's capabilities, tools, resources, and prompts.
3. Browse the tabs:
   - **Tools:** Inspect every tool's input JSON Schema and estimated token footprint. Fill arguments with the auto-generated **Form** or switch to **Raw JSON**, then click **Run Tool**.
   - **Resources:** Browse and read advertised MCP resources.
   - **Prompts:** Inspect and execute MCP prompt templates.
   - **Console:** View every raw JSON-RPC 2.0 request and response frame (with automatic secret redaction), plus latency timings.

> [!TIP]
> **Text too small in Console or JSON views?** Press `⌘+` to zoom in, `⌘-` to zoom out, or `⌘0` to reset to `12pt` — or use the inline `− 12pt +` zoom controls. Your preference is saved across restarts.

---

## Authentication Modes (HTTP)

Click **Auth** in the Playground toolbar to configure authentication for HTTP MCP servers:

| Mode | When to use |
| --- | --- |
| **None** | Open local development endpoints (`http://localhost:8080/mcp`). |
| **Bearer Token** | Static bearer token sent via `Authorization: Bearer <token>`. |
| **API Key** | Custom header (e.g., `X-API-Key`) or query parameter. |
| **Basic Auth** | Username + password sent via RFC 7617 `Authorization: Basic ...`. |
| **OAuth 2.1 + PKCE (S256)** | Full interactive browser sign-in flow with RFC 9728 Protected Resource Metadata discovery, RFC 8414 Authorization Server Metadata, RFC 7591 Dynamic Client Registration (or manual Client ID), loopback callback, and automatic token refresh. |
| **OAuth 2.1 Client Credentials (M2M)** | Machine-to-machine `client_credentials` token exchange using Client ID + Client Secret. |

### OAuth 2.1 Debugger & JWT `aud` Linter

When testing OAuth 2.1 servers, Playground includes a live **OAuth Debugger** that shows:

- Discovered `WWW-Authenticate` challenge and RFC 9728 / RFC 8414 metadata documents
- Decoded JWT claims (redacted safely) with automatic **RFC 8707 `aud` (Audience) mismatch warnings** when a token's audience doesn't match the MCP resource URI
- Exact token endpoint request/response diagnostics

### Testing All Auth Modes Locally (Built-in Sandbox)

If you want to try every Playground auth mode without setting up external OAuth providers, run the zero-dependency sandbox included in the repository:

```bash
python3 scripts/auth-sandbox-server.py
```

It starts 6 loopback MCP endpoints on `http://127.0.0.1:8787` (`/mcp/bearer`, `/mcp/apikey`, `/mcp/basic`, `/mcp/oauth-pkce`, `/mcp/oauth-m2m`, `/mcp/oauth-bad-aud`).

---

## Diagnostics & Quality Tools

- **Protocol & Schema Audit (0–100):** Scores your server's tool schemas, descriptions, required fields, and MCP spec compliance with actionable recommendations.
- **`stdout` Corruption Detector:** Flags non-JSON-RPC log lines printed to `stdout` by `stdio` servers (one of the most common reasons MCP servers fail silently in AI clients).
- **Saved Smoke Tests (`Run All`):** Save tool calls with expected inputs into a repeatable test suite for any server and re-run them in one click after code changes.
- **Reconnect Schema Diff:** Reconnect after rebuilding a server and immediately see added, removed, or modified tools and token count deltas.
- **Install to Client…:** Once a server behaves the way you want, install it straight into any of your 11 AI clients from Playground.

Next: [Discover, Profiles & Pruning →](profiles-and-discover.md)
