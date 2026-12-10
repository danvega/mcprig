import Foundation

extension MCPInspectorSession {
    public struct ConnectOutcome: Sendable {
        public let serverInfo: InspectorServerInfo
        public let tools: [InspectorTool]
        public let resources: [InspectorResource]
        public let resourceTemplates: [InspectorResourceTemplate]
        public let prompts: [InspectorPrompt]
        public let wireEntries: [InspectorWireEntry]
        public let stdoutPollutants: [String]

        public init(
            serverInfo: InspectorServerInfo,
            tools: [InspectorTool],
            resources: [InspectorResource],
            resourceTemplates: [InspectorResourceTemplate],
            prompts: [InspectorPrompt],
            wireEntries: [InspectorWireEntry],
            stdoutPollutants: [String] = []
        ) {
            self.serverInfo = serverInfo
            self.tools = tools
            self.resources = resources
            self.resourceTemplates = resourceTemplates
            self.prompts = prompts
            self.wireEntries = wireEntries
            self.stdoutPollutants = stdoutPollutants
        }
    }

    public func currentStdoutPollutants() -> [String] {
        if case let .stdio(transport) = mode {
            return transport.capturedStdoutPollutants()
        }
        return []
    }
}

public struct InspectorElicitationPrompt: Equatable, Sendable {
    public enum Mode: String, Equatable, Sendable {
        case form
        case url
    }

    public let requestKey: String
    public let mode: Mode
    public let message: String
    public let fields: [InspectorSchemaField]
    public let url: String?

    public init(
        requestKey: String,
        mode: Mode,
        message: String,
        fields: [InspectorSchemaField] = [],
        url: String? = nil
    ) {
        self.requestKey = requestKey
        self.mode = mode
        self.message = message
        self.fields = fields
        self.url = url
    }
}

public struct InspectorCallHistoryItem: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let toolName: String
    public let argumentsJSON: String
    public let latencyMs: Double
    public let succeeded: Bool

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        toolName: String,
        argumentsJSON: String,
        latencyMs: Double,
        succeeded: Bool
    ) {
        self.id = id
        self.timestamp = timestamp
        self.toolName = toolName
        self.argumentsJSON = argumentsJSON
        self.latencyMs = latencyMs
        self.succeeded = succeeded
    }
}

