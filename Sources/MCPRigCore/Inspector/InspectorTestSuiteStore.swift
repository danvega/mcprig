import Foundation

public struct SavedToolTestStatus: Codable, Sendable, Equatable {
    public let passed: Bool
    public let latencyMs: Double
    public let ranAt: Date
    public let summary: String

    public init(passed: Bool, latencyMs: Double, ranAt: Date = Date(), summary: String) {
        self.passed = passed
        self.latencyMs = latencyMs
        self.ranAt = ranAt
        self.summary = summary
    }
}

public struct SavedToolTestCall: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let targetKey: String
    public var name: String
    public var toolName: String
    public var argumentsJSON: String
    public let createdAt: Date
    public var lastResult: SavedToolTestStatus?

    public init(
        id: UUID = UUID(),
        targetKey: String,
        name: String,
        toolName: String,
        argumentsJSON: String,
        createdAt: Date = Date(),
        lastResult: SavedToolTestStatus? = nil
    ) {
        self.id = id
        self.targetKey = targetKey
        self.name = name
        self.toolName = toolName
        self.argumentsJSON = argumentsJSON
        self.createdAt = createdAt
        self.lastResult = lastResult
    }
}

/// Persists named Playground tool test calls per MCP target in `<storageRoot>/playground-tests.json`.
public actor InspectorTestSuiteStore {
    private let fileURL: URL

    public init(storageRoot: URL) {
        self.fileURL = storageRoot.appendingPathComponent("playground-tests.json")
    }

    /// Stable grouping key linking saved tool tests to an HTTP endpoint or stdio launch command.
    public static func targetKey(for target: InspectorTarget) -> String {
        switch target.transport {
        case .http:
            return "http::" + target.url
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .lowercased()
        case .stdio:
            let cmd = target.command.trimmingCharacters(in: .whitespacesAndNewlines)
            let args = target.args.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            return "stdio::\(cmd)::\(args)"
        }
    }

    public func loadAll() -> [SavedToolTestCall] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([SavedToolTestCall].self, from: data)) ?? []
    }

    public func save(_ test: SavedToolTestCall) throws -> [SavedToolTestCall] {
        var list = loadAll()
        if let idx = list.firstIndex(where: { $0.id == test.id }) {
            list[idx] = test
        } else {
            list.insert(test, at: 0)
        }
        try persist(list)
        return list
    }

    public func delete(id: UUID) throws -> [SavedToolTestCall] {
        var list = loadAll()
        list.removeAll { $0.id == id }
        try persist(list)
        return list
    }

    public func recordResult(_ status: SavedToolTestStatus, for id: UUID) throws -> [SavedToolTestCall] {
        var list = loadAll()
        if let idx = list.firstIndex(where: { $0.id == id }) {
            list[idx].lastResult = status
            try persist(list)
        }
        return list
    }

    private func persist(_ list: [SavedToolTestCall]) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(list)
        try data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
