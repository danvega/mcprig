import Foundation
import OSLog

/// Live interactive MCP Inspector session actor supporting local stdio processes,
/// Streamable HTTP/SSE endpoints, and safe Demo Mode simulation.
public actor MCPInspectorSession {
    public struct ConnectOutcome: Sendable {
        public let serverInfo: InspectorServerInfo
        public let tools: [InspectorTool]
        public let resources: [InspectorResource]
        public let resourceTemplates: [InspectorResourceTemplate]
        public let prompts: [InspectorPrompt]
        public let wireEntries: [InspectorWireEntry]
    }

    private static let logger = Logger(subsystem: "dev.danvega.switchboard", category: "MCPInspectorSession")
    private static let maxWireEntries = 300

    enum Mode {
        case disconnected
        case demo(InspectorTarget)
        case stdio(MCPStdioClientTransport)
        case http(MCPHTTPClientTransport, sessionID: String?, statelessProtocolVersion: String?)
    }

    var mode: Mode = .disconnected
    private var nextRequestID: Int = 1
    var redactor = SecretRedactor()
    var wireLog: [InspectorWireEntry] = []
    private let httpExecutor: MCPHTTPClientTransport.HTTPExecutor?

    var isDemoMode: Bool {
        if case .demo = mode { return true }
        return false
    }

    public init() {
        self.httpExecutor = nil
    }

    init(httpExecutor: MCPHTTPClientTransport.HTTPExecutor?) {
        self.httpExecutor = httpExecutor
    }

    public var isConnected: Bool {
        if case .disconnected = mode { return false }
        return true
    }

    public func currentWireEntries() -> [InspectorWireEntry] {
        wireLog
    }

    public func clearWireEntries() {
        wireLog.removeAll()
    }

    public func disconnect() {
        guard isConnected else { return }
        if case .stdio(let transport) = mode {
            transport.close()
        }
        mode = .disconnected
        appendWire(direction: .system, method: nil, summary: "Session disconnected", payload: "")
    }

    /// Connects to an MCP target, runs `initialize` -> `notifications/initialized`,
    /// and discovers advertised tools, resources, and prompts.
    public func connect(
        target: InspectorTarget,
        secretStore: any SecretStore,
        simulatedDemo: Bool = false
    ) async throws -> ConnectOutcome {
        if isConnected {
            disconnect()
        }
        nextRequestID = 1
        wireLog.removeAll()

        if simulatedDemo {
            return connectDemo(target: target)
        }

        let start = Date()
        switch target.transport {
        case .stdio:
            try startStdio(target: target, secretStore: secretStore)
        case .http:
            try startHTTP(target: target, secretStore: secretStore)
        }

        do {
            let initParams: [String: Any] = [
                "protocolVersion": "2024-11-05",
                "capabilities": [String: Any](),
                "clientInfo": ["name": "Switchboard Server Lab", "version": "1.0.0"],
            ]
            let initResponse = try await sendRawRPCObject(method: "initialize", params: initParams)
            if let statelessVersion = Self.detectStatelessProtocolVersion(from: initResponse) {
                return try await finishStatelessHTTPConnect(version: statelessVersion, start: start)
            }
            let initResult = try unpackRPCResult(from: initResponse)
            try await sendNotification(method: "notifications/initialized", params: [:])

            let latency = Date().timeIntervalSince(start) * 1_000.0
            let info = parseServerInfo(from: initResult, latencyMs: latency)
            let tools = info.capabilities.tools ? (try? await listTools()) ?? [] : []
            let resources = info.capabilities.resources ? (try? await listResources()) ?? [] : []
            let templates = info.capabilities.resources ? (try? await listResourceTemplates()) ?? [] : []
            let prompts = info.capabilities.prompts ? (try? await listPrompts()) ?? [] : []

            Self.logger.info(
                "Inspector connected to \(info.name, privacy: .public): \(tools.count) tools, \(resources.count) resources, \(prompts.count) prompts"
            )
            return ConnectOutcome(
                serverInfo: info,
                tools: tools,
                resources: resources,
                resourceTemplates: templates,
                prompts: prompts,
                wireEntries: wireLog
            )
        } catch {
            disconnect()
            throw error
        }
    }

    public func listTools() async throws -> [InspectorTool] {
        if case .demo = mode { return InspectorDemoSimulator.tools() }
        let result = try await sendRPC(method: "tools/list", params: [:])
        return InspectorSchemaParser.decodeTools(from: result, redactor: redactor)
    }

    public func listResources() async throws -> [InspectorResource] {
        if case .demo = mode { return InspectorDemoSimulator.resources() }
        let result = try await sendRPC(method: "resources/list", params: [:])
        return InspectorSchemaParser.decodeResources(from: result, redactor: redactor)
    }

    public func listPrompts() async throws -> [InspectorPrompt] {
        if case .demo = mode { return InspectorDemoSimulator.prompts() }
        let result = try await sendRPC(method: "prompts/list", params: [:])
        return InspectorSchemaParser.decodePrompts(from: result, redactor: redactor)
    }

    public func callTool(name: String, argumentsJSON: String) async throws -> InspectorExecutionResult {
        let trimmed = argumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        let argsObject: [String: Any]
        if trimmed.isEmpty {
            argsObject = [:]
        } else {
            let data = Data(trimmed.utf8)
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw MCPInspectorError.invalidArguments("Arguments must be a valid JSON object (e.g. {\"key\": \"value\"}).")
            }
            argsObject = parsed
        }

        let start = Date()
        let result: [String: Any]
        if case .demo = mode {
            appendWire(
                direction: .sent,
                method: "tools/call",
                summary: "tools/call (\(name))",
                payload: InspectorSchemaParser.prettyJSON(
                    from: ["method": "tools/call", "params": ["name": name, "arguments": argsObject]]
                )
            )
            result = InspectorDemoSimulator.executeTool(name: name, arguments: argsObject)
            appendWire(
                direction: .received,
                method: "tools/call",
                summary: "Result for \(name)",
                payload: InspectorSchemaParser.prettyJSON(from: result)
            )
        } else {
            result = try await sendRPC(method: "tools/call", params: ["name": name, "arguments": argsObject])
        }
        return makeExecutionResult(from: result, startTime: start)
    }

    public func readResource(uri: String) async throws -> InspectorExecutionResult {
        let start = Date()
        let result: [String: Any]
        if case .demo = mode {
            appendWire(direction: .sent, method: "resources/read", summary: "resources/read (\(uri))", payload: #"{"uri":"\#(uri)"}"#)
            result = InspectorDemoSimulator.readResource(uri: uri)
            appendWire(direction: .received, method: "resources/read", summary: "Read \(uri)", payload: InspectorSchemaParser.prettyJSON(from: result))
        } else {
            result = try await sendRPC(method: "resources/read", params: ["uri": uri])
        }
        return makeExecutionResult(from: result, startTime: start)
    }

    public func getPrompt(name: String, arguments: [String: String]) async throws -> InspectorExecutionResult {
        let start = Date()
        let cleaned = arguments.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let result: [String: Any]
        if case .demo = mode {
            appendWire(direction: .sent, method: "prompts/get", summary: "prompts/get (\(name))", payload: InspectorSchemaParser.prettyJSON(from: cleaned))
            result = InspectorDemoSimulator.getPrompt(name: name, arguments: cleaned)
            appendWire(direction: .received, method: "prompts/get", summary: "Prompt \(name)", payload: InspectorSchemaParser.prettyJSON(from: result))
        } else {
            result = try await sendRPC(method: "prompts/get", params: ["name": name, "arguments": cleaned])
        }
        return makeExecutionResult(from: result, startTime: start)
    }
}

