import Foundation
import OSLog

/// Preview of what will change when activating a `ServerProfile`.
public struct ProfileSwitchPreview: Sendable, Identifiable, Equatable {
    public var id: UUID { profile.id }

    public struct ClientChange: Sendable, Identifiable, Equatable {
        public var id: MCPClientKind { client }
        public let client: MCPClientKind
        public let configPath: String
        public let enabledCountBefore: Int
        public let enabledCountAfter: Int
        public let tokensBefore: Int
        public let tokensAfter: Int
        public let diffLines: [ConfigDiffLine]
        public let parseError: String?

        public var hasChanges: Bool { !diffLines.isEmpty }
    }

    public let profile: ServerProfile
    public let changes: [ClientChange]

    public var totalTokensBefore: Int { changes.reduce(0) { $0 + $1.tokensBefore } }
    public var totalTokensAfter: Int { changes.reduce(0) { $0 + $1.tokensAfter } }
    public var tokenDelta: Int { totalTokensAfter - totalTokensBefore }
    public var hasBlockingParseErrors: Bool { changes.contains { $0.parseError != nil } }
}

/// Persists named MCP server profiles (`0600`) and applies them atomically with batch rollback.
public actor ProfileManager {
    private static let logger = Logger(subsystem: "dev.danvega.switchboard", category: "ProfileManager")
    private let profilesURL: URL
    private let configStore: ConfigDocumentStore

    public init(storageRoot: URL, configStore: ConfigDocumentStore) {
        self.profilesURL = storageRoot.appendingPathComponent("profiles.json")
        self.configStore = configStore
    }

    public func loadProfiles() -> [ServerProfile] {
        guard FileManager.default.fileExists(atPath: profilesURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: profilesURL)
            return try JSONDecoder().decode([ServerProfile].self, from: data)
        } catch {
            Self.logger.error("Corrupt profiles.json; quarantining: \(error.localizedDescription, privacy: .public)")
            SecureFileIO.quarantineCorruptFile(profilesURL)
            return []
        }
    }

    public func saveProfiles(_ profiles: [ServerProfile]) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(profiles)
        try SecureFileIO.writePrivateFile(data, to: profilesURL)
    }

    public func upsertProfile(_ profile: ServerProfile) throws -> [ServerProfile] {
        var profiles = loadProfiles()
        if let idx = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[idx] = profile
        } else {
            profiles.append(profile)
        }
        try saveProfiles(profiles)
        return profiles
    }

    public func deleteProfile(id: UUID) throws -> [ServerProfile] {
        var profiles = loadProfiles()
        profiles.removeAll { $0.id == id }
        try saveProfiles(profiles)
        return profiles
    }

    /// Computes redacted unified-diff previews and context-token savings against live disk configs.
    public func preview(profile: ServerProfile, snapshots: [MCPClientSnapshot]) async -> ProfileSwitchPreview {
        let liveSnapshots = await configStore.discoverAll()
        let activeList = liveSnapshots.isEmpty ? snapshots : liveSnapshots
        let plaintextSecrets = SecretDetector.extractPlaintextSecretValues(from: activeList)
        let redactor = SecretRedactor(knownSecrets: plaintextSecrets)

        var changes: [ProfileSwitchPreview.ClientChange] = []

        for snapshot in activeList where snapshot.exists && profile.targetClients.contains(snapshot.client) {
            if let parseError = snapshot.parseError {
                changes.append(
                    ProfileSwitchPreview.ClientChange(
                        client: snapshot.client,
                        configPath: snapshot.configURL.path,
                        enabledCountBefore: 0,
                        enabledCountAfter: 0,
                        tokensBefore: 0,
                        tokensAfter: 0,
                        diffLines: [],
                        parseError: parseError
                    )
                )
                continue
            }

            let updatedServers = snapshot.servers.map { server -> MCPServerConfig in
                var copy = server
                copy.enabled = profile.enabledServerNames.contains(server.name)
                return copy
            }

            let tokensBefore = snapshot.totalEstimatedTokens
            let tokensAfter = updatedServers.filter(\.enabled).reduce(0) { $0 + $1.estimatedSchemaTokens }
            let enabledBefore = snapshot.activeServerCount
            let enabledAfter = updatedServers.filter(\.enabled).count

            let diffLines: [ConfigDiffLine]
            if let rendered = try? await configStore.renderUpdatedJSON(for: snapshot.client, servers: updatedServers) {
                let rawHunks = ConfigDocumentStore.computeUnifiedHunks(oldJSON: rendered.oldJSON, newJSON: rendered.newJSON)
                diffLines = rawHunks.map { ConfigDiffLine(id: $0.id, kind: $0.kind, text: redactor.redact($0.text)) }
            } else {
                diffLines = []
            }

            changes.append(
                ProfileSwitchPreview.ClientChange(
                    client: snapshot.client,
                    configPath: snapshot.configURL.path,
                    enabledCountBefore: enabledBefore,
                    enabledCountAfter: enabledAfter,
                    tokensBefore: tokensBefore,
                    tokensAfter: tokensAfter,
                    diffLines: diffLines,
                    parseError: nil
                )
            )
        }

        return ProfileSwitchPreview(profile: profile, changes: changes)
    }

    /// Re-reads current client configs from disk, pre-validates zero parse errors,
    /// and applies the profile atomically with automatic batch rollback if any client fails.
    @discardableResult
    public func apply(profile: ServerProfile, snapshots _: [MCPClientSnapshot] = []) async throws -> [ConfigBackup] {
        let freshSnapshots = await configStore.discoverAll()
            .filter { $0.exists && profile.targetClients.contains($0.client) }

        // Pre-flight check: abort cleanly before mutating ANY file if a target client has invalid JSON.
        for snap in freshSnapshots {
            if let err = snap.parseError {
                throw ConfigStoreError.clientHasParseError(snap.client, err)
            }
        }

        var createdBackups: [ConfigBackup] = []
        do {
            for snap in freshSnapshots {
                let updatedServers = snap.servers.map { server -> MCPServerConfig in
                    var copy = server
                    copy.enabled = profile.enabledServerNames.contains(server.name)
                    return copy
                }
                if let backup = try await configStore.saveServers(
                    updatedServers,
                    for: snap.client,
                    reason: "Switched to profile '\(profile.name)'"
                ) {
                    createdBackups.append(backup)
                }
            }
            return createdBackups
        } catch {
            // Roll back all earlier client writes in this batch so partial state never remains.
            for backup in createdBackups.reversed() {
                try? await configStore.backupManager.restore(backup)
            }
            throw error
        }
    }
}
