import Foundation

/// Supported desktop and IDE MCP clients on macOS.
public enum MCPClientKind: String, CaseIterable, Codable, Sendable, Identifiable, Hashable {
    case claudeDesktop
    case claudeCode
    case cursor
    case windsurf
    case vsCode
    case zed
    case antigravity
    case codex
    case geminiCLI
    case openCode
    case raycast

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeDesktop: "Claude Desktop"
        case .claudeCode: "Claude Code"
        case .cursor: "Cursor"
        case .windsurf: "Windsurf"
        case .vsCode: "VS Code"
        case .zed: "Zed"
        case .antigravity: "Antigravity"
        case .codex: "Codex CLI"
        case .geminiCLI: "Gemini CLI"
        case .openCode: "OpenCode"
        case .raycast: "Raycast"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .claudeDesktop: "sparkles.rectangle.stack"
        case .claudeCode: "terminal"
        case .cursor: "cursorarrow.rays"
        case .windsurf: "wind"
        case .vsCode: "chevron.left.forwardslash.chevron.right"
        case .zed: "bolt.horizontal"
        case .antigravity: "atom"
        case .codex: "command.square"
        case .geminiCLI: "sparkles"
        case .openCode: "curlybraces.square"
        case .raycast: "magnifyingglass.circle"
        }
    }

    /// Top-level JSON/TOML key containing server definitions for this client.
    public var jsonServersKey: String {
        switch self {
        case .vsCode: "servers"
        case .zed: "context_servers"
        case .codex: "mcp_servers"
        case .openCode: "mcp"
        default: "mcpServers"
        }
    }

    /// Relative path from the user's home directory.
    public var relativeConfigPath: String {
        switch self {
        case .claudeDesktop: "Library/Application Support/Claude/claude_desktop_config.json"
        case .claudeCode: ".claude.json"
        case .cursor: ".cursor/mcp.json"
        case .windsurf: ".codeium/windsurf/mcp_config.json"
        case .vsCode: "Library/Application Support/Code/User/mcp.json"
        case .zed: ".config/zed/settings.json"
        case .antigravity: ".gemini/antigravity/mcp_config.json"
        case .codex: ".codex/config.toml"
        case .geminiCLI: ".gemini/settings.json"
        case .openCode: ".config/opencode/opencode.json"
        case .raycast: ".config/raycast/mcp-config.json"
        }
    }

    /// Zed nests command path/args/env inside a `command` dictionary.
    public var usesNestedCommandObject: Bool {
        self == .zed
    }

    /// OpenAI Codex CLI stores MCP servers in TOML (`~/.codex/config.toml`).
    public var usesTOML: Bool {
        self == .codex
    }
}

/// Transport definition for an MCP server.
public enum MCPTransport: Codable, Sendable, Equatable, Hashable {
    case stdio(command: String, args: [String])
    case http(url: String, headers: [String: String], urlFieldName: String = "url")

    public var displayKind: String {
        switch self {
        case .stdio: "stdio"
        case .http: "http"
        }
    }

    public var summary: String {
        switch self {
        case let .stdio(command, args):
            ([command] + args).joined(separator: " ")
        case let .http(url, _, _):
            url
        }
    }
}

/// Summary of an individual tool advertised by an MCP server.
public struct MCPToolSummary: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String { name }
    public let name: String
    public let description: String
    public let estimatedTokens: Int

    public init(name: String, description: String, estimatedTokens: Int) {
        self.name = name
        self.description = description
        self.estimatedTokens = estimatedTokens
    }
}