// MARK: - Private Helpers

extension MCPInspectorSession {
    private func connectDemo(target: InspectorTarget) -> ConnectOutcome {
        mode = .demo(target)
        redactor = SecretRedactor()
        let info = InspectorDemoSimulator.makeServerInfo(for: target)
        appendWire(
            direction: .system,
            method: "initialize",
            summary: "Connected in Demo Simulation mode (zero host processes spawned)",
            payload: #"{"serverInfo":{"name":"\#(info.name)","version":"1.0.0-demo"},"protocolVersion":"2024-11-05"}"#
        )
        return ConnectOutcome(
            serverInfo: info,
            tools: InspectorDemoSimulator.tools(),
            resources: InspectorDemoSimulator.resources(),
            resourceTemplates: InspectorDemoSimulator.resourceTemplates(),
            prompts: InspectorDemoSimulator.prompts(),
            wireEntries: wireLog
        )
    }

    private func startStdio(target: InspectorTarget, secretStore: any SecretStore) throws {
        let cmd = target.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else {
            throw MCPInspectorError.invalidTarget("Enter a command to launch (e.g. java, npx, python3, or /path/to/binary).")
        }
        let trustedBase = ExecutableResolver.sanitizedBaseEnvironment()
        guard let execURL = ExecutableResolver.resolve(cmd, environment: trustedBase) else {
            throw MCPInspectorError.executableNotFound(cmd)
        }

        let workingDirURL: URL?
        let wdText = target.workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !wdText.isEmpty {
            let expanded = (wdText as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), isDir.boolValue else {
                throw MCPInspectorError.invalidTarget("Working directory does not exist: \(wdText)")
            }
            workingDirURL = URL(fileURLWithPath: expanded, isDirectory: true)
        } else {
            workingDirURL = nil
        }

        let pair = try SecretMigrationService.resolveEnvironment(target.env, using: secretStore)
        let filteredEnv = pair.resolved.filter { !$0.key.hasPrefix("DYLD_") }
        let mergedEnv = trustedBase.merging(filteredEnv) { _, new in new }
        redactor = SecretRedactor(knownSecrets: pair.injectedSecrets)

        let transport = try MCPStdioClientTransport(
            executableURL: execURL,
            arguments: target.args,
            workingDirectory: workingDirURL,
            environment: mergedEnv,
            redactor: redactor,
            onStderrLine: { [weak self] line in
                Task { await self?.recordStderr(line) }
            },
            onNotification: { [weak self] frame in
                Task { await self?.recordNotification(frame) }
            }
        )
        mode = .stdio(transport)
        appendWire(
            direction: .system,
            method: nil,
            summary: "Launched \(execURL.lastPathComponent) \(target.args.joined(separator: " "))",
            payload: ""
        )
    }

