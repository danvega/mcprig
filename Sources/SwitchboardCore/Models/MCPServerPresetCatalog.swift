import Foundation

/// Pre-configured popular MCP server templates for 1-click setup inside Add Server (`⌘N`).
public struct MCPServerPreset: Sendable, Identifiable, Equatable {
    public let id: String
    public let displayName: String
    public let serverName: String
    public let summary: String
    public let isHTTP: Bool
    public let command: String
    public let arguments: [String]
    public let endpointURL: String
    public let recommendedKeychainEnvKeys: [String]

    public init(
        id: String,
        displayName: String,
        serverName: String,
        summary: String,
        isHTTP: Bool = false,
        command: String = "",
        arguments: [String] = [],
        endpointURL: String = "",
        recommendedKeychainEnvKeys: [String] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.serverName = serverName
        self.summary = summary
        self.isHTTP = isHTTP
        self.command = command
        self.arguments = arguments
        self.endpointURL = endpointURL
        self.recommendedKeychainEnvKeys = recommendedKeychainEnvKeys
    }
}

public enum MCPServerPresetCatalog {
    public static func allPresets(proxyBinaryPath: String) -> [MCPServerPreset] {
        [
            MCPServerPreset(
                id: "github",
                displayName: "GitHub",
                serverName: "github",
                summary: "Issues, PRs, code search, and repository workflows.",
                command: "npx",
                arguments: ["-y", "@modelcontextprotocol/server-github"],
                recommendedKeychainEnvKeys: ["GITHUB_PERSONAL_ACCESS_TOKEN"]
            ),
            MCPServerPreset(
                id: "filesystem",
                displayName: "Filesystem",
                serverName: "filesystem",
                summary: "Scoped local directory read/write access.",
                command: "npx",
                arguments: ["-y", "@modelcontextprotocol/server-filesystem", "~/Projects"]
            ),
            MCPServerPreset(
                id: "postgres",
                displayName: "PostgreSQL",
                serverName: "postgres-local",
                summary: "Read-only schema inspection and SQL queries.",
                command: "npx",
                arguments: ["-y", "@modelcontextprotocol/server-postgres"],
                recommendedKeychainEnvKeys: ["DATABASE_URL"]
            ),
            MCPServerPreset(
                id: "playwright",
                displayName: "Playwright",
                serverName: "playwright",
                summary: "Headless browser automation and UI testing.",
                command: "npx",
                arguments: ["-y", "@playwright/mcp@latest"]
            ),
            MCPServerPreset(
                id: "stripe",
                displayName: "Stripe",
                serverName: "stripe",
                summary: "Customers, invoices, products, and payment links.",
                command: "npx",
                arguments: ["-y", "@stripe/mcp", "--tools=all"],
                recommendedKeychainEnvKeys: ["STRIPE_API_KEY"]
            ),
            MCPServerPreset(
                id: "linear",
                displayName: "Linear",
                serverName: "linear",
                summary: "Issues, cycles, projects, and triage.",
                command: "npx",
                arguments: ["-y", "mcp-remote", "https://mcp.linear.app/sse"],
                recommendedKeychainEnvKeys: ["LINEAR_API_KEY"]
            ),
            MCPServerPreset(
                id: "dvaas",
                displayName: "Dan Vega (DVaaS)",
                serverName: "dvaas",
                summary: "Dan Vega's content library over remote HTTP MCP.",
                isHTTP: true,
                endpointURL: "https://danvega.dev/mcp"
            ),
            MCPServerPreset(
                id: "switchboard",
                displayName: "Switchboard Built-in MCP",
                serverName: "switchboard",
                summary: "Query clients, masked secret audits, Doctor score & token budgets.",
                command: proxyBinaryPath,
                arguments: ["mcp"]
            ),
        ]
    }
}