extension MCPInspectorSession {
    public func readResource(uri: String) async throws -> InspectorExecutionResult {
        let start = Date()
        let result: [String: Any]
        if isDemoMode {
            appendWire(direction: .sent, method: "resources/read", summary: "resources/read (\(uri))", payload: #"{"uri":"\#(uri)"}"#)
            result = InspectorDemoSimulator.readResource(uri: uri)
            appendWire(
                direction: .received,
                method: "resources/read",
                summary: "Read \(uri)",
                payload: InspectorSchemaParser.prettyJSON(from: result)
            )
        } else {
            result = try await sendRPC(method: "resources/read", params: ["uri": uri])
        }
        return makeExecutionResult(from: result, startTime: start)
    }

    public func getPrompt(name: String, arguments: [String: String]) async throws -> InspectorExecutionResult {
        let start = Date()
        let cleaned = arguments.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let result: [String: Any]
        if isDemoMode {
            appendWire(
                direction: .sent,
                method: "prompts/get",
                summary: "prompts/get (\(name))",
                payload: InspectorSchemaParser.prettyJSON(from: cleaned)
            )
            result = InspectorDemoSimulator.getPrompt(name: name, arguments: cleaned)
            appendWire(
                direction: .received,
                method: "prompts/get",
                summary: "Prompt \(name)",
                payload: InspectorSchemaParser.prettyJSON(from: result)
            )
        } else {
            result = try await sendRPC(method: "prompts/get", params: ["name": name, "arguments": cleaned])
        }
        return makeExecutionResult(from: result, startTime: start)
    }

    public func listResourceTemplates() async throws -> [InspectorResourceTemplate] {
        if isDemoMode { return InspectorDemoSimulator.resourceTemplates() }
        let result = try await sendRPC(method: "resources/templates/list", params: [:])
        return InspectorSchemaParser.decodeResourceTemplates(from: result, redactor: redactor)
    }

    /// Sends a standard MCP `ping` request and returns round-trip latency in milliseconds.
    public func ping() async throws -> Double {
        let start = Date()
        if isDemoMode {
            appendWire(direction: .sent, method: "ping", summary: "ping", payload: "{}")
            appendWire(direction: .received, method: "ping", summary: "pong (demo)", payload: "{}")
            return max(1.0, Date().timeIntervalSince(start) * 1_000.0)
        }
        _ = try await sendRPC(method: "ping", params: [:])
        return Date().timeIntervalSince(start) * 1_000.0
    }

    /// Sends MCP `logging/setLevel` to adjust a live server's diagnostic log verbosity.
    public func setLoggingLevel(_ level: String) async throws {
        if isDemoMode {
            appendWire(
                direction: .sent,
                method: "logging/setLevel",
                summary: "logging/setLevel (\(level))",
                payload: #"{"level":"\#(level)"}"#
            )
            appendWire(direction: .received, method: "logging/setLevel", summary: "Log level updated", payload: "{}")
            return
        }
        _ = try await sendRPC(method: "logging/setLevel", params: ["level": level])
    }

    /// Sends an arbitrary JSON-RPC 2.0 method and JSON params object directly to the connected MCP server.
    public func sendCustomRPC(method: String, paramsJSON: String) async throws -> InspectorExecutionResult {
        let cleanMethod = method.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMethod.isEmpty else {
            throw MCPInspectorError.invalidArguments("Enter a JSON-RPC method name (e.g., ping, tools/list).")
        }
        let trimmed = paramsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        let params: [String: Any]
        if trimmed.isEmpty {
            params = [:]
        } else {
            let data = Data(trimmed.utf8)
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw MCPInspectorError.invalidArguments("Params must be a valid JSON object (e.g. {}).")
            }
            params = parsed
        }

        let start = Date()
        let result: [String: Any]
        if isDemoMode {
            appendWire(
                direction: .sent,
                method: cleanMethod,
                summary: "custom \(cleanMethod)",
                payload: InspectorSchemaParser.prettyJSON(from: params)
            )
            result = ["demo": true, "echoMethod": cleanMethod, "echoParams": params]
            appendWire(
                direction: .received,
                method: cleanMethod,
                summary: "Result for \(cleanMethod)",
                payload: InspectorSchemaParser.prettyJSON(from: result)
            )
        } else {
            result = try await sendRPC(method: cleanMethod, params: params)
        }
        return makeExecutionResult(from: result, startTime: start)
    }

    static func detectStatelessProtocolVersion(from response: [String: Any]) -> String? {
        guard let errObj = response["error"] as? [String: Any] else { return nil }
        let code = errObj["code"] as? Int
        let msg = ((errObj["message"] as? String) ?? "").lowercased()
        guard code == -32022 || msg.contains("does not support the initialize handshake") else { return nil }
        if let data = errObj["data"] as? [String: Any],
           let supported = data["supported"] as? [String],
           let first = supported.first, !first.isEmpty {
            return first
        }
        return "2026-07-28"
    }

