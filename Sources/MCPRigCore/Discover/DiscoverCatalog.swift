import Foundation

/// Curated, verified offline catalog of gold-standard developer MCP servers across 6 categories.
public enum DiscoverCatalog {
    public static func allCurated(proxyBinaryPath: String) -> [DiscoverServerItem] {
        coreDevServers(proxyBinaryPath: proxyBinaryPath)
            + extraDevServers()
            + cloudAndInfraServers()
            + databaseServers()
            + designAndDocsServers()
            + productivityServers()
            + webAndSearchServers()
    }

    private static func coreDevServers(proxyBinaryPath: String) -> [DiscoverServerItem] {
        [
            DiscoverServerItem(
                id: "curated.github",
                serverName: "github",
                displayName: "GitHub",
                publisher: "Model Context Protocol",
                summary: "Search repositories, inspect PRs, manage issues, and review diffs.",
                category: .devCode,
                transport: .stdio(command: "npx", arguments: ["-y", "@modelcontextprotocol/server-github"]),
                envFields: [
                    DiscoverEnvField(
                        key: "GITHUB_PERSONAL_ACCESS_TOKEN",
                        label: "GitHub Personal Access Token",
                        placeholder: "ghp_..."
                    ),
                ],
                estimatedTokens: 14_200,
                docsURL: "https://github.com/modelcontextprotocol/servers",
                repoURL: "https://github.com/modelcontextprotocol/servers",
                tags: ["git", "prs", "issues", "code"],
                sfSymbol: "chevron.left.forwardslash.chevron.right"
            ),
            DiscoverServerItem(
                id: "curated.playwright",
                serverName: "playwright",
                displayName: "Playwright",
                publisher: "Microsoft",
                summary: "Browser automation, visual screenshots, and accessibility tree testing.",
                category: .devCode,
                transport: .stdio(command: "npx", arguments: ["-y", "@playwright/mcp@latest"]),
                estimatedTokens: 9_800,
                docsURL: "https://github.com/microsoft/playwright-mcp",
                repoURL: "https://github.com/microsoft/playwright-mcp",
                tags: ["browser", "testing", "qa", "screenshots"],
                sfSymbol: "macwindow"
            ),
            DiscoverServerItem(
                id: "curated.mcprig",
                serverName: "mcprig",
                displayName: "MCP Rig Built-in",
                publisher: "MCP Rig",
                summary: "Audit clients, masked secret status, Doctor score, and token footprints from any AI chat.",
                category: .devCode,
                transport: .stdio(command: proxyBinaryPath, arguments: ["mcp"]),
                estimatedTokens: 1_800,
                docsURL: "https://getmcprig.com",
                repoURL: "https://github.com/danvega/mcprig",
                tags: ["audit", "diagnostics", "keychain", "tokens"],
                sfSymbol: "switch.2"
            ),
        ]
    }

    private static func extraDevServers() -> [DiscoverServerItem] {
        [
            DiscoverServerItem(
                id: "curated.sentry",
                serverName: "sentry",
                displayName: "Sentry",
                publisher: "Sentry",
                summary: "Query production exceptions, stack traces, releases, and root-cause context.",
                category: .devCode,
                transport: .http(url: "https://mcp.sentry.dev/mcp"),
                estimatedTokens: 4_800,
                docsURL: "https://docs.sentry.io/product/sentry-mcp/",
                repoURL: "https://github.com/getsentry/sentry-mcp",
                tags: ["errors", "monitoring", "logs", "debugging"],
                sfSymbol: "ant"
            ),
            DiscoverServerItem(
                id: "curated.context7",
                serverName: "context7",
                displayName: "Context7",
                publisher: "Upstash",
                summary: "Pull up-to-date library docs and version-accurate API references directly into prompts.",
                category: .devCode,
                transport: .stdio(command: "npx", arguments: ["-y", "@upstash/context7-mcp@latest"]),
                estimatedTokens: 2_100,
                docsURL: "https://context7.com",
                repoURL: "https://github.com/upstash/context7",
                tags: ["docs", "libraries", "sdk", "reference"],
                sfSymbol: "book.closed"
            ),
            DiscoverServerItem(
                id: "curated.filesystem",
                serverName: "filesystem",
                displayName: "Filesystem",
                publisher: "Model Context Protocol",
                summary: "Scoped local directory read/write and file tree inspection.",
                category: .devCode,
                transport: .stdio(
                    command: "npx",
                    arguments: ["-y", "@modelcontextprotocol/server-filesystem", "~/Projects"]
                ),
                estimatedTokens: 3_400,
                docsURL: "https://github.com/modelcontextprotocol/servers",
                repoURL: "https://github.com/modelcontextprotocol/servers",
                tags: ["files", "local", "workspace"],
                sfSymbol: "folder"
            ),
        ]
    }

