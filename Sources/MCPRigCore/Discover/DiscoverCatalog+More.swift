import Foundation

extension DiscoverCatalog {
    static func databaseServers() -> [DiscoverServerItem] {
        [
            DiscoverServerItem(
                id: "curated.postgres",
                serverName: "postgres-local",
                displayName: "PostgreSQL",
                publisher: "Model Context Protocol",
                summary: "Read-only schema inspection and safe SQL query execution against Postgres.",
                category: .databases,
                transport: .stdio(command: "npx", arguments: ["-y", "@modelcontextprotocol/server-postgres"]),
                envFields: [
                    DiscoverEnvField(
                        key: "DATABASE_URL",
                        label: "PostgreSQL Connection URL",
                        placeholder: "postgresql://user:pass@localhost:5432/mydb"
                    ),
                ],
                estimatedTokens: 2_800,
                docsURL: "https://github.com/modelcontextprotocol/servers",
                repoURL: "https://github.com/modelcontextprotocol/servers",
                tags: ["sql", "postgres", "schema"],
                sfSymbol: "cylinder.split.1x2"
            ),
            DiscoverServerItem(
                id: "curated.supabase",
                serverName: "supabase",
                displayName: "Supabase",
                publisher: "Supabase",
                summary: "Manage Postgres tables, migrations, edge functions, and RLS policies.",
                category: .databases,
                transport: .stdio(command: "npx", arguments: ["-y", "@supabase/mcp-server-supabase@latest"]),
                envFields: [
                    DiscoverEnvField(
                        key: "SUPABASE_ACCESS_TOKEN",
                        label: "Supabase Personal Access Token",
                        placeholder: "sbp_..."
                    ),
                ],
                estimatedTokens: 7_200,
                docsURL: "https://supabase.com/docs/guides/getting-started/mcp",
                repoURL: "https://github.com/supabase-community/supabase-mcp",
                tags: ["postgres", "auth", "storage", "baas"],
                sfSymbol: "bolt.shield"
            ),
            DiscoverServerItem(
                id: "curated.sqlite",
                serverName: "sqlite",
                displayName: "SQLite",
                publisher: "Model Context Protocol",
                summary: "Query local SQLite databases, inspect schemas, and generate analytical insights.",
                category: .databases,
                transport: .stdio(command: "uvx", arguments: ["mcp-server-sqlite", "--db-path", "~/data.db"]),
                estimatedTokens: 2_400,
                docsURL: "https://github.com/modelcontextprotocol/servers",
                repoURL: "https://github.com/modelcontextprotocol/servers",
                tags: ["sql", "local", "embedded"],
                sfSymbol: "tablecells"
            ),
            DiscoverServerItem(
                id: "curated.neon",
                serverName: "neon",
                displayName: "Neon Serverless Postgres",
                publisher: "Neon",
                summary: "Create database branches, run migrations, and tune Postgres queries on Neon.",
                category: .databases,
                transport: .http(url: "https://mcp.neon.tech/mcp"),
                estimatedTokens: 4_600,
                docsURL: "https://neon.tech/docs/ai/neon-mcp-server",
                repoURL: "https://github.com/neondatabase/mcp-server-neon",
                tags: ["postgres", "branching", "serverless"],
                sfSymbol: "externaldrive.connected.to.line.below"
            ),
        ]
    }

    static func designAndDocsServers() -> [DiscoverServerItem] {
        [
            DiscoverServerItem(
                id: "curated.figma",
                serverName: "figma",
                displayName: "Figma",
                publisher: "Figma",
                summary: "Read design tokens, component layouts, variables, and frames directly from Figma.",
                category: .designDocs,
                transport: .http(url: "https://mcp.figma.com/mcp"),
                estimatedTokens: 2_200,
                docsURL: "https://help.figma.com/hc/en-us/articles/32132100833559",
                tags: ["design", "ui", "tokens", "components"],
                sfSymbol: "paintbrush.pointed"
            ),
            DiscoverServerItem(
                id: "curated.notion",
                serverName: "notion",
                displayName: "Notion",
                publisher: "Notion",
                summary: "Search pages, read specs, update databases, and draft team documentation.",
                category: .designDocs,
                transport: .http(url: "https://mcp.notion.com/mcp"),
                estimatedTokens: 5_400,
                docsURL: "https://developers.notion.com/docs/mcp",
                tags: ["wiki", "notes", "docs", "specs"],
                sfSymbol: "doc.richtext"
            ),
            DiscoverServerItem(
                id: "curated.dvaas",
                serverName: "dvaas",
                displayName: "Dan Vega (DVaaS)",
                publisher: "Dan Vega",
                summary: "Search Dan Vega's articles, YouTube tutorials, Spring Boot guides, and newsletter archive.",
                category: .designDocs,
                transport: .http(url: "https://danvega.dev/mcp"),
                estimatedTokens: 1_900,
                docsURL: "https://danvega.dev",
                tags: ["spring", "java", "tutorials", "blog"],
                sfSymbol: "sparkles"
            ),
            DiscoverServerItem(
                id: "curated.sequential-thinking",
                serverName: "sequential-thinking",
                displayName: "Sequential Thinking",
                publisher: "Model Context Protocol",
                summary: "Structured step-by-step problem decomposition and branching reasoning tool.",
                category: .designDocs,
                transport: .stdio(
                    command: "npx",
                    arguments: ["-y", "@modelcontextprotocol/server-sequential-thinking"]
                ),
                estimatedTokens: 1_200,
                docsURL: "https://github.com/modelcontextprotocol/servers",
                repoURL: "https://github.com/modelcontextprotocol/servers",
                tags: ["reasoning", "planning", "architecture"],
                sfSymbol: "point.3.connected.trianglepath.dotted"
            ),
        ]
    }

