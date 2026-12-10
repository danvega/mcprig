import Foundation
import OSLog

/// Actor-isolated store that discovers and losslessly mutates MCP client JSON/JSON5 configs.
/// Preserves unknown top-level keys, unrecognized server schemas, symlinks, and POSIX permissions.
public actor ConfigDocumentStore {
    private static let logger = Logger(subsystem: "dev.danvega.mcprig", category: "ConfigDocumentStore")
    private static let disabledStashKey = "_mcprigDisabledServers"
    private static let proxyBinaryNames: Set<String> = ["mcprig-proxy", "switchboard-proxy"]

    public let registry: ClientConfigRegistry
    public let backupManager: BackupManager

    public init(registry: ClientConfigRegistry, backupManager: BackupManager) {
        self.registry = registry
        self.backupManager = backupManager
    }

    /// Scans all supported MCP clients off the main actor.
    public func discoverAll() -> [MCPClientSnapshot] {
        registry.allClientURLs.map { client, url in
            readClient(client, at: url)
        }
    }

    /// Reads and parses a single client configuration file (JSON / JSON5) without mutating disk.
    public func readClient(_ client: MCPClientKind, at url: URL? = nil) -> MCPClientSnapshot {
        let targetURL = url ?? registry.configURL(for: client)
        guard FileManager.default.fileExists(atPath: targetURL.path) else {
            return MCPClientSnapshot(client: client, configURL: targetURL, exists: false)
        }

        do {
            let data = try Data(contentsOf: targetURL)
            if Self.isWhitespaceOnly(data) {
                return MCPClientSnapshot(
                    client: client,
                    configURL: targetURL,
                    exists: true,
                    servers: [],
                    containsJSONComments: false
                )
            }
            if client.usesTOML {
                // swiftlint:disable:next optional_data_string_conversion
                let text = String(decoding: data, as: UTF8.self)
                let servers = CodexTOMLCodec.parseServers(from: text, client: client)
                return MCPClientSnapshot(
                    client: client,
                    configURL: targetURL,
                    exists: true,
                    servers: servers,
                    containsJSONComments: false
                )
            }
            let hasComments = Self.detectJSONComments(in: data)
            guard let root = try JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) as? [String: Any] else {
                return MCPClientSnapshot(
                    client: client,
                    configURL: targetURL,
                    exists: true,
                    parseError: ConfigStoreError.rootNotDictionary(targetURL).localizedDescription,
                    containsJSONComments: hasComments
                )
            }

            var seenNames = Set<String>()
            var servers: [MCPServerConfig] = []

            if let activeMap = root[client.jsonServersKey] as? [String: Any] {
                for (name, value) in activeMap {
                    if let dict = value as? [String: Any],
                       let parsed = parseServer(name: name, client: client, dict: dict, enabled: true) {
                        servers.append(parsed)
                        seenNames.insert(name)
                    }
                }
            }

            if let disabledMap = root[Self.disabledStashKey] as? [String: Any] {
                for (name, value) in disabledMap where !seenNames.contains(name) {
                    if let dict = value as? [String: Any],
                       let parsed = parseServer(name: name, client: client, dict: dict, enabled: false) {
                        servers.append(parsed)
                        seenNames.insert(name)
                    }
                }
            }

            servers.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            return MCPClientSnapshot(
                client: client,
                configURL: targetURL,
                exists: true,
                servers: servers,
                containsJSONComments: hasComments
            )
        } catch {
            let detail = Self.detailedParseError(from: error)
            Self.logger.error("Failed reading \(client.rawValue, privacy: .public): \(detail, privacy: .public)")
            return MCPClientSnapshot(
                client: client,
                configURL: targetURL,
                exists: true,
                parseError: detail
            )
        }
    }

    /// Atomic read-modify-write helper preventing lost updates under concurrent UI actions.
    @discardableResult
    public func mutateClient(
        _ client: MCPClientKind,
        reason: String,
        scrubbingSecrets: [String] = [],
        at url: URL? = nil,
        transform: @Sendable ([MCPServerConfig]) throws -> [MCPServerConfig]
    ) async throws -> (servers: [MCPServerConfig], backup: ConfigBackup?) {
        let snapshot = readClient(client, at: url)
        if let parseError = snapshot.parseError {
            throw ConfigStoreError.clientHasParseError(client, parseError)
        }
        let updated = try transform(snapshot.servers)
        let backup = try await saveServers(
            updated,
            for: client,
            reason: reason,
            scrubbingSecrets: scrubbingSecrets,
            at: url
        )
        return (updated, backup)
    }

    /// Renders the updated JSON string without mutating disk (for diff previews).
    /// Unrecognized server entries (e.g., Zed extension settings-only entries) are preserved intact.
    public func renderUpdatedJSON(
        for client: MCPClientKind,
        servers: [MCPServerConfig],
        at url: URL? = nil
    ) throws -> (oldJSON: String, newJSON: String) {
        let targetURL = url ?? registry.configURL(for: client)
        if client.usesTOML {
            let existing = (try? String(contentsOf: targetURL, encoding: .utf8)) ?? ""
            let updated = CodexTOMLCodec.renderUpdatedTOML(existingTOML: existing, servers: servers)
            return (existing, updated)
        }
        var root: [String: Any] = [:]
        var oldJSON = "{}\n"

        if FileManager.default.fileExists(atPath: targetURL.path) {
            let data = try Data(contentsOf: targetURL)
            if !Self.isWhitespaceOnly(data) {
                oldJSON = String(data: data, encoding: .utf8) ?? "{}\n"
                guard let parsed = try JSONSerialization.jsonObject(with: data, options: [.json5Allowed]) as? [String: Any] else {
                    throw ConfigStoreError.rootNotDictionary(targetURL)
                }
                root = parsed
            }
        }

        let existingActive = (root[client.jsonServersKey] as? [String: Any]) ?? [:]
        let existingDisabled = (root[Self.disabledStashKey] as? [String: Any]) ?? [:]
        let managedNames = Set(servers.map(\.name))

        var nextActive: [String: Any] = [:]
        var nextDisabled: [String: Any] = [:]

        // Carry forward any unrecognized server entries so MCP Rig never deletes unknown schemas.
        for (name, rawValue) in existingActive where !managedNames.contains(name) {
            if let dict = rawValue as? [String: Any],
               parseServer(name: name, client: client, dict: dict, enabled: true) == nil {
                nextActive[name] = rawValue
            }
        }
        for (name, rawValue) in existingDisabled where !managedNames.contains(name) {
            if let dict = rawValue as? [String: Any],
               parseServer(name: name, client: client, dict: dict, enabled: false) == nil {
                nextDisabled[name] = rawValue
            }
        }

        for server in servers {
            let existing = (existingActive[server.name] as? [String: Any])
                ?? (existingDisabled[server.name] as? [String: Any])
                ?? [:]
            let serialized = serializeServer(server, client: client, preserving: existing)
            if server.enabled {
                nextActive[server.name] = serialized
            } else {
                nextDisabled[server.name] = serialized
            }
        }

        root[client.jsonServersKey] = nextActive
        if nextDisabled.isEmpty {
            root.removeValue(forKey: Self.disabledStashKey)
        } else {
            root[Self.disabledStashKey] = nextDisabled
        }

        let newData = try encodePrettyJSON(root)
        guard let newJSON = String(data: newData, encoding: .utf8) else {
            throw ConfigStoreError.encodingFailed("UTF-8 conversion failed")
        }
        return (oldJSON, newJSON)
    }

    /// Atomically updates a client configuration after creating a timestamped backup.
    @discardableResult
    public func saveServers(
        _ servers: [MCPServerConfig],
        for client: MCPClientKind,
        reason: String,
        scrubbingSecrets: [String] = [],
        at url: URL? = nil
    ) async throws -> ConfigBackup? {
        let targetURL = url ?? registry.configURL(for: client)
        let (_, newJSON) = try renderUpdatedJSON(for: client, servers: servers, at: targetURL)
        guard let data = newJSON.data(using: .utf8) else {
            throw ConfigStoreError.encodingFailed("UTF-8 encoding failed")
        }

        if !client.usesTOML {
            _ = try JSONSerialization.jsonObject(with: data)
        }

        let backup = try await backupManager.createBackup(
            for: client,
            originalURL: targetURL,
            reason: reason,
            scrubbingSecrets: scrubbingSecrets
        )

        try SecureFileIO.writeAtomicallyPreservingSymlinkAndPermissions(data, to: targetURL)
        Self.logger.info("Saved \(servers.count) servers for \(client.rawValue, privacy: .public)")
        return backup
    }

    // MARK: - Private Parsing & Serialization

    private func parseServer(
        name: String,
        client: MCPClientKind,
        dict: [String: Any],
        enabled: Bool
    ) -> MCPServerConfig? {
        let isExplicitlyDisabled = (dict["disabled"] as? Bool) == true
        let finalEnabled = enabled && !isExplicitlyDisabled

        // HTTP / SSE transport (track exact key name: `url` vs `serverUrl`)
        if let url = dict["url"] as? String, !url.isEmpty {
            return makeHTTPServer(name: name, client: client, dict: dict, url: url, urlKey: "url", enabled: finalEnabled)
        }
        if let url = dict["serverUrl"] as? String, !url.isEmpty {
            return makeHTTPServer(name: name, client: client, dict: dict, url: url, urlKey: "serverUrl", enabled: finalEnabled)
        }

        // Zed nested `command: { path, args, env }` format
        if client.usesNestedCommandObject, let cmdObj = dict["command"] as? [String: Any],
           let path = cmdObj["path"] as? String, !path.isEmpty {
            let args = coerceStringArray(cmdObj["args"])
            let env = coerceStringMap(cmdObj["env"] ?? dict["env"])
            let transport = MCPTransport.stdio(command: path, args: args)
            return buildStdioServer(name: name, client: client, transport: transport, env: env, enabled: finalEnabled)
        }

        // Standard stdio `{ command, args, env }` format
        if let command = dict["command"] as? String, !command.isEmpty {
            let args = coerceStringArray(dict["args"])
            let env = coerceStringMap(dict["env"])
            let transport = MCPTransport.stdio(command: command, args: args)
            return buildStdioServer(name: name, client: client, transport: transport, env: env, enabled: finalEnabled)
        }

        return nil
    }

    // swiftlint:disable:next function_parameter_count
    private func makeHTTPServer(
        name: String,
        client: MCPClientKind,
        dict: [String: Any],
        url: String,
        urlKey: String,
        enabled: Bool
    ) -> MCPServerConfig {
        let headers = coerceStringMap(dict["headers"])
        let env = coerceStringMap(dict["env"])
        return MCPServerConfig(
            name: name,
            client: client,
            transport: .http(url: url, headers: headers, urlFieldName: urlKey),
            env: env,
            enabled: enabled,
            estimatedSchemaTokens: TokenEstimator.defaultServerEstimate(name: name)
        )
    }

    private func buildStdioServer(
        name: String,
        client: MCPClientKind,
        transport: MCPTransport,
        env: [String: String],
        enabled: Bool
    ) -> MCPServerConfig {
        guard case let .stdio(command, args) = transport else {
            return MCPServerConfig(name: name, client: client, transport: transport, env: env, enabled: enabled)
        }
        let wrappedInfo = unwrapProxyInvocation(command: command, args: args)
        return MCPServerConfig(
            name: name,
            client: client,
            transport: transport,
            env: env,
            enabled: enabled,
            isWrappedByProxy: wrappedInfo != nil,
            originalCommand: wrappedInfo?.command,
            originalArgs: wrappedInfo?.args,
            estimatedSchemaTokens: TokenEstimator.defaultServerEstimate(name: name)
        )
    }

    /// Safely skips flag-value pairs (`--server <val>`, `--trace-log <val>`) before locating `--`.
    private func unwrapProxyInvocation(command: String, args: [String]) -> (command: String, args: [String])? {
        let base = URL(fileURLWithPath: command).lastPathComponent
        guard Self.proxyBinaryNames.contains(base) else { return nil }

        let valueFlags: Set<String> = ["--server", "--trace-log", "--test-secrets-json"]
        var idx = 0
        while idx < args.count {
            let token = args[idx]
            if token == "--" {
                guard idx + 1 < args.count else { return nil }
                return (args[idx + 1], Array(args[(idx + 2)...]))
            }
            idx += valueFlags.contains(token) ? 2 : 1
        }
        return nil
    }
}