/// A single MCP server entry discovered in a client's configuration.
public struct MCPServerConfig: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String { "\(client.rawValue)::\(name)" }
    public let name: String
    public let client: MCPClientKind
    public var transport: MCPTransport
    public var env: [String: String]
    public var enabled: Bool
    public var isWrappedByProxy: Bool
    public var originalCommand: String?
    public var originalArgs: [String]?
    public var estimatedSchemaTokens: Int

    public init(
        name: String,
        client: MCPClientKind,
        transport: MCPTransport,
        env: [String: String] = [:],
        enabled: Bool = true,
        isWrappedByProxy: Bool = false,
        originalCommand: String? = nil,
        originalArgs: [String]? = nil,
        estimatedSchemaTokens: Int = 0
    ) {
        self.name = name
        self.client = client
        self.transport = transport
        self.env = env
        self.enabled = enabled
        self.isWrappedByProxy = isWrappedByProxy
        self.originalCommand = originalCommand
        self.originalArgs = originalArgs
        self.estimatedSchemaTokens = estimatedSchemaTokens
    }

    /// Effective executable command (unwrapped if currently routed through switchboard-proxy).
    public var effectiveCommand: String? {
        if isWrappedByProxy, let originalCommand {
            return originalCommand
        }
        if case let .stdio(command, _) = transport {
            return command
        }
        return nil
    }

    /// Effective command arguments (unwrapped if currently routed through switchboard-proxy).
    public var effectiveArgs: [String] {
        if isWrappedByProxy, let originalArgs {
            return originalArgs
        }
        if case let .stdio(_, args) = transport {
            return args
        }
        return []
    }

    /// True if any environment variable references a Switchboard Keychain secret.
    public var hasKeychainReferences: Bool {
        env.values.contains { KeychainReference.isReference($0) }
    }
}

/// Snapshot of a single MCP client's configuration file.
public struct MCPClientSnapshot: Sendable, Identifiable, Equatable {
    public var id: MCPClientKind { client }
    public let client: MCPClientKind
    public let configURL: URL
    public let exists: Bool
    public let parseError: String?
    public let servers: [MCPServerConfig]
    public let containsJSONComments: Bool

    public init(
        client: MCPClientKind,
        configURL: URL,
        exists: Bool,
        parseError: String? = nil,
        servers: [MCPServerConfig] = [],
        containsJSONComments: Bool = false
    ) {
        self.client = client
        self.configURL = configURL
        self.exists = exists
        self.parseError = parseError
        self.servers = servers
        self.containsJSONComments = containsJSONComments
    }

    public var activeServerCount: Int {
        servers.filter(\.enabled).count
    }

    public var totalEstimatedTokens: Int {
        servers.filter(\.enabled).reduce(0) { $0 + $1.estimatedSchemaTokens }
    }
}

/// Named profile specifying which MCP servers are active across target clients.
public struct ServerProfile: Codable, Sendable, Identifiable, Equatable, Hashable {
    public let id: UUID
    public var name: String
    public var icon: String
    public var summary: String
    public var enabledServerNames: Set<String>
    public var targetClients: Set<MCPClientKind>

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String = "square.stack.3d.up",
        summary: String = "",
        enabledServerNames: Set<String>,
        targetClients: Set<MCPClientKind> = Set(MCPClientKind.allCases)
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.summary = summary
        self.enabledServerNames = enabledServerNames
        self.targetClients = targetClients
    }
}

/// Metadata for a timestamped config backup snapshot.
public struct ConfigBackup: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let client: MCPClientKind
    public let originalPath: String
    public let backupPath: String
    public let createdAt: Date
    public let reason: String
    public let byteCount: Int

    public init(
        id: UUID = UUID(),
        client: MCPClientKind,
        originalPath: String,
        backupPath: String,
        createdAt: Date = Date(),
        reason: String,
        byteCount: Int
    ) {
        self.id = id
        self.client = client
        self.originalPath = originalPath
        self.backupPath = backupPath
        self.createdAt = createdAt
        self.reason = reason
        self.byteCount = byteCount
    }
}

/// Location where a secret was found inside an MCP server definition.
public enum SecretLocation: String, Codable, Sendable, Equatable {
    case environmentVariable
    case httpHeader
    case commandArgument
}

/// Result of scanning an MCP server for exposed plaintext credentials.
public struct SecretFinding: Sendable, Identifiable, Equatable {
    public var id: String { "\(client.rawValue)::\(serverName)::\(location.rawValue)::\(key)" }
    public let client: MCPClientKind
    public let serverName: String
    public let key: String
    public let location: SecretLocation
    public let maskedPreview: String
    public let reason: String
    public let isKeychainReference: Bool