    private static func cloudAndInfraServers() -> [DiscoverServerItem] {
        [
            DiscoverServerItem(
                id: "curated.cloudflare",
                serverName: "cloudflare",
                displayName: "Cloudflare",
                publisher: "Cloudflare",
                summary: "Manage Workers, KV, D1, R2, DNS zones, and edge observability over remote MCP.",
                category: .cloudInfra,
                transport: .http(url: "https://mcp.cloudflare.com/mcp"),
                estimatedTokens: 6_400,
                docsURL: "https://developers.cloudflare.com/agents/model-context-protocol/",
                repoURL: "https://github.com/cloudflare/mcp-server-cloudflare",
                tags: ["workers", "dns", "edge", "r2"],
                sfSymbol: "cloud.bolt"
            ),
            DiscoverServerItem(
                id: "curated.aws",
                serverName: "aws-mcp",
                displayName: "AWS MCP",
                publisher: "Amazon Web Services",
                summary: "Query AWS documentation, IAM, CloudFormation, and account operations via AWS MCP proxy.",
                category: .cloudInfra,
                transport: .stdio(
                    command: "uvx",
                    arguments: ["mcp-proxy-for-aws@latest", "https://aws-mcp.us-east-1.api.aws/mcp"]
                ),
                estimatedTokens: 2_200,
                docsURL: "https://awslabs.github.io/mcp/",
                repoURL: "https://github.com/awslabs/mcp",
                tags: ["aws", "cloud", "iam", "cdk"],
                sfSymbol: "server.rack"
            ),
            DiscoverServerItem(
                id: "curated.docker",
                serverName: "docker",
                displayName: "Docker",
                publisher: "Docker",
                summary: "Inspect running containers, compose stacks, images, and container logs locally.",
                category: .cloudInfra,
                transport: .stdio(command: "uvx", arguments: ["docker-mcp"]),
                estimatedTokens: 3_600,
                docsURL: "https://docs.docker.com/ai/mcp-catalog-and-toolkit/",
                repoURL: "https://github.com/docker/mcp-servers",
                tags: ["containers", "compose", "devops"],
                sfSymbol: "shippingbox"
            ),
            DiscoverServerItem(
                id: "curated.vercel",
                serverName: "vercel",
                displayName: "Vercel",
                publisher: "Vercel",
                summary: "Inspect deployments, build logs, domains, and environment variables on Vercel.",
                category: .cloudInfra,
                transport: .http(url: "https://mcp.vercel.com"),
                estimatedTokens: 4_100,
                docsURL: "https://vercel.com/docs/mcp/vercel-mcp",
                tags: ["hosting", "nextjs", "deployments"],
                sfSymbol: "triangle"
            ),
            DiscoverServerItem(
                id: "curated.kubernetes",
                serverName: "kubernetes",
                displayName: "Kubernetes",
                publisher: "Community",
                summary: "Read cluster pods, logs, deployments, and events using your local kubeconfig.",
                category: .cloudInfra,
                transport: .stdio(command: "npx", arguments: ["-y", "mcp-server-kubernetes"]),
                estimatedTokens: 5_200,
                docsURL: "https://github.com/Flux159/mcp-server-kubernetes",
                repoURL: "https://github.com/Flux159/mcp-server-kubernetes",
                tags: ["k8s", "clusters", "pods", "infra"],
                sfSymbol: "helm"
            ),
        ]
    }
}
