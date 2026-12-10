import Foundation
import OSLog

/// Safe POSIX file permission & symlink-preserving atomic write utilities.
public enum SecureFileIO {
    /// Creates a directory with owner-only `0700` permissions.
    public static func ensurePrivateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    /// Writes private Switchboard-owned files atomically with `0600` owner-only permissions.
    public static func writePrivateFile(_ data: Data, to url: URL) throws {
        try ensurePrivateDirectory(url.deletingLastPathComponent())
        try writeAtomicallyPreservingSymlinkAndPermissions(data, to: url, defaultPermissions: 0o600)
    }

    /// Writes to a user configuration file atomically while:
    /// 1. Resolving dotfile symlinks (Stow/chezmoi/Nix) so symlinks are never replaced with detached files.
    /// 2. Preserving existing POSIX permissions (e.g., `0600` on `~/.claude.json`), defaulting to `0600` for new files.
    public static func writeAtomicallyPreservingSymlinkAndPermissions(
        _ data: Data,
        to originalURL: URL,
        defaultPermissions: Int = 0o600
    ) throws {
        let fm = FileManager.default
        let resolvedURL = fm.fileExists(atPath: originalURL.path)
            ? originalURL.resolvingSymlinksInPath()
            : originalURL

        let parent = resolvedURL.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)

        let existingMode: Int
        if let attrs = try? fm.attributesOfItem(atPath: resolvedURL.path),
           let perm = attrs[.posixPermissions] as? Int {
            existingMode = perm
        } else {
            existingMode = defaultPermissions
        }

        let tempURL = parent.appendingPathComponent(".\(resolvedURL.lastPathComponent).sb-\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tempURL) }

        guard fm.createFile(
            atPath: tempURL.path,
            contents: data,
            attributes: [.posixPermissions: existingMode]
        ) else {
            throw ConfigStoreError.encodingFailed("Could not create temporary file at \(tempURL.path)")
        }
        try? fm.setAttributes([.posixPermissions: existingMode], ofItemAtPath: tempURL.path)

        if fm.fileExists(atPath: resolvedURL.path) {
            _ = try fm.replaceItemAt(resolvedURL, withItemAt: tempURL, backupItemName: nil, options: [])
        } else {
            try fm.moveItem(at: tempURL, to: resolvedURL)
        }
        try? fm.setAttributes([.posixPermissions: existingMode], ofItemAtPath: resolvedURL.path)
    }

    /// Quarantines a corrupt metadata file instead of silently erasing its contents.
    public static func quarantineCorruptFile(_ url: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        let dest = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)")
        try? fm.moveItem(at: url, to: dest)
    }
}

/// Resolves MCP client configuration URLs against an injectable root home directory.
public struct ClientConfigRegistry: Sendable {
    public let homeDirectory: URL
    public let customOverrides: [MCPClientKind: URL]

    public init(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        customOverrides: [MCPClientKind: URL] = [:]
    ) {
        self.homeDirectory = homeDirectory
        self.customOverrides = customOverrides
    }

    public func configURL(for client: MCPClientKind) -> URL {
        if let override = customOverrides[client] {
            return override
        }
        return homeDirectory.appendingPathComponent(client.relativeConfigPath)
    }

    public var allClientURLs: [(MCPClientKind, URL)] {
        MCPClientKind.allCases.map { ($0, configURL(for: $0)) }
    }
}

/// Errors thrown during MCP config discovery, parsing, backup, or atomic writes.
public enum ConfigStoreError: Error, LocalizedError, Sendable {
    case rootNotDictionary(URL)
    case serverNotFound(String, MCPClientKind)
    case backupNotFound(URL)
    case backupPathOutsideRoot(URL)
    case corruptMetadataFile(URL)
    case clientHasParseError(MCPClientKind, String)
    case encodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .rootNotDictionary(url):
            "Expected a top-level JSON object in \(url.lastPathComponent)."
        case let .serverNotFound(name, client):
            "Server '\(name)' was not found in \(client.displayName)."
        case let .backupNotFound(url):
            "Backup file not found at \(url.path)."
        case let .backupPathOutsideRoot(url):
            "Refusing to read backup outside backup directory: \(url.path)."
        case let .corruptMetadataFile(url):
            "Metadata file \(url.lastPathComponent) was unreadable and has been quarantined."
        case let .clientHasParseError(client, msg):
            "\(client.displayName) config has a syntax error (\(msg)); fix or restore it before applying changes."
        case let .encodingFailed(detail):
            "Failed to encode JSON configuration: \(detail)"
        }
    }
}

