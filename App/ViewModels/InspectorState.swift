import Foundation
import Observation
import OSLog
import MCPRigCore

public enum InspectorTab: String, CaseIterable, Identifiable {
    case tools
    case resources
    case prompts
    case console

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .tools: "Tools"
        case .resources: "Resources"
        case .prompts: "Prompts"
        case .console: "Console"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .tools: "hammer"
        case .resources: "doc.text"
        case .prompts: "text.bubble"
        case .console: "terminal"
        }
    }
}

public enum ToolInputMode: String, CaseIterable, Identifiable {
    case form = "Form"
    case rawJSON = "Raw JSON"

    public var id: String { rawValue }
}

/// Interactive MCP Inspector view model coordinating live sessions, auto-generated
/// schema forms, saved WIP targets, and real-time redacted wire/stderr logs.
@MainActor
@Observable
public final class InspectorState {
    private static let logger = Logger(subsystem: "dev.danvega.mcprig", category: "InspectorState")

    // Target configuration
    public var activeTarget: InspectorTarget
    public var argumentsLine: String = ""
    public var savedTargets: [InspectorTarget] = []
    public var showingTargetConfigSheet: Bool = false
    public var showingAuthSheet: Bool = false
    public var showingSaveTargetSheet: Bool = false
    public var showingProtocolAuditSheet: Bool = false
    public var showingSaveToolTestSheet: Bool = false
    public var renamingTarget: InspectorTarget?

    // Auth & Elicitation state
    public var authMode: ServerLabAuthMode = .none
    public var pendingElicitation: InspectorElicitationPrompt?
    public var elicitationValues: [String: String] = [:]
    public var lastToolArgumentsJSON: String = "{}"

    // Session state
    public var isConnected: Bool = false
    public var isConnecting: Bool = false
    public var isExecuting: Bool = false
    public var serverInfo: InspectorServerInfo?
    public var connectionError: String?

    // Discovered capabilities & logs
    public var tools: [InspectorTool] = []
    public var resources: [InspectorResource] = []
    public var resourceTemplates: [InspectorResourceTemplate] = []
    public var prompts: [InspectorPrompt] = []
    public var wireEntries: [InspectorWireEntry] = []
    public var callHistory: [InspectorCallHistoryItem] = []
    public var stdoutPollutants: [String] = []
    public var protocolAudit: ProtocolAuditReport?
    public var lastReconnectDiff: InspectorToolDiff?
    public var savedToolTests: [SavedToolTestCall] = []
    public var isRunningSmokeSuite: Bool = false
    public var pingLatencyMs: Double?
    public var logLevel: String = "info"

    // Active tab & selections
    public var selectedTab: InspectorTab = .tools
    public var selectedToolName: String?
    public var selectedResourceURI: String?
    public var customResourceURI: String = ""
    public var selectedPromptName: String?

    // Form & execution state
    public var inputMode: ToolInputMode = .form
    public var toolFormValues: [String: String] = [:]
    public var rawArgumentsJSON: String = "{}"
    public var promptArguments: [String: String] = [:]
    public var customRPCMethod: String = "ping"
    public var customRPCParamsJSON: String = "{}"
    public var lastToolResult: InspectorExecutionResult?
    public var lastResourceResult: InspectorExecutionResult?
    public var lastPromptResult: InspectorExecutionResult?
    public var lastCustomRPCResult: InspectorExecutionResult?
    public var executionError: String?

    let session = MCPInspectorSession()
    var targetStore: InspectorTargetStore?
    var testSuiteStore: InspectorTestSuiteStore?
    private var wirePollTask: Task<Void, Never>?

    public init() {
        let initial = InspectorTarget(
            name: "Local WIP Server",
            transport: .stdio,
            command: "",
            args: []
        )
        self.activeTarget = initial
        self.argumentsLine = ""
    }

    public var selectedTool: InspectorTool? {
        tools.first { $0.name == selectedToolName }
    }

    public var selectedResource: InspectorResource? {
        resources.first { $0.uri == selectedResourceURI }
    }

    public var selectedPrompt: InspectorPrompt? {
        prompts.first { $0.name == selectedPromptName }
    }

    public var stderrCount: Int {
        wireEntries.count { $0.direction == .stderr }
    }

