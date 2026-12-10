import Foundation

/// A secret-free, Git-committable Team Profile Bundle where sensitive env/header values
/// are replaced with `${keychain:<KEY>}` placeholders so teammates import safely into their own Keychain.
public struct TeamProfileBundle: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(name)-\(Int(exportedAt.timeIntervalSince1970))" }
    public struct BundleServer: Codable, Equatable, Sendable, Identifiable {
        public var id: String { name }
        public let name: String
        public let transport: MCPTransport
        public let env: [String: String]

        public init(name: String, transport: MCPTransport, env: [String: String]) {
            self.name = name
            self.transport = transport
            self.env = env
        }
    }

    public struct RequiredSecretSpec: Codable, Equatable, Sendable, Identifiable {
        public var id: String { "\(serverName)/\(envKey)" }
        public let serverName: String
        public let envKey: String
        public let placeholder: String

        public init(serverName: String, envKey: String, placeholder: String) {
            self.serverName = serverName
            self.envKey = envKey
            self.placeholder = placeholder
        }
    }

    public let schemaVersion: Int
    public let name: String
    public let description: String
    public let exportedAt: Date
    public let servers: [BundleServer]
    public let requiredSecrets: [RequiredSecretSpec]

    public init(
        schemaVersion: Int = 1,
        name: String,
        description: String,
        exportedAt: Date = Date(),
        servers: [BundleServer],
        requiredSecrets: [RequiredSecretSpec]
    ) {
        self.schemaVersion = schemaVersion
        self.name = name
        self.description = description
        self.exportedAt = exportedAt
        self.servers = servers
        self.requiredSecrets = requiredSecrets
    }
}

/// Exports secret-free Team Profile Bundles and imports them cleanly into macOS Keychain + selected MCP clients.
public enum ProfileBundleService {
    public static func exportBundle(
        name: String,
        description: String,
        servers: [MCPServerConfig]
    ) -> TeamProfileBundle {
        var seenNames = Set<String>()
        var bundleServers: [TeamProfileBundle.BundleServer] = []
        var requiredSecrets: [TeamProfileBundle.RequiredSecretSpec] = []

        for server in servers where !seenNames.contains(server.name) {
            seenNames.insert(server.name)
            var sanitizedEnv: [String: String] = [:]
            for (key, value) in server.env {
                if KeychainReference.isReference(value) || SecretDetector.isSensitiveEnvPair(key: key, value: value) {
                    let placeholder = "${keychain:\(server.name)/\(key)}"
                    sanitizedEnv[key] = placeholder
                    requiredSecrets.append(.init(serverName: server.name, envKey: key, placeholder: placeholder))
                } else {
                    sanitizedEnv[key] = value
                }
            }

            let sanitizedTransport: MCPTransport
            switch server.transport {
            case .stdio:
                sanitizedTransport = .stdio(
                    command: server.effectiveCommand ?? "",
                    args: server.effectiveArgs
                )
            case let .http(url, headers, fieldName):
                var cleanHeaders: [String: String] = [:]
                for (hKey, hVal) in headers {
                    let isBearerRef = hVal.hasPrefix("Bearer ")
                        && KeychainReference.isReference(String(hVal.dropFirst("Bearer ".count)))
                    let isSensitive = KeychainReference.isReference(hVal)
                        || isBearerRef
                        || SecretDetector.isSensitiveEnvPair(key: hKey, value: hVal)
                    if isSensitive {
                        let placeholder = "${keychain:\(server.name)/\(hKey)}"
                        cleanHeaders[hKey] = hVal.hasPrefix("Bearer ") ? "Bearer \(placeholder)" : placeholder
                        requiredSecrets.append(.init(serverName: server.name, envKey: hKey, placeholder: placeholder))
                    } else {
                        cleanHeaders[hKey] = hVal
                    }
                }
                sanitizedTransport = .http(url: url, headers: cleanHeaders, urlFieldName: fieldName)
            }

            bundleServers.append(.init(name: server.name, transport: sanitizedTransport, env: sanitizedEnv))
        }

        return TeamProfileBundle(
            name: name,
            description: description,
            servers: bundleServers,
            requiredSecrets: requiredSecrets
        )
    }

    public static func encodeJSON(_ bundle: TeamProfileBundle) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(bundle)
    }

    public static func decodeJSON(_ data: Data) throws -> TeamProfileBundle {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(TeamProfileBundle.self, from: data)
    }

    // Imports a Team Profile Bundle into `targetClients`, storing all provided secrets directly in `secretStore`.
    // swiftlint:disable:next function_parameter_count
    public static func importBundle(
        _ bundle: TeamProfileBundle,
        secretValues: [String: String],
        targetClients: [MCPClientKind],
        configStore: ConfigDocumentStore,
        secretStore: any SecretStore,
        proxyBinaryPath: String
    ) async throws -> Int {
        let manager = ServerManagementService(
            configStore: configStore,
            secretStore: secretStore,
            proxyBinaryPath: proxyBinaryPath
        )
        var installedCount = 0

        for client in targetClients {
            for bServer in bundle.servers {
                var plainEnv: [String: String] = [:]
                var directSecrets: [String: String] = [:]
                for (key, val) in bServer.env {
                    if val.hasPrefix("${keychain:") && val.hasSuffix("}") {
                        let specID = "\(bServer.name)/\(key)"
                        if let provided = secretValues[specID], !provided.isEmpty {
                            directSecrets[key] = provided
                        } else {
                            plainEnv[key] = KeychainReference.makeReference(serverName: bServer.name, key: key)
                        }
                    } else {
                        plainEnv[key] = val
                    }
                }

                var transport = bServer.transport
                if case let .http(url, headers, fieldName) = transport {
                    var resolvedHeaders: [String: String] = [:]
                    for (hKey, hVal) in headers {
                        if hVal.contains("${keychain:") {
                            let specID = "\(bServer.name)/\(hKey)"
                            let ref = KeychainReference.makeReference(serverName: bServer.name, key: hKey)
                            let acct = KeychainReference.accountName(fromReference: ref) ?? specID
                            if let provided = secretValues[specID], !provided.isEmpty {
                                try secretStore.setSecret(provided, account: acct)
                            }
                            resolvedHeaders[hKey] = hVal.hasPrefix("Bearer ") ? "Bearer \(ref)" : ref
                        } else {
                            resolvedHeaders[hKey] = hVal
                        }
                    }
                    transport = .http(url: url, headers: resolvedHeaders, urlFieldName: fieldName)
                }

                let model = MCPServerConfig(
                    name: bServer.name,
                    client: client,
                    transport: transport,
                    env: plainEnv,
                    enabled: true
                )
                _ = try await manager.upsertServer(model, directKeychainEnvSecrets: directSecrets)
                installedCount += 1
            }
        }
        return installedCount
    }
}