/// Manages timestamped configuration backups (`0700`/`0600`) and one-click rollbacks.
public actor BackupManager {
    private static let logger = Logger(subsystem: "dev.danvega.switchboard", category: "BackupManager")
    private let backupsRoot: URL
    private let manifestURL: URL
    private let maxBackupsPerClient: Int

    public init(storageRoot: URL, maxBackupsPerClient: Int = 25) {
        self.backupsRoot = storageRoot.appendingPathComponent("backups", isDirectory: true)
        self.manifestURL = backupsRoot.appendingPathComponent("manifest.json")
        self.maxBackupsPerClient = maxBackupsPerClient
    }

    /// Creates a timestamped `0600` backup snapshot of `originalURL` before mutating it.
    /// Optionally scrubs migrated plaintext secret strings so they are not copied to disk backups.
    public func createBackup(
        for client: MCPClientKind,
        originalURL: URL,
        reason: String,
        scrubbingSecrets: [String] = [],
        protectBackupID: UUID? = nil
    ) throws -> ConfigBackup? {
        let fm = FileManager.default
        let resolvedOriginal = originalURL.resolvingSymlinksInPath()
        guard fm.fileExists(atPath: resolvedOriginal.path) else {
            return nil
        }

        let clientDir = backupsRoot.appendingPathComponent(client.rawValue, isDirectory: true)
        try SecureFileIO.ensurePrivateDirectory(backupsRoot)
        try SecureFileIO.ensurePrivateDirectory(clientDir)

        let formatter = Self.makeISOFormatter()
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let filename = "\(stamp)-\(UUID().uuidString.prefix(6)).json"
        let backupURL = clientDir.appendingPathComponent(filename)

        var data = try Data(contentsOf: resolvedOriginal)
        if !scrubbingSecrets.isEmpty, let text = String(data: data, encoding: .utf8) {
            let redactor = SecretRedactor(knownSecrets: scrubbingSecrets)
            let scrubbed = redactor.redact(text)
            if let scrubbedData = scrubbed.data(using: .utf8) {
                data = scrubbedData
            }
        }
        try SecureFileIO.writePrivateFile(data, to: backupURL)

        let record = ConfigBackup(
            client: client,
            originalPath: originalURL.path,
            backupPath: backupURL.path,
            createdAt: Date(),
            reason: reason,
            byteCount: data.count
        )

        var manifest = try loadManifestOrQuarantine()
        manifest.insert(record, at: 0)
        manifest = pruneOldBackups(manifest: manifest, for: client, protecting: protectBackupID)
        try saveManifest(manifest)
        return record
    }

    public func listBackups() -> [ConfigBackup] {
        (try? loadManifestOrQuarantine())?.sorted { $0.createdAt > $1.createdAt } ?? []
    }

    /// Restores a backup atomically back to its original file path:
    /// 1. Validates backup stays within `backupsRoot`.
    /// 2. Reads & validates backup JSON BEFORE creating the pre-restore safety snapshot (so pruning cannot delete it).
    /// 3. Propagates pre-restore backup errors when target exists.
    public func restore(_ backup: ConfigBackup) throws {
        let backupURL = try validatedBackupURL(for: backup)
        let targetURL = URL(fileURLWithPath: backup.originalPath)

        // Read and JSON-validate BEFORE creating pre-restore backup (prevents capacity-prune ENOENT).
        let data = try Data(contentsOf: backupURL)
        _ = try JSONSerialization.jsonObject(with: data, options: [.json5Allowed])

        if FileManager.default.fileExists(atPath: targetURL.path) {
            _ = try createBackup(
                for: backup.client,
                originalURL: targetURL,
                reason: "Pre-restore safety snapshot",
                protectBackupID: backup.id
            )
        }

        try SecureFileIO.writeAtomicallyPreservingSymlinkAndPermissions(data, to: targetURL)
    }

    public func readBackupContents(_ backup: ConfigBackup) throws -> String {
        let url = try validatedBackupURL(for: backup)
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func validatedBackupURL(for backup: ConfigBackup) throws -> URL {
        let canonicalRoot = backupsRoot.standardizedFileURL.resolvingSymlinksInPath().path
        let url = URL(fileURLWithPath: backup.backupPath).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(canonicalRoot + "/") else {
            throw ConfigStoreError.backupPathOutsideRoot(url)
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ConfigStoreError.backupNotFound(url)
        }
        return url
    }

    private func loadManifestOrQuarantine() throws -> [ConfigBackup] {
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            return []
        }
        let data = try Data(contentsOf: manifestURL)
        let decoder = Self.makeJSONDecoder()
        do {
            return try decoder.decode([ConfigBackup].self, from: data)
        } catch {
            Self.logger.error("Corrupt backup manifest; quarantining: \(error.localizedDescription, privacy: .public)")
            SecureFileIO.quarantineCorruptFile(manifestURL)
            return []
        }
    }

    private func saveManifest(_ records: [ConfigBackup]) throws {
        let encoder = Self.makeJSONEncoder()
        let data = try encoder.encode(records)
        try SecureFileIO.writePrivateFile(data, to: manifestURL)
    }

    private func pruneOldBackups(
        manifest: [ConfigBackup],
        for client: MCPClientKind,
        protecting protectedID: UUID?
    ) -> [ConfigBackup] {
        var keptForClient = 0
        var result: [ConfigBackup] = []
        for entry in manifest {
            if entry.client == client {
                if keptForClient < maxBackupsPerClient || entry.id == protectedID {
                    result.append(entry)
                    keptForClient += 1
                } else {
                    try? FileManager.default.removeItem(atPath: entry.backupPath)
                }
            } else {
                result.append(entry)
            }
        }
        return result
    }

    private static func makeISOFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    private static func makeJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, enc in
            var container = enc.singleValueContainer()
            try container.encode(Self.makeISOFormatter().string(from: date))
        }
        return encoder
    }

    private static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { dec in
            let container = try dec.singleValueContainer()
            let str = try container.decode(String.self)
            if let fractional = Self.makeISOFormatter().date(from: str) {
                return fractional
            }
            let fallback = ISO8601DateFormatter()
            if let plain = fallback.date(from: str) {
                return plain
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(str)")
        }
        return decoder
    }
}
