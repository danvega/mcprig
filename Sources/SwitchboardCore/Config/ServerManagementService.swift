import Foundation

/// High-level server CRUD and cross-client synchronization service.
/// Supports creating/editing servers (with direct Keychain secret entry so raw tokens never touch disk,
/// preserving proxy wrapping on edits, and scrubbing pre-edit plaintext secrets from backups),
/// deleting servers with automatic backups, and copying servers across all 7 MCP client schemas.
public struct ServerManagementService: Sendable {
    public struct CopySummary: Sendable, Equatable {
        public let copiedToClients: [MCPClientKind]
        public let skippedExistingClients: [MCPClientKind]
        public let backups: [ConfigBackup]
    }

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

    /// Creates or updates an MCP server entry atomically with timestamped backup.
    /// Any key/value pairs in `directKeychainEnvSecrets` are stored straight into Keychain
    /// and written to config as `keychain://` references (wrapping stdio servers automatically
    /// and scrubbing prior plaintext values from the backup snapshot).
    public func upsertServer(
        _ server: MCPServerConfig,
        directKeychainEnvSecrets: [String: String] = [:],
        preserveProxyWrap: Bool = false
    ) async throws -> (server: MCPServerConfig, backup: ConfigBackup?) {
        var prepared = server
        var secretsToScrub: [String] = []
        var shouldWrap = preserveProxyWrap

        // Capture any previously stored plaintext secrets on the existing server so backups are scrubbed.
        let existingSnap = await configStore.readClient(server.client)
        if let prev = existingSnap.servers.first(where: { $0.name == server.name }) {
            if prev.isWrappedByProxy { shouldWrap = true }
            for key in directKeychainEnvSecrets.keys {
                if let oldPlain = prev.env[key], !KeychainReference.isReference(oldPlain) {
                    secretsToScrub.append(oldPlain)
                }
            }
        }

        for (envKey, secretValue) in directKeychainEnvSecrets where !secretValue.isEmpty {
            let ref = KeychainReference.makeReference(
                client: server.client,
                serverName: server.name,
                key: envKey
            )
            if let account = KeychainReference.accountName(fromReference: ref) {
                try secretStore.setSecret(secretValue, account: account)
                prepared.env[envKey] = ref
                secretsToScrub.append(secretValue)
                shouldWrap = true
            }
        }

        let needsProxyWrap = shouldWrap || prepared.hasKeychainReferences
        if case .stdio = prepared.transport, needsProxyWrap, !prepared.isWrappedByProxy {
            let migrator = SecretMigrationService(
                configStore: configStore,
                secretStore: secretStore,
                proxyBinaryPath: proxyBinaryPath
            )
            prepared = migrator.wrapWithProxy(prepared)
        }

        let finalServer = prepared
        let (_, backup) = try await configStore.mutateClient(
            finalServer.client,
            reason: "Saved server '\(finalServer.name)'",
            scrubbingSecrets: secretsToScrub
        ) { current in
            var copy = current
            if let idx = copy.firstIndex(where: { $0.name == finalServer.name }) {
                copy[idx] = finalServer
            } else {
                copy.append(finalServer)
            }
            copy.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return copy
        }
        return (finalServer, backup)
    }

    /// Removes a server entry atomically after creating a timestamped backup.
    @discardableResult
    public func deleteServer(named name: String, from client: MCPClientKind) async throws -> ConfigBackup? {
        let (_, backup) = try await configStore.mutateClient(
            client,
            reason: "Deleted server '\(name)'"
        ) { current in
            guard current.contains(where: { $0.name == name }) else {
                throw ConfigStoreError.serverNotFound(name, client)
            }
            return current.filter { $0.name != name }
        }
        return backup
    }

    /// Copies a server configuration to one or more other MCP clients:
    /// 1. Pre-validates ALL destination clients have zero parse errors before writing any file.
    /// 2. Clones client-scoped Keychain references (both stdio `env` and `.http` `headers`), failing closed if missing.
    /// 3. Automatically adapts JSON schemas (`mcpServers`, VS Code `servers`, Zed `context_servers`).
    public func copyServer(
        _ source: MCPServerConfig,
        to targetClients: [MCPClientKind],
        overwriteExisting: Bool = false
    ) async throws -> CopySummary {
        let destinations = targetClients.filter { $0 != source.client }

        // Pre-flight validation across all target clients before mutating any file.
        var snapshotsByClient: [MCPClientKind: MCPClientSnapshot] = [:]
        for target in destinations {
            let snap = await configStore.readClient(target)
            if let err = snap.parseError {
                throw ConfigStoreError.clientHasParseError(target, err)
            }
            snapshotsByClient[target] = snap
        }

        var copied: [MCPClientKind] = []
        var skipped: [MCPClientKind] = []
        var backups: [ConfigBackup] = []

        for target in destinations {
            let snap = snapshotsByClient[target]
            if !overwriteExisting && snap?.servers.contains(where: { $0.name == source.name }) == true {
                skipped.append(target)
                continue
            }

            let clonedEnv = try cloneKeychainMap(source.env, serverName: source.name, targetClient: target)
            let clonedTransport = try cloneTransportKeychainHeaders(
                source.transport,
                serverName: source.name,
                targetClient: target
            )

            let cloned = MCPServerConfig(
                name: source.name,
                client: target,
                transport: clonedTransport,
                env: clonedEnv,
                enabled: source.enabled,
                isWrappedByProxy: source.isWrappedByProxy,
                originalCommand: source.originalCommand,
                originalArgs: source.originalArgs,
                estimatedSchemaTokens: source.estimatedSchemaTokens
            )

            let (_, backup) = try await configStore.mutateClient(
                target,
                reason: "Copied '\(source.name)' from \(source.client.displayName)"
            ) { current in
                var next = current
                if let idx = next.firstIndex(where: { $0.name == cloned.name }) {
                    next[idx] = cloned
                } else {
                    next.append(cloned)
                }
                next.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                return next
            }
            if let backup { backups.append(backup) }
            copied.append(target)
        }

        return CopySummary(copiedToClients: copied, skippedExistingClients: skipped, backups: backups)
    }

    private func cloneKeychainMap(
        _ map: [String: String],
        serverName: String,
        targetClient: MCPClientKind
    ) throws -> [String: String] {
        var out = map
        for (key, value) in map {
            let hasBearerPrefix = value.hasPrefix("Bearer ")
            let candidate = hasBearerPrefix ? String(value.dropFirst("Bearer ".count)) : value
            guard let srcAccount = KeychainReference.accountName(fromReference: candidate) else {
                continue
            }
            guard let secretVal = try secretStore.getSecret(account: srcAccount) else {
                throw MCPProxyError.missingKeychainSecret(srcAccount)
            }
            let targetRef = KeychainReference.makeReference(
                client: targetClient,
                serverName: serverName,
                key: key
            )
            if let targetAccount = KeychainReference.accountName(fromReference: targetRef) {
                try secretStore.setSecret(secretVal, account: targetAccount)
                out[key] = hasBearerPrefix ? "Bearer \(targetRef)" : targetRef
            }
        }
        return out
    }

    private func cloneTransportKeychainHeaders(
        _ transport: MCPTransport,
        serverName: String,
        targetClient: MCPClientKind
    ) throws -> MCPTransport {
        guard case let .http(url, headers, urlFieldName) = transport else {
            return transport
        }
        let clonedHeaders = try cloneKeychainMap(headers, serverName: serverName, targetClient: targetClient)
        return .http(url: url, headers: clonedHeaders, urlFieldName: urlFieldName)
    }
}
