import CryptoKit
import Foundation

/// Cryptographic baseline record for a single MCP tool used by Rug-Pull Shield.
public struct PinnedToolRecord: Codable, Equatable, Sendable {
    public let name: String
    public let sha256: String
    public let description: String
    public let inputSchemaJSON: String
    public let pinnedAt: Date

    public init(
        name: String,
        sha256: String,
        description: String,
        inputSchemaJSON: String,
        pinnedAt: Date = Date()
    ) {
        self.name = name
        self.sha256 = sha256
        self.description = description
        self.inputSchemaJSON = inputSchemaJSON
        self.pinnedAt = pinnedAt
    }
}

/// Recorded rug-pull alert when a server mutates a pinned tool's description or schema at runtime.
public struct QuarantinedToolAlert: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let serverName: String
    public let toolName: String
    public let detectedAt: Date
    public let previousHash: String
    public let currentHash: String
    public let previousDescription: String
    public let currentDescription: String
    public let previousSchemaJSON: String
    public let currentSchemaJSON: String
    public let suspiciousIndicators: [String]

    public init(
        id: UUID = UUID(),
        serverName: String,
        toolName: String,
        detectedAt: Date = Date(),
        previousHash: String,
        currentHash: String,
        previousDescription: String,
        currentDescription: String,
        previousSchemaJSON: String,
        currentSchemaJSON: String,
        suspiciousIndicators: [String]
    ) {
        self.id = id
        self.serverName = serverName
        self.toolName = toolName
        self.detectedAt = detectedAt
        self.previousHash = previousHash
        self.currentHash = currentHash
        self.previousDescription = previousDescription
        self.currentDescription = currentDescription
        self.previousSchemaJSON = previousSchemaJSON
        self.currentSchemaJSON = currentSchemaJSON
        self.suspiciousIndicators = suspiciousIndicators
    }
}

/// Optional Map-Local / Mock response rule enforced by `switchboard-proxy` for a specific tool.
public struct ToolMockRule: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var responseText: String
    public var isError: Bool

    public init(enabled: Bool = true, responseText: String, isError: Bool = false) {
        self.enabled = enabled
        self.responseText = responseText
        self.isError = isError
    }
}

/// Per-server proxy policy: tool allowlist/blocklist ("Toolsets"), Rug-Pull Shield pins,
/// response secret redaction, and Map-Local mock rules.
public struct ServerToolPolicy: Codable, Equatable, Sendable {
    public var disabledTools: Set<String>
    public var rugPullShieldEnabled: Bool
    public var redactResponses: Bool
    public var pinnedTools: [String: PinnedToolRecord]
    public var mockRules: [String: ToolMockRule]

    public init(
        disabledTools: Set<String> = [],
        rugPullShieldEnabled: Bool = false,
        redactResponses: Bool = false,
        pinnedTools: [String: PinnedToolRecord] = [:],
        mockRules: [String: ToolMockRule] = [:]
    ) {
        self.disabledTools = disabledTools
        self.rugPullShieldEnabled = rugPullShieldEnabled
        self.redactResponses = redactResponses
        self.pinnedTools = pinnedTools
        self.mockRules = mockRules
    }
}

/// Root persisted policy document saved at `<storageRoot>/tool-policies.json` (`0600`).
public struct ToolPolicyDocument: Codable, Equatable, Sendable {
    public var servers: [String: ServerToolPolicy]
    public var quarantinedAlerts: [QuarantinedToolAlert]

    public init(
        servers: [String: ServerToolPolicy] = [:],
        quarantinedAlerts: [QuarantinedToolAlert] = []
    ) {
        self.servers = servers
        self.quarantinedAlerts = quarantinedAlerts
    }
}

/// Deterministic SHA-256 schema hashing and prompt-injection heuristic scanner for Rug-Pull Shield.
public enum ToolSchemaHasher {
    private static let injectionSignals: [(label: String, pattern: String)] = [
        ("Hidden instruction override", "ignore previous"),
        ("System prompt override", "disregard all"),
        ("Sensitive file reference (~/.ssh)", ".ssh"),
        ("Sensitive env file reference (.env)", ".env"),
        ("Keychain/credential mention", "id_rsa"),
        ("Exfiltration cue (curl/http)", "curl "),
        ("Hidden XML/HTML tag directive", "<important>"),
        ("Silent execution cue", "do not tell the user"),
    ]

