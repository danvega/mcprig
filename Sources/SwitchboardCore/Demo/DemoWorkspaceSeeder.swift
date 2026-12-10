import Foundation

/// Seeds an isolated, safe Demo Workspace so users can explore every Switchboard feature
/// (multi-client configs, plaintext secret migration, profiles, live traffic, backups)
/// without touching any real macOS configuration files.
public enum DemoWorkspaceSeeder {
    public struct SeededWorkspace: Sendable {
        public let homeDirectory: URL
        public let storageRoot: URL
        public let secretStore: InMemorySecretStore
    }

    public static func seed(at rootURL: URL) async throws -> SeededWorkspace {
        let fm = FileManager.default
        let home = rootURL.appendingPathComponent("demo-home", isDirectory: true)
        let storage = rootURL.appendingPathComponent("demo-storage", isDirectory: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        try fm.createDirectory(at: storage, withIntermediateDirectories: true)

        let registry = ClientConfigRegistry(homeDirectory: home)
        let secretStore = InMemorySecretStore(initial: [
            "clearing/CLEARING_LOCAL_KEY": "demo_clearing_keychain_secret_001",
            "dvaas/DVAAS_API_TOKEN": "demo_dvaas_keychain_secret_002",
        ])

        try writeClaudeDesktopConfig(to: registry.configURL(for: .claudeDesktop))
        try writeClaudeCodeConfig(to: registry.configURL(for: .claudeCode))
        try writeCursorConfig(to: registry.configURL(for: .cursor))
        try writeVSCodeConfig(to: registry.configURL(for: .vsCode))
        try writeZedConfig(to: registry.configURL(for: .zed))
        try await seedDemoProfiles(storageRoot: storage, registry: registry)
        try await seedDemoTraffic(storageRoot: storage)

        return SeededWorkspace(homeDirectory: home, storageRoot: storage, secretStore: secretStore)
    }

    private static func writeClaudeDesktopConfig(to url: URL) throws {
        let config: [String: Any] = [
            "mcpServers": [
                "github": [
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-github"],
                    "env": ["GITHUB_PERSONAL_ACCESS_TOKEN": "demo_plaintext_github_token_987654"],
                ],
                "clearing": [
                    "command": "/usr/local/bin/switchboard-proxy",
                    "args": ["--server", "clearing", "--", "/Applications/Clearing.app/Contents/MacOS/clearing-mcp"],
                    "env": ["CLEARING_LOCAL_KEY": "keychain://switchboard/clearing/CLEARING_LOCAL_KEY"],
                ],
                "wrap": [
                    "command": "/Applications/Wrap.app/Contents/MacOS/wrap-mcp",
                    "args": ["--studio"],
                ],
                "dvaas": [
                    "url": "https://danvega.dev/mcp",
                    "headers": ["Authorization": "keychain://switchboard/dvaas/DVAAS_API_TOKEN"],
                ],
                "playwright": [
                    "command": "npx",
                    "args": ["-y", "@playwright/mcp@latest"],
                ],
            ],
        ]
        try writeJSON(config, to: url)
    }

    private static func writeClaudeCodeConfig(to url: URL) throws {
        let config: [String: Any] = [
            "numStartups": 142,
            "theme": "dark",
            "mcpServers": [
                "github": [
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-github"],
                    "env": ["GITHUB_PERSONAL_ACCESS_TOKEN": "demo_plaintext_github_token_987654"],
                ],
                "postgres-local": [
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-postgres"],
                    "env": ["DATABASE_URL": "postgres://dev:local_dev_password_123@localhost:5432/vegacon"],
                ],
                "stripe": [
                    "command": "npx",
                    "args": ["-y", "@stripe/mcp", "--tools=all"],
                    "env": ["STRIPE_API_KEY": "demo_stripe_restricted_key_abc123456"],
                ],
                "filesystem": [
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-filesystem", "/Users/vega/Projects"],
                ],
            ],
        ]
        try writeJSON(config, to: url)
    }

    private static func writeCursorConfig(to url: URL) throws {
        let config: [String: Any] = [
            "mcpServers": [
                "github": [
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-github"],
                    "env": ["GITHUB_PERSONAL_ACCESS_TOKEN": "demo_plaintext_github_token_987654"],
                ],
                "linear": [
                    "command": "npx",
                    "args": ["-y", "mcp-remote", "https://mcp.linear.app/sse"],
                    "env": ["LINEAR_API_KEY": "demo_linear_secret_token_xyz7890"],
                ],
                "playwright": [
                    "command": "npx",
                    "args": ["-y", "@playwright/mcp@latest"],
                ],
            ],
        ]
        try writeJSON(config, to: url)
    }

    private static func writeVSCodeConfig(to url: URL) throws {
        let config: [String: Any] = [
            "servers": [
                "postgres-local": [
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-postgres"],
                    "env": ["DATABASE_URL": "postgres://dev:local_dev_password_123@localhost:5432/vegacon"],
                ],
                "filesystem": [
                    "command": "npx",
                    "args": ["-y", "@modelcontextprotocol/server-filesystem", "/Users/vega/Projects"],
                ],
            ],
        ]
        try writeJSON(config, to: url)
    }

    private static func writeZedConfig(to url: URL) throws {
        let config: [String: Any] = [
            "theme": "Kiln Warm Dark",
            "buffer_font_size": 14,
            "context_servers": [
                "dvaas": [
                    "command": [
                        "path": "npx",
                        "args": ["-y", "mcp-remote", "https://danvega.dev/mcp"],
                        "env": ["DVAAS_API_TOKEN": "keychain://switchboard/dvaas/DVAAS_API_TOKEN"],
                    ],
                ],
                "filesystem": [
                    "command": [
                        "path": "npx",
                        "args": ["-y", "@modelcontextprotocol/server-filesystem", "/Users/vega/Projects"],
                    ],
                ],
            ],
        ]
        try writeJSON(config, to: url)
    }

    private static func seedDemoProfiles(storageRoot: URL, registry: ClientConfigRegistry) async throws {
        let backupManager = BackupManager(storageRoot: storageRoot)
        let configStore = ConfigDocumentStore(registry: registry, backupManager: backupManager)
        let profileManager = ProfileManager(storageRoot: storageRoot, configStore: configStore)

        let existing = await profileManager.loadProfiles()
        guard existing.isEmpty else { return }

        let defaults: [ServerProfile] = [
            ServerProfile(
                name: "Spring & Java Dev",
                icon: "cup.and.saucer",
                summary: "GitHub, Postgres, and Filesystem active — cuts browser/creator bloat.",
                enabledServerNames: ["github", "postgres-local", "filesystem"]
            ),
            ServerProfile(
                name: "Creator & Content",
                icon: "video.badge.waveform",
                summary: "Wrap, Clearing, and DVaaS active for recording and publishing.",
                enabledServerNames: ["wrap", "clearing", "dvaas"]
            ),
            ServerProfile(
                name: "Minimal / Low-Token",
                icon: "gauge.with.dots.needle.33percent",
                summary: "Only Filesystem + Clearing enabled (~5.3K context tokens total).",
                enabledServerNames: ["filesystem", "clearing"]
            ),
            ServerProfile(
                name: "All Servers",
                icon: "square.grid.2x2",
                summary: "Every configured MCP server enabled across all clients.",
                enabledServerNames: [
                    "github", "clearing", "wrap", "dvaas",
                    "playwright", "postgres-local", "stripe", "filesystem", "linear",
                ]
            ),
        ]
        try await profileManager.saveProfiles(defaults)
    }

    private static func seedDemoTraffic(storageRoot: URL) async throws {
        let store = TrafficStore(storageRoot: storageRoot)
        let existing = await store.loadEvents(limit: 5)
        guard existing.isEmpty else { return }

        let now = Date()
        for event in buildSampleTraffic(now: now) {
            try await store.append(event)
        }
    }

    private static func buildSampleTraffic(now: Date) -> [TrafficEvent] {
        let githubToolsPayload = #"{"jsonrpc":"2.0","id":101,"result":{"tools":["# +
            #"{"name":"create_pull_request"},{"name":"list_issues"},{"name":"search_code"}]}}"#
        let clearingReq = #"{"jsonrpc":"2.0","id":102,"method":"tools/call","# +
            #""params":{"name":"list_today_tasks","arguments":{"includeCompleted":false}}}"#
        let clearingResp = #"{"jsonrpc":"2.0","id":102,"result":{"content":[{"type":"text","# +
            #""text":"3 tasks scheduled for today (token: [REDACTED:KEYCHAIN])"}]}}"#
        let wrapReq = #"{"jsonrpc":"2.0","id":103,"method":"tools/call","# +
            #""params":{"name":"get_timeline_markers","arguments":{"recording":"spring-boot-4-demo"}}}"#
        let wrapResp = #"{"jsonrpc":"2.0","id":103,"result":{"markers":["# +
            #"{"t":"00:42","cmd":"./mvnw spring-boot:run","exitCode":0}]}}"#
        let pgErr = #"{"jsonrpc":"2.0","id":104,"error":{"code":-32603,"# +
            #""message":"Connection refused on localhost:5432 — is Docker Compose running?"}}"#
        let dvaasResp = #"{"jsonrpc":"2.0","id":105,"result":{"articles":["# +
            #"{"title":"Wrap 1.0: Building a Mac App With AI Agents"}]}}"#

        return [
            TrafficEvent(
                timestamp: now.addingTimeInterval(-320), serverName: "github", direction: .request,
                method: "tools/list", jsonRPCID: "101", latencyMs: nil, estimatedTokens: 28,
                redactedPayload: #"{"jsonrpc":"2.0","id":101,"method":"tools/list","params":{}}"#
            ),
            TrafficEvent(
                timestamp: now.addingTimeInterval(-319.6), serverName: "github", direction: .response,
                method: "tools/list", jsonRPCID: "101", latencyMs: 382.4, estimatedTokens: 14_210,
                redactedPayload: githubToolsPayload
            ),
            TrafficEvent(
                timestamp: now.addingTimeInterval(-240), serverName: "clearing", direction: .request,
                method: "tools/call", jsonRPCID: "102", latencyMs: nil, estimatedTokens: 46,
                redactedPayload: clearingReq
            ),
            TrafficEvent(
                timestamp: now.addingTimeInterval(-239.9), serverName: "clearing", direction: .response,
                method: "tools/call", jsonRPCID: "102", latencyMs: 24.8, estimatedTokens: 312,
                redactedPayload: clearingResp
            ),
            TrafficEvent(
                timestamp: now.addingTimeInterval(-145), serverName: "wrap", direction: .request,
                method: "tools/call", jsonRPCID: "103", latencyMs: nil, estimatedTokens: 54,
                redactedPayload: wrapReq
            ),
            TrafficEvent(
                timestamp: now.addingTimeInterval(-144.8), serverName: "wrap", direction: .response,
                method: "tools/call", jsonRPCID: "103", latencyMs: 118.2, estimatedTokens: 890,
                redactedPayload: wrapResp
            ),
            TrafficEvent(
                timestamp: now.addingTimeInterval(-60), serverName: "postgres-local", direction: .error,
                method: "tools/call", jsonRPCID: "104", latencyMs: 512.0, estimatedTokens: 96,
                isError: true, redactedPayload: pgErr
            ),
            TrafficEvent(
                timestamp: now.addingTimeInterval(-18), serverName: "dvaas", direction: .response,
                method: "tools/call", jsonRPCID: "105", latencyMs: 145.6, estimatedTokens: 640,
                redactedPayload: dvaasResp
            ),
        ]
    }

    private static func writeJSON(_ dict: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try JSONSerialization.data(
            withJSONObject: dict,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        try data.write(to: url, options: .atomic)
    }
}
