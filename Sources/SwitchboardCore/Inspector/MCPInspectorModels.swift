import Foundation

public enum InspectorTransportKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case stdio
    case http

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .stdio: "stdio (Local Process)"
        case .http: "HTTP / SSE (URL)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .stdio: "stdio"
        case .http: "HTTP"
        }
    }
}

/// Configuration for testing an MCP server (either an ad-hoc WIP server or an existing discovered server).
public struct InspectorTarget: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var transport: InspectorTransportKind
    public var command: String
    public var args: [String]
    public var workingDirectory: String
    public var env: [String: String]
    public var url: String
    public var headers: [String: String]

    public init(
        id: UUID = UUID(),
        name: String,
        transport: InspectorTransportKind = .stdio,
        command: String = "",
        args: [String] = [],
        workingDirectory: String = "",
        env: [String: String] = [:],
        url: String = "",
        headers: [String: String] = [:]
    ) {
        self.id = id
        self.name = name
        self.transport = transport
        self.command = command
        self.args = args
        self.workingDirectory = workingDirectory
        self.env = env
        self.url = url
        self.headers = headers
    }

    /// Creates an Inspector target from an existing discovered server, unwrapping `switchboard-proxy` if present.
    public static func fromServer(_ server: MCPServerConfig) -> InspectorTarget {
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
    public func toServerConfig(client: MCPClientKind) -> MCPServerConfig {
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

    public var summary: String {
        switch transport {
        case .stdio:
            return ([command] + args).filter { !$0.isEmpty }.joined(separator: " ")
        case .http:
            return url
        }
    }

    /// Splits a shell-style argument string into tokens while respecting single and double quotes.
    public static func parseArgumentLine(_ line: String) -> [String] {
        var result: [String] = []
        var current = ""
        var quote: Character?
        var escaping = false

        for ch in line {
            if escaping {
                current.append(ch)
                escaping = false
                continue
            }
            if ch == "\\" && quote != "'" {
                escaping = true
                continue
            }
            if let active = quote {
                if ch == active {
                    quote = nil
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch.isWhitespace {
                if !current.isEmpty {
                    result.append(current)
                    current = ""
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty {
            result.append(current)
        }
        return result
    }

    /// Formats an argument array back into a quote-safe editable string.
    public static func formatArgumentLine(_ args: [String]) -> String {
        args.map { arg in
            if arg.contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" }) {
                let escaped = arg.replacingOccurrences(of: "\"", with: "\\\"")
                return "\"\(escaped)\""
            }
            return arg
        }.joined(separator: " ")
    }
}

public struct InspectorCapabilities: Equatable, Sendable {
    public let tools: Bool
    public let resources: Bool
    public let prompts: Bool
    public let logging: Bool

    public init(tools: Bool = false, resources: Bool = false, prompts: Bool = false, logging: Bool = false) {
        self.tools = tools
        self.resources = resources
        self.prompts = prompts
        self.logging = logging
    }
}

public struct InspectorServerInfo: Equatable, Sendable {
    public let name: String
    public let version: String?
    public let protocolVersion: String
    public let capabilities: InspectorCapabilities
    public let sessionID: String?
    public let connectLatencyMs: Double
    public let isSimulated: Bool

    public init(
        name: String,
        version: String?,
        protocolVersion: String,
        capabilities: InspectorCapabilities,
        sessionID: String? = nil,
        connectLatencyMs: Double = 0,
        isSimulated: Bool = false
    ) {
        self.name = name
        self.version = version
        self.protocolVersion = protocolVersion
        self.capabilities = capabilities
        self.sessionID = sessionID
        self.connectLatencyMs = connectLatencyMs
        self.isSimulated = isSimulated
    }
}

public struct InspectorSchemaField: Identifiable, Equatable, Sendable {
    public enum FieldType: Equatable, Sendable {
        case string
        case integer
        case number
        case boolean
        case enumChoice([String])
        case json
    }

    public var id: String { name }
    public let name: String
    public let type: FieldType
    public let description: String
    public let isRequired: Bool
    public let defaultValue: String?

    public init(
        name: String,
        type: FieldType,
        description: String = "",
        isRequired: Bool = false,
        defaultValue: String? = nil
    ) {
        self.name = name
        self.type = type
        self.description = description
        self.isRequired = isRequired
        self.defaultValue = defaultValue
    }
}

public struct InspectorTool: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let description: String
    public let estimatedTokens: Int
    public let inputSchemaJSON: String
    public let fields: [InspectorSchemaField]

    public init(
        name: String,
        description: String,
        estimatedTokens: Int,
        inputSchemaJSON: String,
        fields: [InspectorSchemaField]
    ) {
        self.name = name
        self.description = description
        self.estimatedTokens = estimatedTokens
        self.inputSchemaJSON = inputSchemaJSON
        self.fields = fields
    }
}

public struct InspectorResource: Identifiable, Equatable, Sendable {
    public var id: String { uri }
    public let uri: String
    public let name: String
    public let description: String
    public let mimeType: String?

    public init(uri: String, name: String, description: String = "", mimeType: String? = nil) {
        self.uri = uri
        self.name = name
        self.description = description
        self.mimeType = mimeType
    }
}

public struct InspectorResourceTemplate: Identifiable, Equatable, Sendable {
    public var id: String { uriTemplate }
    public let uriTemplate: String
    public let name: String
    public let description: String
    public let mimeType: String?

    public init(uriTemplate: String, name: String, description: String = "", mimeType: String? = nil) {
        self.uriTemplate = uriTemplate
        self.name = name
        self.description = description
        self.mimeType = mimeType
    }
}

public struct InspectorPromptArgument: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let description: String
    public let required: Bool

    public init(name: String, description: String = "", required: Bool = false) {
        self.name = name
        self.description = description
        self.required = required
    }
}

public struct InspectorPrompt: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let description: String
    public let arguments: [InspectorPromptArgument]

    public init(name: String, description: String = "", arguments: [InspectorPromptArgument] = []) {
        self.name = name
        self.description = description
        self.arguments = arguments
    }
}

public struct InspectorContentBlock: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let type: String
    public let role: String?
    public let text: String?
    public let mimeType: String?
    public let uri: String?
    public let dataBase64: String?

    public init(
        id: UUID = UUID(),
        type: String,
        role: String? = nil,
        text: String? = nil,
        mimeType: String? = nil,
        uri: String? = nil,
        dataBase64: String? = nil
    ) {
        self.id = id
        self.type = type
        self.role = role
        self.text = text
        self.mimeType = mimeType
        self.uri = uri
        self.dataBase64 = dataBase64
    }
}

public struct InspectorExecutionResult: Equatable, Sendable {
    public let succeeded: Bool
    public let isError: Bool
    public let latencyMs: Double
    public let estimatedTokens: Int
    public let blocks: [InspectorContentBlock]
    public let rawJSON: String
    public let errorMessage: String?
    public let elicitation: InspectorElicitationPrompt?

    public init(
        succeeded: Bool,
        isError: Bool = false,
        latencyMs: Double = 0,
        estimatedTokens: Int = 0,
        blocks: [InspectorContentBlock] = [],
        rawJSON: String = "",
        errorMessage: String? = nil,
        elicitation: InspectorElicitationPrompt? = nil
    ) {
        self.succeeded = succeeded
        self.isError = isError
        self.latencyMs = latencyMs
        self.estimatedTokens = estimatedTokens
        self.blocks = blocks
        self.rawJSON = rawJSON
        self.errorMessage = errorMessage
        self.elicitation = elicitation
    }
}

public struct InspectorWireEntry: Identifiable, Equatable, Sendable {
    public enum Direction: String, Sendable {
        case sent
        case received
        case stderr
        case system
    }

    public let id: UUID
    public let timestamp: Date
    public let direction: Direction
    public let method: String?
    public let summary: String
    public let payload: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        direction: Direction,
        method: String? = nil,
        summary: String,
        payload: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.direction = direction
        self.method = method
        self.summary = summary
        self.payload = payload
    }
}

public enum MCPInspectorError: LocalizedError, Sendable {
    case notConnected
    case invalidTarget(String)
    case executableNotFound(String)
    case connectionClosed(String)
    case timedOut(String)
    case protocolError(String)
    case invalidArguments(String)

    public var errorDescription: String? {
        switch self {
        case .notConnected:
            "Inspector is not connected to an MCP server."
        case .invalidTarget(let msg):
            msg
        case .executableNotFound(let cmd):
            "Executable '\(cmd)' was not found in trusted PATH."
        case .connectionClosed(let msg):
            "MCP server connection closed: \(msg)"
        case .timedOut(let method):
            "Timed out waiting for response to '\(method)'."
        case .protocolError(let msg):
            msg
        case .invalidArguments(let msg):
            msg
        }
    }
}