    public func configure(storageRoot: URL) async {
        await disconnect()
        let store = InspectorTargetStore(storageRoot: storageRoot)
        self.targetStore = store
        self.savedTargets = await store.loadTargets()
        let suiteStore = InspectorTestSuiteStore(storageRoot: storageRoot)
        self.testSuiteStore = suiteStore
        self.savedToolTests = await suiteStore.loadAll()
    }

    public func loadTarget(_ target: InspectorTarget) {
        activeTarget = target
        argumentsLine = InspectorTarget.formatArgumentLine(target.args)
        connectionError = nil
    }

    public func loadFromServer(_ server: MCPServerConfig) {
        loadTarget(InspectorTarget.fromServer(server))
    }

    public func startNewBlankTarget(transport: InspectorTransportKind = .stdio) {
        let target: InspectorTarget
        switch transport {
        case .stdio:
            target = InspectorTarget(name: "Untitled WIP Server", transport: .stdio, command: "", args: [])
        case .http:
            target = InspectorTarget(name: "Local HTTP MCP", transport: .http, url: "http://localhost:8080/mcp")
        }
        loadTarget(target)
    }

    public func syncArgumentsFromLine() {
        activeTarget.args = InspectorTarget.parseArgumentLine(argumentsLine)
    }

    public func saveCurrentTarget() async {
        syncArgumentsFromLine()
        guard let store = targetStore else { return }
        if activeTarget.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            activeTarget.name = activeTarget.transport == .stdio
                ? (URL(fileURLWithPath: activeTarget.command).lastPathComponent)
                : (URL(string: activeTarget.url)?.host ?? "WIP Server")
        }
        do {
            savedTargets = try await store.saveTarget(activeTarget)
        } catch {
            connectionError = "Could not save target: \(error.localizedDescription)"
        }
    }

    public func deleteSavedTarget(id: UUID) async {
        guard let store = targetStore else { return }
        do {
            savedTargets = try await store.deleteTarget(id: id)
        } catch {
            connectionError = "Could not delete target: \(error.localizedDescription)"
        }
    }

    public func connect(secretStore: any SecretStore, simulatedDemo: Bool) async {
        if isConnected {
            await disconnect()
        }
        syncArgumentsFromLine()
        isConnecting = true
        connectionError = nil
        executionError = nil
        defer { isConnecting = false }

        do {
            let outcome = try await session.connect(
                target: activeTarget,
                secretStore: secretStore,
                simulatedDemo: simulatedDemo
            )
            isConnected = true
            serverInfo = outcome.serverInfo
            if !simulatedDemo {
                await recordSuccessfulConnection(serverName: outcome.serverInfo.name)
            }
            tools = outcome.tools
            resources = outcome.resources
            resourceTemplates = outcome.resourceTemplates
            prompts = outcome.prompts
            wireEntries = outcome.wireEntries
            stdoutPollutants = outcome.stdoutPollutants
            protocolAudit = MCPProtocolLinter.audit(
                serverInfo: outcome.serverInfo,
                tools: outcome.tools,
                stdoutPollutants: outcome.stdoutPollutants
            )
            callHistory = []
            pingLatencyMs = nil
            lastToolResult = nil
            lastResourceResult = nil
            lastPromptResult = nil
            lastCustomRPCResult = nil

            if let firstTool = tools.first {
                selectTool(firstTool)
            } else {
                selectedToolName = nil
            }
            selectedResourceURI = resources.first?.uri
            if let firstPrompt = prompts.first {
                selectPrompt(firstPrompt)
            } else {
                selectedPromptName = nil
            }
            startWirePolling()
        } catch {
            isConnected = false
            serverInfo = nil
            wireEntries = await session.currentWireEntries()
            connectionError = error.localizedDescription
            Self.logger.error("Inspector connect failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    public func disconnect() async {
        wirePollTask?.cancel()
        wirePollTask = nil
        await session.disconnect()
        isConnected = false
        serverInfo = nil
        stdoutPollutants = []
        protocolAudit = nil
        tools = []
        resources = []
        resourceTemplates = []
        prompts = []
        pingLatencyMs = nil
        selectedToolName = nil
        selectedResourceURI = nil
        selectedPromptName = nil
        wireEntries = await session.currentWireEntries()
    }

    public func refreshCapabilities() async {
        guard isConnected else { return }
        isExecuting = true
        executionError = nil
        defer { isExecuting = false }

        if serverInfo?.capabilities.tools == true {
            tools = (try? await session.listTools()) ?? tools
        }
        if serverInfo?.capabilities.resources == true {
            resources = (try? await session.listResources()) ?? resources
        }
        if serverInfo?.capabilities.prompts == true {
            prompts = (try? await session.listPrompts()) ?? prompts
        }
        wireEntries = await session.currentWireEntries()
    }

    public func selectTool(_ tool: InspectorTool) {
        selectedToolName = tool.name
        executionError = nil
        lastToolResult = nil
        var defaults: [String: String] = [:]
        for field in tool.fields {
            if let def = field.defaultValue {
                defaults[field.name] = def
            } else if case .boolean = field.type {
                defaults[field.name] = "false"
            } else if case .enumChoice(let choices) = field.type, let first = choices.first {
                defaults[field.name] = first
            } else if case .json = field.type {
                defaults[field.name] = "{}"
            } else {
                defaults[field.name] = ""
            }
        }
        toolFormValues = defaults
        syncRawJSONFromForm()
    }

    public func selectPrompt(_ prompt: InspectorPrompt) {
        selectedPromptName = prompt.name
        executionError = nil
        lastPromptResult = nil
        var defaults: [String: String] = [:]
        for arg in prompt.arguments {
            defaults[arg.name] = ""
        }
        promptArguments = defaults
    }

    public func syncRawJSONFromForm() {
        guard let tool = selectedTool else {
            rawArgumentsJSON = "{}"
            return
        }
        if let json = try? InspectorSchemaParser.buildArgumentsJSON(fields: tool.fields, values: toolFormValues) {
            rawArgumentsJSON = json
        }
    }

    public func runSelectedTool() async {
        guard isConnected, let tool = selectedTool else { return }
        isExecuting = true
        executionError = nil
        defer { isExecuting = false }

        do {
            let argsJSON: String
            switch inputMode {
            case .form:
                argsJSON = try InspectorSchemaParser.buildArgumentsJSON(fields: tool.fields, values: toolFormValues)
                rawArgumentsJSON = argsJSON
            case .rawJSON:
                argsJSON = rawArgumentsJSON
            }
            let result = try await session.callTool(name: tool.name, argumentsJSON: argsJSON)
            lastToolResult = result
            lastToolArgumentsJSON = argsJSON
            if let elicit = result.elicitation {
                activateElicitation(elicit)
            } else {
                pendingElicitation = nil
            }
            callHistory.insert(
                InspectorCallHistoryItem(
                    toolName: tool.name,
                    argumentsJSON: argsJSON,
                    latencyMs: result.latencyMs,
                    succeeded: result.succeeded
                ),
                at: 0
            )
            if callHistory.count > 20 { callHistory.removeLast() }
            wireEntries = await session.currentWireEntries()
        } catch {
            executionError = error.localizedDescription
            wireEntries = await session.currentWireEntries()
        }
    }

    public func clearWireLog() async {
        await session.clearWireEntries()
        wireEntries = []
    }
}

extension InspectorState {
    public func readSelectedResource() async {
        guard isConnected, let uri = selectedResourceURI else { return }
        isExecuting = true
        executionError = nil
        defer { isExecuting = false }

        do {
            lastResourceResult = try await session.readResource(uri: uri)
            wireEntries = await session.currentWireEntries()
        } catch {
            executionError = error.localizedDescription
            wireEntries = await session.currentWireEntries()
        }
    }

    public func runSelectedPrompt() async {
        guard isConnected, let prompt = selectedPrompt else { return }
        isExecuting = true
        executionError = nil
        defer { isExecuting = false }

        do {
            lastPromptResult = try await session.getPrompt(name: prompt.name, arguments: promptArguments)
            wireEntries = await session.currentWireEntries()
        } catch {
            executionError = error.localizedDescription
            wireEntries = await session.currentWireEntries()
        }
    }

    func startWirePolling() {
        wirePollTask?.cancel()
        wirePollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(750))
                guard let self, !Task.isCancelled, self.isConnected else { break }
                let latest = await self.session.currentWireEntries()
                if latest.count != self.wireEntries.count || latest.last?.id != self.wireEntries.last?.id {
                    self.wireEntries = latest
                }
            }
        }
    }
}