    func finishStatelessHTTPConnect(version: String, start: Date) async throws -> ConnectOutcome {
        if case .http(let transport, let sessionID, _) = mode {
            mode = .http(transport, sessionID: sessionID, statelessProtocolVersion: version)
        }
        appendWire(
            direction: .system,
            method: nil,
            summary: "Negotiated stateless MCP \(version) (no initialize handshake required)",
            payload: ""
        )

        let toolsResult = (try? await sendRPC(method: "tools/list", params: [:])) ?? [:]
        let tools = InspectorSchemaParser.decodeTools(from: toolsResult, redactor: redactor)
        let resourcesResult = (try? await sendRPC(method: "resources/list", params: [:])) ?? [:]
        let resources = InspectorSchemaParser.decodeResources(from: resourcesResult, redactor: redactor)
        let templatesResult = (try? await sendRPC(method: "resources/templates/list", params: [:])) ?? [:]
        let templates = InspectorSchemaParser.decodeResourceTemplates(from: templatesResult, redactor: redactor)
        let promptsResult = (try? await sendRPC(method: "prompts/list", params: [:])) ?? [:]
        let prompts = InspectorSchemaParser.decodePrompts(from: promptsResult, redactor: redactor)

        let meta = (toolsResult["_meta"] as? [String: Any])
            ?? (resourcesResult["_meta"] as? [String: Any])
            ?? (promptsResult["_meta"] as? [String: Any])
        let serverInfoDict = meta?["io.modelcontextprotocol/serverInfo"] as? [String: Any]
        let name = redactor.redact((serverInfoDict?["name"] as? String) ?? "Stateless MCP Server")
        let serverVer = serverInfoDict?["version"] as? String
        let latency = Date().timeIntervalSince(start) * 1_000.0
        let info = InspectorServerInfo(
            name: name,
            version: serverVer,
            protocolVersion: "\(version) stateless",
            capabilities: InspectorCapabilities(
                tools: !tools.isEmpty,
                resources: !resources.isEmpty || !templates.isEmpty,
                prompts: !prompts.isEmpty,
                logging: false
            ),
            connectLatencyMs: latency,
            isSimulated: false
        )
        return ConnectOutcome(
            serverInfo: info,
            tools: tools,
            resources: resources,
            resourceTemplates: templates,
            prompts: prompts,
            wireEntries: wireLog
        )
    }

    func parseServerInfo(from result: [String: Any], latencyMs: Double) -> InspectorServerInfo {
        let info = result["serverInfo"] as? [String: Any]
        let name = redactor.redact((info?["name"] as? String) ?? "MCP Server")
        let version = info?["version"] as? String
        let protocolVersion = (result["protocolVersion"] as? String) ?? "2024-11-05"
        let capsDict = (result["capabilities"] as? [String: Any]) ?? [:]
        // Default tools=true if server omitted capabilities object so older/minimal servers still list tools.
        let caps = InspectorCapabilities(
            tools: capsDict["tools"] != nil || capsDict.isEmpty,
            resources: capsDict["resources"] != nil,
            prompts: capsDict["prompts"] != nil,
            logging: capsDict["logging"] != nil
        )
        let sessionID: String?
        if case .http(_, let sid, _) = mode { sessionID = sid } else { sessionID = nil }
        return InspectorServerInfo(
            name: name,
            version: version,
            protocolVersion: protocolVersion,
            capabilities: caps,
            sessionID: sessionID,
            connectLatencyMs: latencyMs,
            isSimulated: false
        )
    }

    static func decodeElicitation(
        from result: [String: Any],
        redactor: SecretRedactor
    ) -> InspectorElicitationPrompt? {
        guard (result["resultType"] as? String) == "input_required",
              let requests = result["inputRequests"] as? [String: [String: Any]] else {
            return nil
        }
        for key in requests.keys.sorted() {
            guard let req = requests[key],
                  let params = req["params"] as? [String: Any] else { continue }
            let rawMode = (params["mode"] as? String)?.lowercased() ?? "form"
            let mode: InspectorElicitationPrompt.Mode = rawMode == "url" ? .url : .form
            let message = redactor.redact((params["message"] as? String) ?? "Server requested additional input.")
            let schema = params["requestedSchema"] as? [String: Any]
            let fields = InspectorSchemaParser.parseFields(from: schema)
            let url = (params["url"] as? String).map { redactor.redact($0) }
            return InspectorElicitationPrompt(
                requestKey: key,
                mode: mode,
                message: message,
                fields: fields,
                url: url
            )
        }
        return nil
    }
}
