# Discover, Profiles & Pruning

## Discover New MCP Servers

The **Discover** tab helps you find, evaluate, and install MCP servers without copy-pasting JSON by hand.

### Two Sources

1. **Verified Curated Catalog (Instant, Offline):** 26+ developer-favorite servers organized by category (*Dev & Code*, *Cloud & Infra*, *Databases*, *Design & Docs*, *Productivity*, *Web & Search*) — including GitHub, Playwright, PostgreSQL, Supabase, Cloudflare, AWS, Docker, Figma, Sentry, Notion, Stripe, Linear, Slack, Context7, Filesystem, and more.
2. **Official MCP Registry (Live Search):** Searches `registry.modelcontextprotocol.io` directly for official and community servers, clearly badged so you always know whether a server is **Verified Curated** or **Official Registry**.

### Superpowers in Discover

- **Installed-Client Badges:** Every card shows which clients already have that server installed (e.g., *Installed in Claude Code, Cursor*) so you avoid duplicates.
- **1-Click Try in Playground:** Connect to any discovered server in Playground to inspect its tools and token cost before adding it to any client.
- **1-Click Multi-Client Secure Install:** Install into one or multiple AI clients at once while storing required API keys directly in **macOS Keychain** instead of plaintext files.

---

## Server Profiles & Context-Window Budget

Every enabled MCP server sends all of its tool schemas into your AI model's context window on every turn. Having 15 servers enabled at once can burn **30,000–60,000+ tokens** before you even type a prompt.

**Profiles** let you group servers by workflow:

- *Spring & Java Dev* — GitHub, Postgres, Filesystem, Context7
- *Creator & Content* — Figma, Notion, DVaaS
- *Minimal / Deep Focus* — 1–2 essential servers only

### How to Use Profiles

1. Open **Profiles** in the sidebar and create a profile (or customize an existing one).
2. Choose which servers belong to that profile and click **Preview** to see the exact unified diff and context tokens saved before applying.
3. Switch profiles anytime from the **Profiles** view, the **`⌘K` Command Palette**, or the **MCP Rig Menu Bar extra** at the top of your Mac screen.

You can adjust your model context-window target (e.g., 128K, 200K, 1M) under **Settings → Proxy & MCP**.

---

## Pruning & Removing Unused Servers

Keeping old or forgotten MCP servers installed adds startup overhead, token bloat, and lingering credentials.

To remove a server cleanly:

1. Open **Clients & Servers** and select the server.
2. Click **Remove…** (trash button) in the inspector toolbar.
3. Choose whether to remove the server from **this client only** or **all clients** where it is configured, and optionally delete associated MCP Rig Keychain entries.
4. Review the preview and confirm — a backup is automatically saved first so you can always undo it in **Backups**.

Next: [Troubleshooting & Recovery →](troubleshooting.md)
