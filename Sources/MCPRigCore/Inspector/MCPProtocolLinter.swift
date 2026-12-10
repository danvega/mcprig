import Foundation

public enum ProtocolAuditSeverity: String, Sendable, Codable, Equatable {
    case critical
    case warning
    case info
}

public struct ProtocolAuditFinding: Sendable, Identifiable, Equatable {
    public let id: String
    public let severity: ProtocolAuditSeverity
    public let title: String
    public let detail: String
    public let remediation: String
    public let toolName: String?

    public init(
        id: String,
        severity: ProtocolAuditSeverity,
        title: String,
        detail: String,
        remediation: String,
        toolName: String? = nil
    ) {
        self.id = id
        self.severity = severity
        self.title = title
        self.detail = detail
        self.remediation = remediation
        self.toolName = toolName
    }
}

public struct ProtocolAuditReport: Sendable, Equatable {
    public let score: Int
    public let grade: String
    public let findings: [ProtocolAuditFinding]
    public let totalTokens: Int
    public let toolCount: Int
    public let stdoutPollutants: [String]
    public let protocolVersion: String

    public var criticalCount: Int { findings.count { $0.severity == .critical } }
    public var warningCount: Int { findings.count { $0.severity == .warning } }
    public var issueCount: Int { criticalCount + warningCount }
}

public struct InspectorToolDiff: Sendable, Equatable {
    public let addedTools: [String]
    public let removedTools: [String]
    public let modifiedTools: [String]
    public let previousToolCount: Int
    public let currentToolCount: Int
    public let tokenDelta: Int
    public let reconnectedAt: Date

    public init(
        addedTools: [String],
        removedTools: [String],
        modifiedTools: [String],
        previousToolCount: Int,
        currentToolCount: Int,
        tokenDelta: Int,
        reconnectedAt: Date = Date()
    ) {
        self.addedTools = addedTools
        self.removedTools = removedTools
        self.modifiedTools = modifiedTools
        self.previousToolCount = previousToolCount
        self.currentToolCount = currentToolCount
        self.tokenDelta = tokenDelta
        self.reconnectedAt = reconnectedAt
    }

    public var hasChanges: Bool {
        !addedTools.isEmpty || !removedTools.isEmpty || !modifiedTools.isEmpty || tokenDelta != 0
    }

    public var compactSummary: String {
        guard hasChanges else {
            return "Reconnected · No tool or schema changes (\(currentToolCount) tools)"
        }
        var parts: [String] = []
        if !addedTools.isEmpty {
            parts.append("+\(addedTools.count) added (\(addedTools.prefix(2).joined(separator: ", ")))")
        }
        if !removedTools.isEmpty {
            parts.append("-\(removedTools.count) removed (\(removedTools.prefix(2).joined(separator: ", ")))")
        }
        if !modifiedTools.isEmpty {
            parts.append("~\(modifiedTools.count) changed (\(modifiedTools.prefix(2).joined(separator: ", ")))")
        }
        if tokenDelta != 0 {
            let sign = tokenDelta > 0 ? "+" : ""
            parts.append("\(sign)\(tokenDelta) tok")
        }
        return "Reconnected · " + parts.joined(separator: " · ")
    }
}

/// Deterministic MCP protocol, stdio hygiene, and tool-schema quality auditor + tool diff engine.
public enum MCPProtocolLinter {
    private static let genericNames: Set<String> = [
        "run", "execute", "query", "search", "get", "set", "fetch", "call", "do", "action",
    ]

    public static func audit(
        serverInfo: InspectorServerInfo,
        tools: [InspectorTool],
        stdoutPollutants: [String]
    ) -> ProtocolAuditReport {
        var findings: [ProtocolAuditFinding] = []
        var score = 100
        let totalTokens = tools.reduce(0) { $0 + $1.estimatedTokens }

        auditStdoutHygiene(stdoutPollutants, findings: &findings, score: &score)
        auditToolDescriptionsAndParams(tools, findings: &findings, score: &score)
        auditTokenFootprintAndNames(tools, totalTokens: totalTokens, findings: &findings, score: &score)

        if serverInfo.protocolVersion.contains("2026-07-28") {
            findings.append(ProtocolAuditFinding(
                id: "protocol.stateless",
                severity: .info,
                title: "Stateless MCP 2026-07-28 protocol verified",
                detail: "Server responded cleanly with stateless per-request MCP metadata.",
                remediation: "No action needed — compatible with modern load-balanced MCP hosts."
            ))
        }

        let clampedScore = max(0, min(100, score))
        return ProtocolAuditReport(
            score: clampedScore,
            grade: grade(for: clampedScore),
            findings: findings,
            totalTokens: totalTokens,
            toolCount: tools.count,
            stdoutPollutants: stdoutPollutants,
            protocolVersion: serverInfo.protocolVersion
        )
    }

    private static func auditStdoutHygiene(
        _ stdoutPollutants: [String],
        findings: inout [ProtocolAuditFinding],
        score: inout Int
    ) {
        guard !stdoutPollutants.isEmpty else { return }
        let sample = stdoutPollutants.prefix(2).joined(separator: " | ")
        findings.append(ProtocolAuditFinding(
            id: "stdout.pollution",
            severity: .critical,
            title: "Non-JSON output detected on stdout (\(stdoutPollutants.count) lines)",
            detail: "Sample: \(sample)",
            remediation: "Redirect banners, console.log, and Spring Boot / logger output to stderr. "
                + "MCP stdio transports reserve stdout strictly for JSON-RPC frames."
        ))
        score -= 35
    }