    static func productivityServers() -> [DiscoverServerItem] {
        [
            DiscoverServerItem(
                id: "curated.stripe",
                serverName: "stripe",
                displayName: "Stripe",
                publisher: "Stripe",
                summary: "Inspect customers, invoices, subscriptions, products, and payment links.",
                category: .productivity,
                transport: .stdio(command: "npx", arguments: ["-y", "@stripe/mcp", "--tools=all"]),
                envFields: [
                    DiscoverEnvField(key: "STRIPE_API_KEY", label: "Stripe Restricted Key", placeholder: "rk_test_..."),
                ],
                estimatedTokens: 7_400,
                docsURL: "https://docs.stripe.com/mcp",
                repoURL: "https://github.com/stripe/agent-toolkit",
                tags: ["payments", "billing", "subscriptions"],
                sfSymbol: "creditcard"
            ),
            DiscoverServerItem(
                id: "curated.linear",
                serverName: "linear",
                displayName: "Linear",
                publisher: "Linear",
                summary: "Triage issues, query sprint cycles, update projects, and draft tickets.",
                category: .productivity,
                transport: .http(url: "https://mcp.linear.app/mcp"),
                estimatedTokens: 6_500,
                docsURL: "https://linear.app/docs/mcp",
                tags: ["issues", "roadmap", "sprints"],
                sfSymbol: "checklist"
            ),
            DiscoverServerItem(
                id: "curated.slack",
                serverName: "slack",
                displayName: "Slack",
                publisher: "Model Context Protocol",
                summary: "Read channels, search threads, and post updates to team Slack workspaces.",
                category: .productivity,
                transport: .stdio(command: "npx", arguments: ["-y", "@modelcontextprotocol/server-slack"]),
                envFields: [
                    DiscoverEnvField(key: "SLACK_BOT_TOKEN", label: "Slack Bot Token", placeholder: "xoxb-..."),
                    DiscoverEnvField(key: "SLACK_TEAM_ID", label: "Team ID", placeholder: "T01234567", isSecret: false),
                ],
                estimatedTokens: 4_200,
                docsURL: "https://github.com/modelcontextprotocol/servers",
                repoURL: "https://github.com/modelcontextprotocol/servers",
                tags: ["chat", "messaging", "team"],
                sfSymbol: "bubble.left.and.bubble.right"
            ),
            DiscoverServerItem(
                id: "curated.memory",
                serverName: "memory",
                displayName: "Knowledge Graph Memory",
                publisher: "Model Context Protocol",
                summary: "Persistent local entity-relation memory graph shared across coding sessions.",
                category: .productivity,
                transport: .stdio(command: "npx", arguments: ["-y", "@modelcontextprotocol/server-memory"]),
                estimatedTokens: 2_300,
                docsURL: "https://github.com/modelcontextprotocol/servers",
                repoURL: "https://github.com/modelcontextprotocol/servers",
                tags: ["memory", "knowledge-graph", "local"],
                sfSymbol: "brain.head.profile"
            ),
        ]
    }

    static func webAndSearchServers() -> [DiscoverServerItem] {
        [
            DiscoverServerItem(
                id: "curated.brave-search",
                serverName: "brave-search",
                displayName: "Brave Search",
                publisher: "Brave",
                summary: "Fast web and local search results powered by the Brave Search API.",
                category: .webSearch,
                transport: .stdio(command: "npx", arguments: ["-y", "@modelcontextprotocol/server-brave-search"]),
                envFields: [
                    DiscoverEnvField(key: "BRAVE_API_KEY", label: "Brave API Key", placeholder: "BSA..."),
                ],
                estimatedTokens: 1_900,
                docsURL: "https://brave.com/search/api/",
                repoURL: "https://github.com/modelcontextprotocol/servers",
                tags: ["search", "web", "research"],
                sfSymbol: "magnifyingglass.circle"
            ),
            DiscoverServerItem(
                id: "curated.fetch",
                serverName: "fetch",
                displayName: "Web Fetch",
                publisher: "Model Context Protocol",
                summary: "Fetch web pages and convert HTML into clean Markdown for LLM context.",
                category: .webSearch,
                transport: .stdio(command: "uvx", arguments: ["mcp-server-fetch"]),
                estimatedTokens: 1_400,
                docsURL: "https://github.com/modelcontextprotocol/servers",
                repoURL: "https://github.com/modelcontextprotocol/servers",
                tags: ["http", "markdown", "web"],
                sfSymbol: "arrow.down.doc"
            ),
            DiscoverServerItem(
                id: "curated.firecrawl",
                serverName: "firecrawl",
                displayName: "Firecrawl",
                publisher: "Firecrawl",
                summary: "Crawl JS-rendered sites, extract structured schemas, and map documentation trees.",
                category: .webSearch,
                transport: .stdio(command: "npx", arguments: ["-y", "firecrawl-mcp"]),
                envFields: [
                    DiscoverEnvField(key: "FIRECRAWL_API_KEY", label: "Firecrawl API Key", placeholder: "fc-..."),
                ],
                estimatedTokens: 4_500,
                docsURL: "https://docs.firecrawl.dev/mcp-server",
                repoURL: "https://github.com/mendableai/firecrawl-mcp-server",
                tags: ["scraping", "crawl", "extraction"],
                sfSymbol: "flame"
            ),
        ]
    }
}
