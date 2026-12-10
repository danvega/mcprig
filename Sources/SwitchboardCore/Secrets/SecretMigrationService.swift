import Foundation

/// Preview of a single client config change before migrating plaintext secrets to Keychain.
public struct SecretMigrationPreview: Sendable, Identifiable, Equatable {
    public struct ClientDiff: Sendable, Identifiable, Equatable {
        public var id: MCPClientKind { client }
        public let client: MCPClientKind
        public let configPath: String
        public let diffLines: [ConfigDiffLine]
        public let serversToWrap: [String]
    }

    public let id: UUID
    public let findingsToMigrate: [SecretFinding]
    public let skippedFindings: [SecretFinding]
    public let clientDiffs: [ClientDiff]
    public let proxyBinaryExecutable: Bool

    public init(
        id: UUID = UUID(),
        findingsToMigrate: [SecretFinding],
        skippedFindings: [SecretFinding],
        clientDiffs: [ClientDiff],
        proxyBinaryExecutable: Bool
    ) {
        self.id = id
        self.findingsToMigrate = findingsToMigrate
        self.skippedFindings = skippedFindings
        self.clientDiffs = clientDiffs
        self.proxyBinaryExecutable = proxyBinaryExecutable
    }
}

/// Migrates plaintext secrets into Keychain and wraps/unwraps stdio MCP servers with `switchboard-proxy`.
public struct SecretMigrationService: Sendable {
    public let configStore: ConfigDocumentStore
    public let secretStore: any SecretStore
    public let proxyBinaryPath: String

    public init(
        configStore: ConfigDocumentStore,
        secretStore: any SecretStore,
        proxyBinaryPath: String
    ) {
        self.configStore = configStore
        self.secretStore = secretStore
        self.proxyBinaryPath = proxyBinaryPath
    }

    /// Generates a redacted preview of all client config changes prior to migrating secrets.
    public func previewMigration(for findings: [SecretFinding]) async throws -> SecretMigrationPreview {
        let migratable = findings.filter { !$0.isKeychainReference && $0.location == .environmentVariable }
        let skipped = findings.filter { !$0.isKeychainReference && $0.location != .environmentVariable }

        let grouped = Dictionary(grouping: migratable, by: \.client)
        var diffs: [SecretMigrationPreview.ClientDiff] = []

        for client in grouped.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            let clientFindings = grouped[client] ?? []
            let snapshot = await configStore.readClient(client)
            var servers = snapshot.servers
            var rawSecretsToRedact: [String] = []
            var wrappedNames = Set<String>()

            for finding in clientFindings {
                guard let idx = servers.firstIndex(where: { $0.name == finding.serverName }),
                      let rawValue = servers[idx].env[finding.key] else {
                    continue
                }
                rawSecretsToRedact.append(rawValue)
                servers[idx].env[finding.key] = KeychainReference.makeReference(
                    client: client,
                    serverName: finding.serverName,
                    key: finding.key
                )
                if !servers[idx].isWrappedByProxy, case .stdio = servers[idx].transport {
                    servers[idx] = wrapWithProxy(servers[idx])
                    wrappedNames.insert(finding.serverName)
                }
            }

            let rendered = try await configStore.renderUpdatedJSON(for: client, servers: servers)
            let redactor = SecretRedactor(knownSecrets: rawSecretsToRedact)
            let rawHunks = ConfigDocumentStore.computeUnifiedHunks(oldJSON: rendered.oldJSON, newJSON: rendered.newJSON)
            let redactedHunks = rawHunks.map {
                ConfigDiffLine(id: $0.id, kind: $0.kind, text: redactor.redact($0.text))
            }

            diffs.append(
                SecretMigrationPreview.ClientDiff(
                    client: client,
                    configPath: snapshot.configURL.path,
                    diffLines: redactedHunks,
                    serversToWrap: wrappedNames.sorted()
                )
            )
        }

