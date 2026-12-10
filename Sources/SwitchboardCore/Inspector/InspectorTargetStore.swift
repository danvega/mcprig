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
        if let idx = targets.firstIndex(where: { $0.id == target.id }) {
            targets[idx] = target
        } else {
            targets.insert(target, at: 0)
        }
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