    private static func auditToolDescriptionsAndParams(
        _ tools: [InspectorTool],
        findings: inout [ProtocolAuditFinding],
        score: inout Int
    ) {
        let missingDescriptions = tools.filter {
            $0.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if !missingDescriptions.isEmpty {
            let names = missingDescriptions.map(\.name).prefix(4).joined(separator: ", ")
            let verb = missingDescriptions.count == 1 ? "tool is" : "tools are"
            findings.append(ProtocolAuditFinding(
                id: "tools.missingDescription",
                severity: .warning,
                title: "\(missingDescriptions.count) \(verb) missing descriptions",
                detail: "Undocumented tools: \(names)",
                remediation: "Add clear 1–2 sentence descriptions so LLMs choose the right tool without guessing.",
                toolName: missingDescriptions.first?.name
            ))
            score -= min(20, missingDescriptions.count * 8)
        }

        let missingParamDocs = tools.filter { tool in
            tool.fields.contains { $0.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        if !missingParamDocs.isEmpty {
            let names = missingParamDocs.map(\.name).prefix(4).joined(separator: ", ")
            let noun = missingParamDocs.count == 1 ? "tool" : "tools"
            findings.append(ProtocolAuditFinding(
                id: "tools.missingParamDescriptions",
                severity: .warning,
                title: "Undocumented input parameters in \(missingParamDocs.count) \(noun)",
                detail: "Tools with blank parameter descriptions: \(names)",
                remediation: "Describe every JSON Schema property (format, units, examples) to prevent bad LLM arguments.",
                toolName: missingParamDocs.first?.name
            ))
            score -= min(12, missingParamDocs.count * 4)
        }
    }

    private static func auditTokenFootprintAndNames(
        _ tools: [InspectorTool],
        totalTokens: Int,
        findings: inout [ProtocolAuditFinding],
        score: inout Int
    ) {
        let heavyTools = tools.filter { $0.estimatedTokens >= 800 }
        if !heavyTools.isEmpty {
            let names = heavyTools.map { "\($0.name) (~\($0.estimatedTokens)t)" }.prefix(3).joined(separator: ", ")
            let verb = heavyTools.count == 1 ? "tool has" : "tools have"
            findings.append(ProtocolAuditFinding(
                id: "tools.heavySchemas",
                severity: .warning,
                title: "\(heavyTools.count) \(verb) large token footprints",
                detail: "Heaviest schemas: \(names)",
                remediation: "Trim verbose enum descriptions or split monolithic tools into focused operations.",
                toolName: heavyTools.first?.name
            ))
            score -= min(15, heavyTools.count * 6)
        }

        if totalTokens > 12_000 {
            findings.append(ProtocolAuditFinding(
                id: "server.contextBudget",
                severity: .warning,
                title: "High combined schema footprint (~\(TokenEstimator.formatCompact(totalTokens)) tokens)",
                detail: "\(tools.count) advertised tools consume a noticeable share of every prompt's context window.",
                remediation: "Consider grouping tools into smaller profiles or disabling unused tools via MCP Rig Toolsets."
            ))
            score -= 10
        }

        let genericTools = tools.filter { genericNames.contains($0.name.lowercased()) }
        if !genericTools.isEmpty {
            let names = genericTools.map(\.name).joined(separator: ", ")
            findings.append(ProtocolAuditFinding(
                id: "tools.genericNames",
                severity: .info,
                title: "Generic tool names may collide across servers (\(names))",
                detail: "Short verbs like '\(genericTools[0].name)' can conflict when users run multiple MCP servers.",
                remediation: "Prefix tool names with your domain (e.g. 'coffee_get_menu' or 'orders-create').",
                toolName: genericTools.first?.name
            ))
            score -= 3
        }
    }

    public static func diffTools(
        previous: [InspectorTool],
        current: [InspectorTool],
        now: Date = Date()
    ) -> InspectorToolDiff {
        let prevByName = Dictionary(uniqueKeysWithValues: previous.map { ($0.name, $0) })
        let currByName = Dictionary(uniqueKeysWithValues: current.map { ($0.name, $0) })

        let added = current.map(\.name).filter { prevByName[$0] == nil }.sorted()
        let removed = previous.map(\.name).filter { currByName[$0] == nil }.sorted()
        let modified = current.compactMap { curr -> String? in
            guard let prev = prevByName[curr.name] else { return nil }
            let changed = prev.description != curr.description
                || prev.inputSchemaJSON != curr.inputSchemaJSON
                || prev.estimatedTokens != curr.estimatedTokens
            return changed ? curr.name : nil
        }.sorted()

        let prevTokens = previous.reduce(0) { $0 + $1.estimatedTokens }
        let currTokens = current.reduce(0) { $0 + $1.estimatedTokens }

        return InspectorToolDiff(
            addedTools: added,
            removedTools: removed,
            modifiedTools: modified,
            previousToolCount: previous.count,
            currentToolCount: current.count,
            tokenDelta: currTokens - prevTokens,
            reconnectedAt: now
        )
    }

    private static func grade(for score: Int) -> String {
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
