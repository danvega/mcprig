import Foundation
import SwitchboardCore

public enum ServerLabStarter: String, CaseIterable, Identifiable {
    case localHTTP
    case javaJar
    case localBinary
    case switchboardBuiltIn

    public var id: String { rawValue }
}

extension InspectorState {
    public func applyStarter(_ starter: ServerLabStarter, bundledProxyPath: String) {
        switch starter {
        case .localHTTP:
            loadTarget(InspectorTarget(
                name: "Local HTTP MCP",
                transport: .http,
                url: "http://localhost:8080/mcp"
            ))
        case .javaJar:
            loadTarget(InspectorTarget(
                name: "Spring AI / Java MCP",
                transport: .stdio,
                command: "java",
                args: ["-jar", "target/my-mcp-server.jar"]
            ))
        case .localBinary:
            loadTarget(InspectorTarget(
                name: "Local Script / Binary",
                transport: .stdio,
                command: "",
                args: []
            ))
        case .switchboardBuiltIn:
            loadTarget(InspectorTarget(
                name: "Switchboard Built-in MCP",
                transport: .stdio,
                command: bundledProxyPath,
                args: ["mcp"]
            ))
        }
    }

    public func pingServer() async {
        guard isConnected else { return }
        executionError = nil
        do {
            pingLatencyMs = try await session.ping()
            wireEntries = await session.currentWireEntries()
        } catch {
            executionError = error.localizedDescription
            wireEntries = await session.currentWireEntries()
        }
    }

    public func updateLogLevel(_ level: String) async {
        logLevel = level
        guard isConnected else { return }
        do {
            try await session.setLoggingLevel(level)
            wireEntries = await session.currentWireEntries()
        } catch {
            executionError = error.localizedDescription
            wireEntries = await session.currentWireEntries()
        }
    }

    public func readCustomResourceURI() async {
        let uri = customResourceURI.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isConnected, !uri.isEmpty else { return }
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

    public func runCustomRPC() async {
        guard isConnected else { return }
        isExecuting = true
        executionError = nil
        defer { isExecuting = false }
        do {
            lastCustomRPCResult = try await session.sendCustomRPC(
                method: customRPCMethod,
                paramsJSON: customRPCParamsJSON
            )
            wireEntries = await session.currentWireEntries()
        } catch {
            executionError = error.localizedDescription
            wireEntries = await session.currentWireEntries()
        }
    }

    public func rerunHistoryItem(_ item: InspectorCallHistoryItem) async {
        guard let tool = tools.first(where: { $0.name == item.toolName }) else { return }
        selectedToolName = tool.name
        inputMode = .rawJSON
        rawArgumentsJSON = item.argumentsJSON
        await runSelectedTool()
    }
}
