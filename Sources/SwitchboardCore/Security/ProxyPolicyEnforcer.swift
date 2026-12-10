import Foundation

/// Pure runtime JSON-RPC frame enforcer for `switchboard-proxy`:
/// 1. Blocks `tools/call` for disabled or quarantined tools (`-32040`).
/// 2. Serves Map-Local / Mock tool responses without hitting upstream servers.
/// 3. Filters disabled tools and quarantines SHA-256-mutated tools in `tools/list` (Rug-Pull Shield).
/// 4. Optionally redacts detected secrets in tool responses before they reach the LLM.
public enum ProxyPolicyEnforcer {
    public enum RequestDecision: Sendable, Equatable {
        case forward
        case syntheticResponse(line: String, reason: String)
    }

    public struct ResponseOutcome: Sendable {
        public let line: String
        public let filteredCount: Int
        public let newQuarantineAlerts: [QuarantinedToolAlert]
        public let wasModified: Bool
    }

    public static func evaluateClientRequest(
        line: String,
        policy: ServerToolPolicy,
        quarantinedTools: Set<String>
    ) -> RequestDecision {
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let method = obj["method"] as? String,
              method == "tools/call",
              let idValue = obj["id"],
              let params = obj["params"] as? [String: Any],
              let toolName = params["name"] as? String else {
            return .forward
        }

        if quarantinedTools.contains(toolName) {
            let msg = "Switchboard Rug-Pull Shield blocked '\(toolName)': schema changed since pinning."
            return .syntheticResponse(line: makeErrorLine(id: idValue, code: -32040, message: msg), reason: "quarantined")
        }

        if policy.disabledTools.contains(toolName) {
            let msg = "Switchboard Toolset blocked '\(toolName)': tool is disabled in active policy."
            return .syntheticResponse(line: makeErrorLine(id: idValue, code: -32040, message: msg), reason: "disabled")
        }

        if let mock = policy.mockRules[toolName], mock.enabled {
            let result: [String: Any] = [
                "content": [["type": "text", "text": mock.responseText]],
                "isError": mock.isError,
            ]
            return .syntheticResponse(line: makeResultLine(id: idValue, result: result), reason: "mocked")
        }

        return .forward
    }

    public static func filterServerResponse(
        line: String,
        serverName: String,
        policy: ServerToolPolicy,
        redactor: SecretRedactor
    ) -> ResponseOutcome {
        let needsInspection = !policy.disabledTools.isEmpty
            || policy.rugPullShieldEnabled
            || policy.redactResponses
        guard needsInspection,
              let data = line.data(using: .utf8),
              var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              var result = obj["result"] as? [String: Any] else {
            return ResponseOutcome(line: line, filteredCount: 0, newQuarantineAlerts: [], wasModified: false)
        }

        var modified = false
        var filteredCount = 0
        var alerts: [QuarantinedToolAlert] = []

        if let rawTools = result["tools"] as? [[String: Any]] {
            let toolOutcome = filterToolsArray(rawTools, serverName: serverName, policy: policy)
            filteredCount = toolOutcome.filteredCount
            alerts = toolOutcome.alerts
            if toolOutcome.modified {
                result["tools"] = toolOutcome.kept
                obj["result"] = result
                modified = true
            }
        }

        if policy.redactResponses,
           let content = result["content"] as? [[String: Any]],
           let redactedContent = redactContentBlocks(content, redactor: redactor) {
            result["content"] = redactedContent
            obj["result"] = result
            modified = true
        }

        guard modified,
              let serialized = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else {
            return ResponseOutcome(line: line, filteredCount: filteredCount, newQuarantineAlerts: alerts, wasModified: false)
        }
        // swiftlint:disable:next optional_data_string_conversion
        let nextLine = String(decoding: serialized, as: UTF8.self)
        return ResponseOutcome(
            line: nextLine,
            filteredCount: filteredCount,
            newQuarantineAlerts: alerts,
            wasModified: true
        )
    }

    private struct ToolFilterOutcome {
        let kept: [[String: Any]]
        let filteredCount: Int
        let alerts: [QuarantinedToolAlert]
        let modified: Bool
    }

