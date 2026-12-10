import Foundation

/// Severity level for a Switchboard Doctor health check finding.
public enum DoctorSeverity: String, Codable, Sendable, Comparable {
    case critical
    case warning
    case info

    private var rank: Int {
        switch self {
        case .critical: 0
        case .warning: 1
        case .info: 2
        }
    }

    public static func < (lhs: DoctorSeverity, rhs: DoctorSeverity) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// Action hint allowing the UI to route the user directly to the fix.
public enum DoctorActionHint: String, Codable, Sendable {
    case reviewSecrets
    case inspectClient
    case openProfiles
    case openSettings
    case none
}

/// Individual diagnostic item produced by `MCPDoctorService`.
public struct DoctorFinding: Codable, Sendable, Identifiable, Equatable {
    public let id: String
    public let severity: DoctorSeverity
    public let category: String
    public let title: String
    public let detail: String
    public let client: MCPClientKind?
    public let serverName: String?
    public let actionHint: DoctorActionHint

    public init(
        id: String,
        severity: DoctorSeverity,
        category: String,
        title: String,
        detail: String,
        client: MCPClientKind? = nil,
        serverName: String? = nil,
        actionHint: DoctorActionHint = .none
    ) {
        self.id = id
        self.severity = severity
        self.category = category
        self.title = title
        self.detail = detail
        self.client = client
        self.serverName = serverName
        self.actionHint = actionHint
    }
}

/// Complete diagnostic report with numeric health score (0-100) and letter grade.
public struct DoctorReport: Codable, Sendable, Equatable {
    public let score: Int
    public let grade: String
    public let findings: [DoctorFinding]
    public let clientsAudited: Int
    public let serversAudited: Int

    public var criticalCount: Int { findings.filter { $0.severity == .critical }.count }
    public var warningCount: Int { findings.filter { $0.severity == .warning }.count }

    public init(
        score: Int,
        grade: String,
        findings: [DoctorFinding],
        clientsAudited: Int,
        serversAudited: Int
    ) {
        self.score = score
        self.grade = grade
        self.findings = findings
        self.clientsAudited = clientsAudited
        self.serversAudited = serversAudited
    }
}

/// Runs deterministic health checks across all discovered MCP clients & servers:
/// 1. Plaintext secrets exposed on disk
/// 2. Malformed JSON / syntax errors
/// 3. Broken `keychain://` references missing from Keychain
/// 4. Missing or non-executable stdio binaries in trusted PATH
/// 5. Cross-client configuration drift (same server name configured differently across IDEs)
/// 6. Context-window token bloat (> 25% of target budget)
/// 7. Wrapped servers pointing to a missing `switchboard-proxy` executable
public struct MCPDoctorService: Sendable {
    public init() {}

    public func diagnose(
        snapshots: [MCPClientSnapshot],
        secretStore: any SecretStore,
        proxyBinaryPath: String,
        contextBudget: Int = 200_000,
        skipExecutableChecks: Bool = false,
        skipKeychainVerification: Bool = false
    ) -> DoctorReport {
        var findings: [DoctorFinding] = []
        let existing = snapshots.filter(\.exists)
        let allServers = existing.flatMap(\.servers)

        findings.append(contentsOf: checkMalformedClients(existing))
        findings.append(contentsOf: checkPlaintextSecrets(existing))
        if !skipKeychainVerification {
            findings.append(contentsOf: checkBrokenKeychainRefs(allServers, secretStore: secretStore))
        }
        if !skipExecutableChecks {
            findings.append(contentsOf: checkExecutablesAndProxy(allServers, proxyBinaryPath: proxyBinaryPath))
        }
        findings.append(contentsOf: checkCrossClientDrift(allServers))
        findings.append(contentsOf: checkContextBudget(allServers, budget: contextBudget))
        findings.append(contentsOf: checkJSONCComments(existing))

        findings.sort { lhs, rhs in
            if lhs.severity != rhs.severity { return lhs.severity < rhs.severity }
            return lhs.title < rhs.title
        }

        let score = computeScore(findings: findings)
        return DoctorReport(
            score: score,
            grade: letterGrade(for: score),
            findings: findings,
            clientsAudited: existing.count,
            serversAudited: allServers.count
        )
    }

    private func checkMalformedClients(_ snapshots: [MCPClientSnapshot]) -> [DoctorFinding] {
        snapshots.compactMap { snap in
            guard let err = snap.parseError else { return nil }
            return DoctorFinding(
                id: "malformed::\(snap.client.rawValue)",
                severity: .critical,
                category: "Config Health",
                title: "\(snap.client.displayName) config has invalid JSON",
                detail: err,
                client: snap.client,
                actionHint: .inspectClient
            )
        }
    }

    private func checkPlaintextSecrets(_ snapshots: [MCPClientSnapshot]) -> [DoctorFinding] {
        let exposed = SecretDetector.scan(snapshots: snapshots).filter { !$0.isKeychainReference }
        guard !exposed.isEmpty else { return [] }
        let clients = Set(exposed.map(\.client.displayName)).sorted().joined(separator: ", ")
        let noun = exposed.count == 1 ? "plaintext secret" : "plaintext secrets"
        return [
            DoctorFinding(
                id: "secrets::exposed",
                severity: .critical,
                category: "Security",
                title: "\(exposed.count) \(noun) exposed in JSON configs",
                detail: "Found across \(clients). Move credentials into macOS Keychain via Secrets Vault.",
                actionHint: .reviewSecrets
            ),
        ]
    }