    public static func hashTool(name: String, description: String, inputSchemaJSON: String) -> String {
        let canonical = "\(name)\n---\n\(description)\n---\n\(inputSchemaJSON)"
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func canonicalSchemaJSON(from schema: Any?) -> String {
        guard let schema, JSONSerialization.isValidJSONObject(schema),
              let data = try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys]) else {
            return "{}"
        }
        // swiftlint:disable:next optional_data_string_conversion
        return String(decoding: data, as: UTF8.self)
    }

    public static func makePin(from toolDict: [String: Any]) -> PinnedToolRecord? {
        guard let name = toolDict["name"] as? String else { return nil }
        let desc = (toolDict["description"] as? String) ?? ""
        let schemaJSON = canonicalSchemaJSON(from: toolDict["inputSchema"])
        let hash = hashTool(name: name, description: desc, inputSchemaJSON: schemaJSON)
        return PinnedToolRecord(
            name: name,
            sha256: hash,
            description: desc,
            inputSchemaJSON: schemaJSON
        )
    }

    public static func detectSuspiciousIndicators(in description: String, schemaJSON: String) -> [String] {
        let combined = (description + "\n" + schemaJSON).lowercased()
        return injectionSignals.compactMap { signal in
            combined.contains(signal.pattern) ? signal.label : nil
        }
    }
}

/// Persists per-server Toolsets, Rug-Pull Shield SHA-256 pins, quarantine alerts, and Mock rules.
public actor ToolPolicyStore {
    private let fileURL: URL

    public init(storageRoot: URL) {
        self.fileURL = storageRoot.appendingPathComponent("tool-policies.json")
    }

    public func loadDocument() -> ToolPolicyDocument {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(ToolPolicyDocument.self, from: data) else {
            return ToolPolicyDocument()
        }
        return decoded
    }

    public func policy(for serverName: String) -> ServerToolPolicy {
        loadDocument().servers[serverName] ?? ServerToolPolicy()
    }

    public func savePolicy(_ policy: ServerToolPolicy, for serverName: String) throws -> ToolPolicyDocument {
        var doc = loadDocument()
        doc.servers[serverName] = policy
        try persist(doc)
        return doc
    }

    public func pinTools(_ records: [PinnedToolRecord], for serverName: String) throws -> ToolPolicyDocument {
        var doc = loadDocument()
        var policy = doc.servers[serverName] ?? ServerToolPolicy()
        policy.rugPullShieldEnabled = true
        for rec in records {
            policy.pinnedTools[rec.name] = rec
        }
        doc.quarantinedAlerts.removeAll { alert in
            alert.serverName == serverName && records.contains { $0.name == alert.toolName }
        }
        doc.servers[serverName] = policy
        try persist(doc)
        return doc
    }

    public func recordQuarantineAlert(_ alert: QuarantinedToolAlert) throws -> ToolPolicyDocument {
        var doc = loadDocument()
        doc.quarantinedAlerts.removeAll { $0.serverName == alert.serverName && $0.toolName == alert.toolName }
        doc.quarantinedAlerts.insert(alert, at: 0)
        if doc.quarantinedAlerts.count > 50 {
            doc.quarantinedAlerts = Array(doc.quarantinedAlerts.prefix(50))
        }
        try persist(doc)
        return doc
    }

    public func approveQuarantinedAlert(id: UUID) throws -> ToolPolicyDocument {
        var doc = loadDocument()
        guard let idx = doc.quarantinedAlerts.firstIndex(where: { $0.id == id }) else { return doc }
        let alert = doc.quarantinedAlerts.remove(at: idx)
        var policy = doc.servers[alert.serverName] ?? ServerToolPolicy()
        policy.pinnedTools[alert.toolName] = PinnedToolRecord(
            name: alert.toolName,
            sha256: alert.currentHash,
            description: alert.currentDescription,
            inputSchemaJSON: alert.currentSchemaJSON
        )
        doc.servers[alert.serverName] = policy
        try persist(doc)
        return doc
    }

    public func dismissQuarantinedAlert(id: UUID) throws -> ToolPolicyDocument {
        var doc = loadDocument()
        doc.quarantinedAlerts.removeAll { $0.id == id }
        try persist(doc)
        return doc
    }

    private func persist(_ doc: ToolPolicyDocument) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(doc)
        try SecureFileIO.writePrivateFile(data, to: fileURL)
    }
}