extension ConfigDocumentStore {
    func serializeServer(
        _ server: MCPServerConfig,
        client: MCPClientKind,
        preserving existing: [String: Any]
    ) -> [String: Any] {
        var result = existing
        result.removeValue(forKey: "disabled")

        switch server.transport {
        case let .stdio(command, args):
            // Clear opposing HTTP keys if the user switched transport from HTTP -> stdio.
            result.removeValue(forKey: "url")
            result.removeValue(forKey: "serverUrl")
            result.removeValue(forKey: "headers")
            if client.usesNestedCommandObject {
                var cmdObj = (existing["command"] as? [String: Any]) ?? [:]
                cmdObj["path"] = command
                cmdObj["args"] = args
                if !server.env.isEmpty { cmdObj["env"] = server.env } else { cmdObj.removeValue(forKey: "env") }
                result["command"] = cmdObj
                result.removeValue(forKey: "args")
                result.removeValue(forKey: "env")
            } else {
                result["command"] = command
                result["args"] = args
                if !server.env.isEmpty { result["env"] = server.env } else { result.removeValue(forKey: "env") }
            }
        case let .http(url, headers, urlFieldName):
            // Clear opposing stdio keys if the user switched transport from stdio -> HTTP.
            result.removeValue(forKey: "command")
            result.removeValue(forKey: "args")
            let opposingURLKey = urlFieldName == "url" ? "serverUrl" : "url"
            result.removeValue(forKey: opposingURLKey)
            result[urlFieldName] = url
            if !headers.isEmpty { result["headers"] = headers } else { result.removeValue(forKey: "headers") }
            if !server.env.isEmpty { result["env"] = server.env } else { result.removeValue(forKey: "env") }
        }
        return result
    }

    static func isWhitespaceOnly(_ data: Data) -> Bool {
        if data.isEmpty { return true }
        return data.allSatisfy { byte in
            byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
        }
    }

    static func detailedParseError(from error: any Error) -> String {
        let nsError = error as NSError
        if let debug = nsError.userInfo[NSDebugDescriptionErrorKey] as? String, !debug.isEmpty {
            return debug
        }
        return error.localizedDescription
    }
}