        return SecretMigrationPreview(
            findingsToMigrate: migratable,
            skippedFindings: skipped,
            clientDiffs: diffs,
            proxyBinaryExecutable: ExecutableResolver.isValidExecutable(atPath: proxyBinaryPath)
        )
    }

    /// Moves a single plaintext environment variable secret into Keychain, scrubs the raw secret from
    /// the backup snapshot, replaces it with a `keychain://` reference, and routes via `switchboard-proxy`.
    public func migrateEnvSecretToKeychain(
        client: MCPClientKind,
        serverName: String,
        envKey: String
    ) async throws -> (updatedServer: MCPServerConfig, backup: ConfigBackup?) {
        let finding = SecretFinding(
            client: client,
            serverName: serverName,
            key: envKey,
            location: .environmentVariable,
            maskedPreview: "",
            reason: "",
            isKeychainReference: false
        )
        let (servers, backup) = try await migrateClientEnvSecrets(client: client, findings: [finding])
        guard let updated = servers.first(where: { $0.name == serverName }) else {
            throw ConfigStoreError.serverNotFound(serverName, client)
        }
        return (updated, backup)
    }

    /// Batches all env secret migrations for a single client into one atomic backup + write,
    /// scrubbing migrated raw secret strings from the backup file so plaintext tokens leave disk completely.
    public func migrateClientEnvSecrets(
        client: MCPClientKind,
        findings: [SecretFinding]
    ) async throws -> (servers: [MCPServerConfig], backup: ConfigBackup?) {
        let envFindings = findings.filter { $0.client == client && $0.location == .environmentVariable }
        let snapshot = await configStore.readClient(client)
        if let parseError = snapshot.parseError {
            throw ConfigStoreError.clientHasParseError(client, parseError)
        }

        var servers = snapshot.servers
        var migratedRawValues: [String] = []
        var migratedKeys: [String] = []

        for finding in envFindings {
            guard let index = servers.firstIndex(where: { $0.name == finding.serverName }) else {
                throw ConfigStoreError.serverNotFound(finding.serverName, client)
            }
            var server = servers[index]
            guard let rawValue = server.env[finding.key], !rawValue.isEmpty else {
                throw ConfigStoreError.serverNotFound("\(finding.serverName).\(finding.key)", client)
            }

            let reference = KeychainReference.makeReference(
                client: client,
                serverName: finding.serverName,
                key: finding.key
            )
            if let account = KeychainReference.accountName(fromReference: reference),
               !KeychainReference.isReference(rawValue) {
                try secretStore.setSecret(rawValue, account: account)
                migratedRawValues.append(rawValue)
            }

            server.env[finding.key] = reference
            server = wrapWithProxy(server)
            servers[index] = server
            migratedKeys.append("\(finding.serverName).\(finding.key)")
        }

        let summary = migratedKeys.count == 1
            ? "Migrated \(migratedKeys[0]) to macOS Keychain"
            : "Migrated \(migratedKeys.count) secrets to macOS Keychain"

        let backup = try await configStore.saveServers(
            servers,
            for: client,
            reason: summary,
            scrubbingSecrets: migratedRawValues
        )
        return (servers, backup)
    }

    /// Wraps a stdio MCP server in `switchboard-proxy` idempotently (enabling live traffic inspection).
    public func wrapWithProxy(_ server: MCPServerConfig) -> MCPServerConfig {
        guard case let .stdio(command, args) = server.transport else {
            return server
        }
        if server.isWrappedByProxy {
            return server
        }
        var updated = server
        updated.originalCommand = command
        updated.originalArgs = args
        updated.isWrappedByProxy = true
        updated.transport = .stdio(
            command: proxyBinaryPath,
            args: ["--server", server.name, "--", command] + args
        )
        return updated
    }

    /// Unwraps a proxied stdio server back to its original command and arguments.
    public func unwrapProxy(_ server: MCPServerConfig) -> MCPServerConfig {
        guard server.isWrappedByProxy, let originalCommand = server.originalCommand else {
            return server
        }
        var updated = server
        updated.transport = .stdio(command: originalCommand, args: server.originalArgs ?? [])
        updated.isWrappedByProxy = false
        updated.originalCommand = nil
        updated.originalArgs = nil
        return updated
    }

    /// Toggles proxy wrapping for a single server atomically.
    /// Blocks unwrapping when `keychain://` references exist unless `allowBreakingKeychainRefs` is true.
    public func setProxyWrapped(
        _ wrapped: Bool,
        client: MCPClientKind,
        serverName: String,
        allowBreakingKeychainRefs: Bool = false
    ) async throws -> (updatedServer: MCPServerConfig, backup: ConfigBackup?) {
        let action = wrapped ? "Enabled" : "Disabled"
        let (servers, backup) = try await configStore.mutateClient(
            client,
            reason: "\(action) Switchboard proxy on \(serverName)"
        ) { current in
            var copy = current
            guard let index = copy.firstIndex(where: { $0.name == serverName }) else {
                throw ConfigStoreError.serverNotFound(serverName, client)
            }
            if !wrapped && copy[index].hasKeychainReferences && !allowBreakingKeychainRefs {
                throw MCPProxyError.unwrapBlockedByKeychainReferences(serverName)
            }
            copy[index] = wrapped ? self.wrapWithProxy(copy[index]) : self.unwrapProxy(copy[index])
            return copy
        }
        guard let updated = servers.first(where: { $0.name == serverName }) else {
            throw ConfigStoreError.serverNotFound(serverName, client)
        }
        return (updated, backup)
    }

    /// Resolves any `keychain://switchboard/...` references strictly in memory.
    /// Fails closed (throws `MCPProxyError.missingKeychainSecret`) if any referenced secret is absent.
    public static func resolveEnvironment(
        _ env: [String: String],
        using store: any SecretStore
    ) throws -> (resolved: [String: String], injectedSecrets: [String]) {
        var resolved = env
        var secrets: [String] = []

        for (key, value) in env {
            if let account = KeychainReference.accountName(fromReference: value) {
                guard let secret = try store.getSecret(account: account) else {
                    throw MCPProxyError.missingKeychainSecret(account)
                }
                resolved[key] = secret
                secrets.append(secret)
            } else if SecretDetector.isSensitiveEnvPair(key: key, value: value) {
                // Also include plaintext sensitive env values so proxy logs/stderr redact them too.
                secrets.append(value)
            }
        }
        return (resolved, secrets)
    }
}