    private func checkBrokenKeychainRefs(
        _ servers: [MCPServerConfig],
        secretStore: any SecretStore
    ) -> [DoctorFinding] {
        var results: [DoctorFinding] = []
        for server in servers where server.enabled {
            for (key, value) in server.env {
                if let account = KeychainReference.accountName(fromReference: value) {
                    let stored = try? secretStore.getSecret(account: account)
                    if stored == nil {
                        results.append(
                            DoctorFinding(
                                id: "keychain-missing::\(server.id)::\(key)",
                                severity: .critical,
                                category: "Keychain",
                                title: "Missing Keychain secret for \(server.name).\(key)",
                                detail: "Reference '\(value)' in \(server.client.displayName) has no matching Keychain entry.",
                                client: server.client,
                                serverName: server.name,
                                actionHint: .reviewSecrets
                            )
                        )
                    }
                }
            }
        }
        return results
    }

    private func checkExecutablesAndProxy(
        _ servers: [MCPServerConfig],
        proxyBinaryPath: String
    ) -> [DoctorFinding] {
        var results: [DoctorFinding] = []
        let trustedEnv = ExecutableResolver.sanitizedBaseEnvironment()
        let wrappedActive = servers.filter { $0.enabled && $0.isWrappedByProxy }

        if !wrappedActive.isEmpty && !ExecutableResolver.isValidExecutable(atPath: proxyBinaryPath) {
            results.append(
                DoctorFinding(
                    id: "proxy::missing-binary",
                    severity: .critical,
                    category: "Proxy",
                    title: "Switchboard Proxy binary not found",
                    detail: "\(wrappedActive.count) wrapped server(s) depend on '\(proxyBinaryPath)'. Update path in Settings.",
                    actionHint: .openSettings
                )
            )
        }

        for server in servers where server.enabled {
            guard let cmd = server.effectiveCommand else { continue }
            if ExecutableResolver.resolve(cmd, environment: trustedEnv) == nil {
                results.append(
                    DoctorFinding(
                        id: "exec-missing::\(server.id)",
                        severity: .warning,
                        category: "Runtime",
                        title: "Executable '\(cmd)' not found for '\(server.name)'",
                        detail: "Configured in \(server.client.displayName) but '\(cmd)' is missing from trusted PATH.",
                        client: server.client,
                        serverName: server.name,
                        actionHint: .inspectClient
                    )
                )
            }
        }
        return results
    }

    private func checkCrossClientDrift(_ servers: [MCPServerConfig]) -> [DoctorFinding] {
        let grouped = Dictionary(grouping: servers, by: \.name)
        var results: [DoctorFinding] = []

        for name in grouped.keys.sorted() {
            let group = grouped[name] ?? []
            guard group.count > 1 else { continue }
            let signatures = Set(group.map { server -> String in
                if let cmd = server.effectiveCommand {
                    return "stdio:\(cmd):\(server.effectiveArgs.joined(separator: " "))"
                }
                return "http:\(server.transport.summary)"
            })
            if signatures.count > 1 {
                let clients = group.map(\.client.displayName).sorted().joined(separator: ", ")
                results.append(
                    DoctorFinding(
                        id: "drift::\(name)",
                        severity: .warning,
                        category: "Consistency",
                        title: "Configuration drift on '\(name)' across \(group.count) clients",
                        detail: "Different launch commands/args detected across \(clients). Use 'Copy to Other Clients' to sync.",
                        client: group.first?.client,
                        serverName: name,
                        actionHint: .inspectClient
                    )
                )
            }
        }
        return results
    }

    private func checkContextBudget(_ servers: [MCPServerConfig], budget: Int) -> [DoctorFinding] {
        var perServer: [String: Int] = [:]
        for server in servers where server.enabled {
            perServer[server.name] = max(perServer[server.name] ?? 0, server.estimatedSchemaTokens)
        }
        let total = perServer.values.reduce(0, +)
        guard budget > 0 else { return [] }
        let pct = Double(total) / Double(budget)
        if pct >= 0.25 {
            return [
                DoctorFinding(
                    id: "tokens::budget-high",
                    severity: .warning,
                    category: "Context Budget",
                    title: "High MCP schema overhead (\(Int((pct * 100).rounded()))% of context window)",
                    detail: "\(TokenEstimator.formatCompact(total)) estimated schema tokens loaded every turn. Switch to a focused Profile.",
                    actionHint: .openProfiles
                ),
            ]
        }
        return []
    }

    private func checkJSONCComments(_ snapshots: [MCPClientSnapshot]) -> [DoctorFinding] {
        snapshots.compactMap { snap in
            guard snap.containsJSONComments, snap.parseError == nil else { return nil }
            return DoctorFinding(
                id: "jsonc::\(snap.client.rawValue)",
                severity: .info,
                category: "Formatting",
                title: "\(snap.client.displayName) config contains JSONC comments",
                detail: "Switchboard parses JSONC cleanly; writing edits reformats standard JSON (comments kept in backups).",
                client: snap.client,
                actionHint: .inspectClient
            )
        }
    }

    private func computeScore(findings: [DoctorFinding]) -> Int {
        var score = 100
        for finding in findings {
            switch finding.severity {
            case .critical: score -= 22
            case .warning: score -= 9
            case .info: score -= 2
            }
        }
        return max(0, min(100, score))
    }

    private func letterGrade(for score: Int) -> String {
        switch score {
        case 95...100: "A+"
        case 90..<95: "A"
        case 80..<90: "B"
        case 70..<80: "C"
        case 60..<70: "D"
        default: "F"
        }
    }
}
