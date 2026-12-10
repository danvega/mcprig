import Foundation

/// Persists saved ad-hoc Inspector targets (WIP local MCP servers not yet installed in any client)
/// under `<storageRoot>/inspector-targets.json` with `0600` permissions.
public actor InspectorTargetStore {
    private let fileURL: URL

    public init(storageRoot: URL) {
        self.fileURL = storageRoot.appendingPathComponent("inspector-targets.json")
    }

    public func loadTargets() -> [InspectorTarget] {
        guard FileManager.default.fileExists(atPath: fileURL.path),
              let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([InspectorTarget].self, from: data) else {
            return []
        }
        return decoded
    }

    public func saveTarget(_ target: InspectorTarget) throws -> [InspectorTarget] {
        var targets = loadTargets()
        if let idx = targets.firstIndex(where: { $0.id == target.id || $0.matchesEndpoint(of: target) }) {
            var updated = target
            updated.id = targets[idx].id
            targets.remove(at: idx)
            targets.insert(updated, at: 0)
        } else {
            targets.insert(target, at: 0)
        }
        if targets.count > 25 {
            targets = Array(targets.prefix(25))
        }
        try persist(targets)
        return targets
    }

    public func renameTarget(id: UUID, newName: String) throws -> [InspectorTarget] {
        var targets = loadTargets()
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let idx = targets.firstIndex(where: { $0.id == id }) else {
            return targets
        }
        targets[idx].name = clean
        try persist(targets)
        return targets
    }

    public func deleteTarget(id: UUID) throws -> [InspectorTarget] {
        var targets = loadTargets()
        targets.removeAll { $0.id == id }
        try persist(targets)
        return targets
    }

    private func persist(_ targets: [InspectorTarget]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(targets)
        try SecureFileIO.writePrivateFile(data, to: fileURL)
    }
}

public extension InspectorTarget {
    func matchesEndpoint(of other: InspectorTarget) -> Bool {
        guard transport == other.transport else { return false }
        switch transport {
        case .stdio:
            return command.trimmingCharacters(in: .whitespacesAndNewlines)
                == other.command.trimmingCharacters(in: .whitespacesAndNewlines)
                && args == other.args
        case .http:
            return url.trimmingCharacters(in: .whitespacesAndNewlines)
                == other.url.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static let genericPlaceholderNames: Set<String> = [
        "",
        "Local WIP Server",
        "Local HTTP MCP",
        "Untitled WIP Server",
        "Java / Spring AI JAR",
        "Node / TypeScript MCP",
        "Python / uv MCP",
        "Docker MCP Container",
        "Go / Rust / Swift Binary",
        "Local Script / Binary",
    ]

    /// Creates an Inspector target from an existing discovered server, unwrapping `switchboard-proxy` if present.
    static func fromServer(_ server: MCPServerConfig) -> InspectorTarget {
        switch server.transport {
        case .stdio:
            return InspectorTarget(
                name: server.name,
                transport: .stdio,
                command: server.effectiveCommand ?? "",
                args: server.effectiveArgs,
                env: server.env
            )
        case .http(let url, let headers, _):
            return InspectorTarget(
                name: server.name,
                transport: .http,
                env: server.env,
                url: url,
                headers: headers
            )
        }
    }

    /// Converts a tested Inspector target into an `MCPServerConfig` ready for installation into a client.
    func toServerConfig(client: MCPClientKind) -> MCPServerConfig {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let serverName = cleanName.isEmpty ? "my-mcp-server" : cleanName
        let serverTransport: MCPTransport
        switch transport {
        case .stdio:
            serverTransport = .stdio(
                command: command.trimmingCharacters(in: .whitespacesAndNewlines),
                args: args
            )
        case .http:
            serverTransport = .http(
                url: url.trimmingCharacters(in: .whitespacesAndNewlines),
                headers: headers,
                urlFieldName: "url"
            )
        }
        return MCPServerConfig(
            name: serverName,
            client: client,
            transport: serverTransport,
            env: env,
            enabled: true
        )
    }
}
