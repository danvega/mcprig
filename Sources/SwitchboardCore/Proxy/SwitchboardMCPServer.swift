import Darwin
import Foundation
import OSLog

/// Built-in stdio JSON-RPC 2.0 MCP server (`switchboard-proxy mcp`) exposing read-only
/// diagnostics so Claude Code, Claude Desktop, and other agents can inspect MCP servers,
/// secret exposure, profiles, and context-window token budgets directly.
public struct SwitchboardMCPServer: Sendable {
    private static let logger = Logger(subsystem: "dev.danvega.switchboard", category: "SwitchboardMCPServer")
    private static let protocolVersion = "2024-11-05"

    public let homeDirectory: URL
    public let storageRoot: URL

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        storageRoot: URL? = nil
    ) {
        self.homeDirectory = homeDirectory
        self.storageRoot = storageRoot ?? homeDirectory.appendingPathComponent(".switchboard", isDirectory: true)
    }

    /// Processes a single newline-delimited JSON-RPC 2.0 request and returns an optional response JSON line.
    public func handleLine(_ rawLine: String) async -> String? {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let data = trimmed.data(using: .utf8),
              let req = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": NSNull(),
                "error": ["code": -32700, "message": "Parse error"],
            ])
        }

        let method = (req["method"] as? String) ?? ""
        let rpcID = req["id"]

        // Notifications have no `id` and expect no response.
        if rpcID == nil || method.hasPrefix("notifications/") {
            return nil
        }

        switch method {
        case "initialize":
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": rpcID as Any,
                "result": [
                    "protocolVersion": Self.protocolVersion,
                    "serverInfo": ["name": "Switchboard", "version": "1.0.0"],
                    "capabilities": ["tools": [String: Any]()],
                ],
            ])

        case "tools/list":
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": rpcID as Any,
                "result": ["tools": Self.toolDefinitions()],
            ])

        case "tools/call":
            let params = (req["params"] as? [String: Any]) ?? [:]
            let toolName = (params["name"] as? String) ?? ""
            let toolArgs = (params["arguments"] as? [String: Any]) ?? [:]
            return await handleToolCall(id: rpcID as Any, name: toolName, arguments: toolArgs)

        default:
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": rpcID as Any,
                "error": ["code": -32601, "message": "Method not found: \(method)"],
            ])
        }
    }

    /// Runs the stdio JSON-RPC server loop without blocking Swift Concurrency's cooperative pool,
    /// ignoring `SIGPIPE` and flushing any trailing line on EOF.
    public func runStdio(
        inputHandle: FileHandle = .standardInput,
        outputHandle: FileHandle = .standardOutput
    ) async {
        signal(SIGPIPE, SIG_IGN)
        let lines = Self.makeLineStream(from: inputHandle)
        for await line in lines {
            if let reply = await handleLine(line),
               let outData = (reply + "\n").data(using: .utf8) {
                do {
                    try outputHandle.write(contentsOf: outData)
                } catch {
                    break
                }
            }
        }
        Self.logger.info("Switchboard MCP server exited cleanly on EOF")
    }

    private static func makeLineStream(from inputHandle: FileHandle) -> AsyncStream<String> {
        AsyncStream { continuation in
            let queue = DispatchQueue(label: "dev.danvega.switchboard.mcp.stdin")
            queue.async {
                var buffer = Data()
                while true {
                    let chunk = inputHandle.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let nl = buffer.firstIndex(of: 0x0A) {
                        let lineData = buffer.subdata(in: 0..<nl)
                        buffer.removeSubrange(0...nl)
                        // swiftlint:disable:next optional_data_string_conversion
                        continuation.yield(String(decoding: lineData, as: UTF8.self))
                    }
                }
                if !buffer.isEmpty {
                    // swiftlint:disable:next optional_data_string_conversion
                    continuation.yield(String(decoding: buffer, as: UTF8.self))
                }
                continuation.finish()
            }
        }
    }

    // MARK: - Tool Implementations

    private func handleToolCall(id: Any, name: String, arguments: [String: Any]) async -> String? {
        let registry = ClientConfigRegistry(homeDirectory: homeDirectory)
        let backups = BackupManager(storageRoot: storageRoot)
        let configStore = ConfigDocumentStore(registry: registry, backupManager: backups)
        let profileManager = ProfileManager(storageRoot: storageRoot, configStore: configStore)
        let trafficStore = TrafficStore(storageRoot: storageRoot)

        let payload: [String: Any]
        switch name {
        case "list_clients":
            payload = await buildClientsReport(configStore: configStore)
        case "audit_secrets":
            payload = await buildSecretsAuditReport(configStore: configStore)
        case "estimate_context_budget":
            let budget = (arguments["contextWindow"] as? Int) ?? 200_000
            payload = await buildContextBudgetReport(configStore: configStore, budget: budget)
        case "list_profiles":
            payload = await buildProfilesReport(profileManager: profileManager)
        case "get_recent_traffic":
            let limit = min(max((arguments["limit"] as? Int) ?? 20, 1), 100)
            payload = await buildTrafficReport(trafficStore: trafficStore, limit: limit)
        case "run_doctor":
            let budget = (arguments["contextWindow"] as? Int) ?? 200_000
            payload = await buildDoctorReport(configStore: configStore, budget: budget)
        default:
            return encodeJSON([
                "jsonrpc": "2.0",
                "id": id,
                "error": ["code": -32602, "message": "Unknown Switchboard tool: \(name)"],
            ])
        }

        let text = encodeJSON(payload) ?? "{}"
        return encodeJSON([
            "jsonrpc": "2.0",
            "id": id,
            "result": ["content": [["type": "text", "text": text]]],
        ])
    }

    private func buildClientsReport(configStore: ConfigDocumentStore) async -> [String: Any] {
        let snaps = await configStore.discoverAll()
        return [
            "clients": snaps.map { snap -> [String: Any] in
                [
                    "client": snap.client.rawValue,
                    "displayName": snap.client.displayName,
                    "exists": snap.exists,
                    "serversCount": snap.servers.count,
                    "activeServers": snap.activeServerCount,
                    "estimatedTokens": snap.totalEstimatedTokens,
                    "parseError": snap.parseError ?? "",
                ]
            },
        ]
    }

    private func buildSecretsAuditReport(configStore: ConfigDocumentStore) async -> [String: Any] {
        let snaps = await configStore.discoverAll()
        let findings = SecretDetector.scan(snapshots: snaps)
        return [
            "exposedPlaintextCount": findings.filter { !$0.isKeychainReference }.count,
            "keychainSecuredCount": findings.filter(\.isKeychainReference).count,
            "findings": findings.map { item -> [String: Any] in
                [
                    "client": item.client.rawValue,
                    "server": item.serverName,
                    "key": item.key,
                    "location": item.location.rawValue,
                    "maskedPreview": item.maskedPreview,
                    "secured": item.isKeychainReference,
                    "reason": item.reason,
                ]
            },
        ]
    }

    private func buildContextBudgetReport(configStore: ConfigDocumentStore, budget: Int) async -> [String: Any] {
        let snaps = await configStore.discoverAll().filter(\.exists)
        var perServer: [String: Int] = [:]
        for server in snaps.flatMap(\.servers) where server.enabled {
            perServer[server.name] = max(perServer[server.name] ?? 0, server.estimatedSchemaTokens)
        }
        let total = perServer.values.reduce(0, +)
        let sorted = perServer.sorted { $0.value > $1.value }
        return [
            "contextWindow": budget,
            "totalEstimatedTokens": total,
            "percentOfContext": budget > 0 ? round((Double(total) / Double(budget)) * 10_000) / 100.0 : 0,
            "topServers": sorted.map { ["server": $0.key, "estimatedTokens": $0.value] },
        ]
    }

    private func buildProfilesReport(profileManager: ProfileManager) async -> [String: Any] {
        let profiles = await profileManager.loadProfiles()
        return [
            "profiles": profiles.map { prof -> [String: Any] in
                [
                    "name": prof.name,
                    "summary": prof.summary,
                    "enabledServers": prof.enabledServerNames.sorted(),
                ]
            },
        ]
    }

    private func buildTrafficReport(trafficStore: TrafficStore, limit: Int) async -> [String: Any] {
        let events = await trafficStore.loadEvents(limit: limit)
        let summary = TrafficStore.summarize(events)
        return [
            "count": events.count,
            "errorCount": summary.errorCount,
            "totalEstimatedTokens": summary.totalEstimatedTokens,
            "averageLatencyMs": round(summary.averageLatencyMs * 10) / 10,
            "events": events.map { evt -> [String: Any] in
                [
                    "server": evt.serverName,
                    "direction": evt.direction.rawValue,
                    "method": evt.method,
                    "latencyMs": evt.latencyMs ?? 0,
                    "estimatedTokens": evt.estimatedTokens,
                    "isError": evt.isError,
                ]
            },
        ]
    }

    private func buildDoctorReport(configStore: ConfigDocumentStore, budget: Int) async -> [String: Any] {
        let snaps = await configStore.discoverAll()
        let report = MCPDoctorService().diagnose(
            snapshots: snaps,
            secretStore: InMemorySecretStore(),
            proxyBinaryPath: CommandLine.arguments.first ?? "/usr/local/bin/switchboard-proxy",
            contextBudget: budget,
            skipExecutableChecks: false,
            skipKeychainVerification: true
        )
        return [
            "score": report.score,
            "grade": report.grade,
            "criticalCount": report.criticalCount,
            "warningCount": report.warningCount,
            "findings": report.findings.map { item -> [String: Any] in
                [
                    "severity": item.severity.rawValue,
                    "category": item.category,
                    "title": item.title,
                    "detail": item.detail,
                ]
            },
        ]
    }

    private static func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "list_clients",
                "description": "List all discovered macOS MCP clients, active server counts, and syntax health.",
                "inputSchema": ["type": "object", "properties": [String: Any]()],
            ],
            [
                "name": "audit_secrets",
                "description": "Audit MCP client configs for plaintext API keys vs Keychain refs (masked only).",
                "inputSchema": ["type": "object", "properties": [String: Any]()],
            ],
            [
                "name": "estimate_context_budget",
                "description": "Calculate estimated MCP tool-schema token overhead ranked by server against a context window.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "contextWindow": [
                            "type": "integer",
                            "description": "Target context window size (default 200000).",
                        ],
                    ],
                ],
            ],
            [
                "name": "list_profiles",
                "description": "List saved Switchboard MCP server profiles and their enabled servers.",
                "inputSchema": ["type": "object", "properties": [String: Any]()],
            ],
            [
                "name": "get_recent_traffic",
                "description": "Return recent redacted MCP JSON-RPC traffic summaries, latencies, and token usage.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "limit": [
                            "type": "integer",
                            "description": "Maximum frames to return (1-100, default 20).",
                        ],
                    ],
                ],
            ],
            [
                "name": "run_doctor",
                "description": "Run Switchboard Doctor across MCP clients for an A+ to F health score and drift/security checks.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "contextWindow": [
                            "type": "integer",
                            "description": "Target context window size (default 200000).",
                        ],
                    ],
                ],
            ],
        ]
    }

    private func encodeJSON(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text
    }
}