    public init(
        client: MCPClientKind,
        serverName: String,
        key: String,
        location: SecretLocation,
        maskedPreview: String,
        reason: String,
        isKeychainReference: Bool
    ) {
        self.client = client
        self.serverName = serverName
        self.key = key
        self.location = location
        self.maskedPreview = maskedPreview
        self.reason = reason
        self.isKeychainReference = isKeychainReference
    }
}

/// Direction of an intercepted MCP JSON-RPC message.
public enum TrafficDirection: String, Codable, Sendable, Equatable {
    case request
    case response
    case notification
    case error
}

/// Single intercepted MCP JSON-RPC telemetry event (always redacted).
public struct TrafficEvent: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let timestamp: Date
    public let serverName: String
    public let direction: TrafficDirection
    public let method: String
    public let jsonRPCID: String?
    public let latencyMs: Double?
    public let estimatedTokens: Int
    public let isError: Bool
    public let redactedPayload: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        serverName: String,
        direction: TrafficDirection,
        method: String,
        jsonRPCID: String? = nil,
        latencyMs: Double? = nil,
        estimatedTokens: Int = 0,
        isError: Bool = false,
        redactedPayload: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.serverName = serverName
        self.direction = direction
        self.method = method
        self.jsonRPCID = jsonRPCID
        self.latencyMs = latencyMs
        self.estimatedTokens = estimatedTokens
        self.isError = isError
        self.redactedPayload = redactedPayload
    }
}

/// Result of directly probing a stdio MCP server via initialize + tools/list.
public struct ServerProbeResult: Codable, Sendable, Equatable {
    public let serverName: String
    public let succeeded: Bool
    public let serverTitle: String?
    public let serverVersion: String?
    public let protocolVersion: String?
    public let tools: [MCPToolSummary]
    public let totalSchemaTokens: Int
    public let latencyMs: Double
    public let errorMessage: String?

    public init(
        serverName: String,
        succeeded: Bool,
        serverTitle: String? = nil,
        serverVersion: String? = nil,
        protocolVersion: String? = nil,
        tools: [MCPToolSummary] = [],
        totalSchemaTokens: Int = 0,
        latencyMs: Double = 0,
        errorMessage: String? = nil
    ) {
        self.serverName = serverName
        self.succeeded = succeeded
        self.serverTitle = serverTitle
        self.serverVersion = serverVersion
        self.protocolVersion = protocolVersion
        self.tools = tools
        self.totalSchemaTokens = totalSchemaTokens
        self.latencyMs = latencyMs
        self.errorMessage = errorMessage
    }
}

/// Line-level diff entry for previewing config mutations before writing.
public struct ConfigDiffLine: Sendable, Identifiable, Equatable {
    public enum Kind: Sendable, Equatable {
        case context
        case added
        case removed
        case hunkHeader
    }

    public let id: Int
    public let kind: Kind
    public let text: String

    public init(id: Int, kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}

/// Typed errors for proxy, secret resolution, and subprocess execution.
public enum MCPProxyError: Error, LocalizedError, Sendable {
    case executableNotFound(String)
    case missingKeychainSecret(String)
    case invalidProxyBinary(String)
    case unwrapBlockedByKeychainReferences(String)
    case unsafeTraceLogPath(String)

    public var errorDescription: String? {
        switch self {
        case let .executableNotFound(cmd):
            "Executable '\(cmd)' was not found in trusted PATH."
        case let .missingKeychainSecret(account):
            "Keychain secret '\(account)' was not found. Re-add it in Switchboard's Secrets Vault."
        case let .invalidProxyBinary(path):
            "Switchboard proxy binary is not executable at '\(path)'."
        case let .unwrapBlockedByKeychainReferences(server):
            "Server '\(server)' still uses keychain:// references. Unwrapping the proxy would break credential injection."
        case let .unsafeTraceLogPath(path):
            "Refusing to write trace log outside ~/.switchboard: \(path)"
        }
    }
}

/// Shared JSON-RPC ID extraction helper.
enum JSONRPCHelper {
    static func extractID(_ raw: Any?) -> String? {
        if let intVal = raw as? Int { return String(intVal) }
        if let strVal = raw as? String { return strVal }
        if let numVal = raw as? NSNumber { return numVal.stringValue }
        return nil
    }
}