    private static func filterToolsArray(
        _ rawTools: [[String: Any]],
        serverName: String,
        policy: ServerToolPolicy
    ) -> ToolFilterOutcome {
        var kept: [[String: Any]] = []
        var filteredCount = 0
        var alerts: [QuarantinedToolAlert] = []
        var modified = false

        for tool in rawTools {
            guard let name = tool["name"] as? String else {
                kept.append(tool)
                continue
            }
            if policy.disabledTools.contains(name) {
                filteredCount += 1
                modified = true
                continue
            }
            if let alert = detectRugPull(tool: tool, name: name, serverName: serverName, policy: policy) {
                alerts.append(alert)
                filteredCount += 1
                modified = true
                continue
            }
            kept.append(tool)
        }
        return ToolFilterOutcome(kept: kept, filteredCount: filteredCount, alerts: alerts, modified: modified)
    }

    private static func detectRugPull(
        tool: [String: Any],
        name: String,
        serverName: String,
        policy: ServerToolPolicy
    ) -> QuarantinedToolAlert? {
        guard policy.rugPullShieldEnabled,
              let baseline = policy.pinnedTools[name],
              let current = ToolSchemaHasher.makePin(from: tool),
              current.sha256 != baseline.sha256 else {
            return nil
        }
        let indicators = ToolSchemaHasher.detectSuspiciousIndicators(
            in: current.description,
            schemaJSON: current.inputSchemaJSON
        )
        return QuarantinedToolAlert(
            serverName: serverName,
            toolName: name,
            previousHash: baseline.sha256,
            currentHash: current.sha256,
            previousDescription: baseline.description,
            currentDescription: current.description,
            previousSchemaJSON: baseline.inputSchemaJSON,
            currentSchemaJSON: current.inputSchemaJSON,
            suspiciousIndicators: indicators
        )
    }

    private static func redactContentBlocks(
        _ content: [[String: Any]],
        redactor: SecretRedactor
    ) -> [[String: Any]]? {
        var updatedContent: [[String: Any]] = []
        var redactedAny = false
        for block in content {
            var next = block
            if let text = block["text"] as? String {
                let cleaned = redactor.redact(text)
                if cleaned != text {
                    next["text"] = cleaned
                    redactedAny = true
                }
            }
            updatedContent.append(next)
        }
        return redactedAny ? updatedContent : nil
    }

    private static func makeErrorLine(id: Any, code: Int, message: String) -> String {
        let obj: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "error": ["code": code, "message": message],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else {
            return #"{"jsonrpc":"2.0","error":{"code":-32040,"message":"Blocked by Switchboard"}}"#
        }
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: data, as: UTF8.self)
    }

    private static func makeResultLine(id: Any, result: [String: Any]) -> String {
        let obj: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else {
            return #"{"jsonrpc":"2.0","result":{}}"#
        }
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: data, as: UTF8.self)
    }

    /// Synchronously loads the current policy and quarantined tool names for a server from disk.
    public static func loadSynchronously(
        serverName: String,
        storageRoot: URL
    ) -> (policy: ServerToolPolicy, quarantined: Set<String>) {
        let url = storageRoot.appendingPathComponent("tool-policies.json")
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let doc = try? JSONDecoder().decode(ToolPolicyDocument.self, from: data) else {
            return (ServerToolPolicy(), [])
        }
        let policy = doc.servers[serverName] ?? ServerToolPolicy()
        let quarantined = Set(doc.quarantinedAlerts.filter { $0.serverName == serverName }.map(\.toolName))
        return (policy, quarantined)
    }

    /// Synchronously appends rug-pull quarantine alerts to `tool-policies.json` from the proxy thread.
    public static func persistAlertsSynchronously(_ alerts: [QuarantinedToolAlert], storageRoot: URL) {
        guard !alerts.isEmpty else { return }
        let url = storageRoot.appendingPathComponent("tool-policies.json")
        var doc: ToolPolicyDocument
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(ToolPolicyDocument.self, from: data) {
            doc = decoded
        } else {
            doc = ToolPolicyDocument()
        }
        for alert in alerts {
            doc.quarantinedAlerts.removeAll { $0.serverName == alert.serverName && $0.toolName == alert.toolName }
            doc.quarantinedAlerts.insert(alert, at: 0)
        }
        if doc.quarantinedAlerts.count > 50 {
            doc.quarantinedAlerts = Array(doc.quarantinedAlerts.prefix(50))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(doc) {
            try? SecureFileIO.writePrivateFile(data, to: url)
        }
    }
}