    private func startHTTP(target: InspectorTarget, secretStore: any SecretStore) throws {
        let urlString = target.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            throw MCPInspectorError.invalidTarget("Enter a valid http:// or https:// MCP endpoint URL.")
        }

        let (resolvedHeaders, secrets) = try MCPHTTPForwarder.resolveHeaders(target.headers, using: secretStore)
        let hasKeychainAuth = target.headers.values.contains {
            KeychainReference.isReference($0) ||
            ($0.hasPrefix("Bearer ") && KeychainReference.isReference(String($0.dropFirst("Bearer ".count))))
        }
        if hasKeychainAuth && !MCPHTTPClientTransport.isSecureOrLoopback(url) {
            throw MCPInspectorError.invalidTarget("Refusing to send Keychain headers over non-loopback HTTP: \(urlString)")
        }

        redactor = SecretRedactor(knownSecrets: secrets)
        let transport = MCPHTTPClientTransport(endpointURL: url, headers: resolvedHeaders, executor: httpExecutor)
        mode = .http(transport, sessionID: nil, statelessProtocolVersion: nil)
        appendWire(direction: .system, method: nil, summary: "Connecting HTTP MCP endpoint \(urlString)", payload: "")
    }

    private func sendNotification(method: String, params: [String: Any]) async throws {
        let frame: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
        let data = try JSONSerialization.data(withJSONObject: frame, options: [.sortedKeys])
        // swiftlint:disable:next optional_data_string_conversion
        let line = String(decoding: data, as: UTF8.self)
        appendWire(direction: .sent, method: method, summary: method, payload: redactor.redact(line))

        switch mode {
        case .stdio(let transport):
            try transport.sendNotification(line: line)
        case .http(let transport, let sessionID, let statelessVer):
            let (_, nextSession) = try await transport.post(
                body: data,
                method: method,
                protocolVersion: statelessVer,
                sessionID: sessionID
            )
            mode = .http(transport, sessionID: nextSession, statelessProtocolVersion: statelessVer)
        case .demo, .disconnected:
            break
        }
    }

    func sendRPC(method: String, params: [String: Any]) async throws -> [String: Any] {
        let obj = try await sendRawRPCObject(method: method, params: params)
        return try unpackRPCResult(from: obj)
    }

    private func sendRawRPCObject(method: String, params: [String: Any]) async throws -> [String: Any] {
        let idNum = nextRequestID
        nextRequestID += 1
        let idStr = String(idNum)
        var effectiveParams = params
        var statelessVersion: String?
        if case .http(_, _, let ver) = mode, let ver {
            statelessVersion = ver
            var meta = (effectiveParams["_meta"] as? [String: Any]) ?? [:]
            if meta["io.modelcontextprotocol/protocolVersion"] == nil {
                meta["io.modelcontextprotocol/protocolVersion"] = ver
            }
            if meta["io.modelcontextprotocol/clientCapabilities"] == nil {
                meta["io.modelcontextprotocol/clientCapabilities"] = [String: Any]()
            }
            effectiveParams["_meta"] = meta
        }

        let frame: [String: Any] = [
            "jsonrpc": "2.0",
            "id": idNum,
            "method": method,
            "params": effectiveParams,
        ]
        let reqData = try JSONSerialization.data(withJSONObject: frame, options: [.sortedKeys])
        // swiftlint:disable:next optional_data_string_conversion
        let reqLine = String(decoding: reqData, as: UTF8.self)
        appendWire(direction: .sent, method: method, summary: "#\(idNum) \(method)", payload: redactor.redact(reqLine))

        let respData: Data
        switch mode {
        case .stdio(let transport):
            respData = try await transport.sendRequest(id: idStr, method: method, line: reqLine)
        case .http(let transport, let sessionID, let statelessVer):
            let targetName = effectiveParams["name"] as? String
            let (body, nextSession) = try await transport.post(
                body: reqData,
                method: method,
                targetName: targetName,
                protocolVersion: statelessVersion,
                sessionID: sessionID
            )
            mode = .http(transport, sessionID: nextSession, statelessProtocolVersion: statelessVer)
            guard let body else {
                throw MCPInspectorError.protocolError("Empty HTTP response body for '\(method)'.")
            }
            respData = body
        case .demo, .disconnected:
            throw MCPInspectorError.notConnected
        }

        // swiftlint:disable:next optional_data_string_conversion
        let rawResp = String(decoding: respData, as: UTF8.self)
        appendWire(direction: .received, method: method, summary: "#\(idNum) response", payload: redactor.redact(rawResp))

        guard let obj = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] else {
            throw MCPInspectorError.protocolError(
                "Invalid JSON-RPC response from server: \(redactor.redact(String(rawResp.prefix(200))))"
            )
        }
        return obj
    }

    private func unpackRPCResult(from obj: [String: Any]) throws -> [String: Any] {
        if let errObj = obj["error"] as? [String: Any] {
            let code = (errObj["code"] as? Int).map { " (\($0))" } ?? ""
            let msg = (errObj["message"] as? String) ?? "JSON-RPC error"
            throw MCPInspectorError.protocolError("\(redactor.redact(msg))\(code)")
        }
        return (obj["result"] as? [String: Any]) ?? [:]
    }

    func makeExecutionResult(from result: [String: Any], startTime: Date) -> InspectorExecutionResult {
        let latencyMs = Date().timeIntervalSince(startTime) * 1_000.0
        let isError = (result["isError"] as? Bool) ?? false
        let blocks = InspectorSchemaParser.decodeContentBlocks(from: result, redactor: redactor)
        let raw = redactor.redact(InspectorSchemaParser.prettyJSON(from: result))
        let tokens = TokenEstimator.estimateTokens(for: raw)
        return InspectorExecutionResult(
            succeeded: !isError,
            isError: isError,
            latencyMs: latencyMs,
            estimatedTokens: tokens,
            blocks: blocks,
            rawJSON: raw,
            errorMessage: isError ? (blocks.first?.text ?? "Tool reported an error.") : nil
        )
    }

    private func recordStderr(_ line: String) {
        appendWire(direction: .stderr, method: nil, summary: line, payload: line)
    }

    private func recordNotification(_ frame: String) {
        let method: String?
        if let data = frame.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            method = obj["method"] as? String
        } else {
            method = nil
        }
        appendWire(direction: .received, method: method, summary: method ?? "Server notification", payload: frame)
    }

    func appendWire(direction: InspectorWireEntry.Direction, method: String?, summary: String, payload: String) {
        wireLog.append(InspectorWireEntry(direction: direction, method: method, summary: summary, payload: payload))
        if wireLog.count > Self.maxWireEntries {
            wireLog.removeFirst(wireLog.count - Self.maxWireEntries)
        }
    }
}
