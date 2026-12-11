import Foundation
import MCPRigCore
import SwiftUI

extension VisualAuditRunner {
    static func makeConnectedPlaygroundSpec(size: CGSize, darkMode: Bool = false) -> Spec {
        let connected = AppState(autoStart: false)
        connected.showingLaunchSplash = false
        connected.hideDemoWorkspace = false
        connected.selectedSection = .inspector
        connected.inspector.isConnected = true
        connected.inspector.activeTarget = InspectorTarget(
            name: "Coffee Orders",
            transport: .http,
            url: "http://localhost:8080/mcp"
        )
        let serverInfo = InspectorServerInfo(
            name: "coffee-orders",
            version: "1.0.0",
            protocolVersion: "2026-07-28 (stateless)",
            capabilities: InspectorCapabilities(tools: true, resources: false, prompts: false),
            connectLatencyMs: 14
        )
        connected.inspector.serverInfo = serverInfo
        connected.inspector.tools = [
            InspectorTool(
                name: "get-menu",
                description: "List the drinks on the menu with their prices",
                estimatedTokens: 101,
                inputSchemaJSON: "{}",
                fields: []
            ),
            InspectorTool(
                name: "place-order",
                description: "Place a coffee drink order for pickup",
                estimatedTokens: 134,
                inputSchemaJSON: "{}",
                fields: []
            ),
        ]
        connected.inspector.selectedToolName = "get-menu"
        let testKey = InspectorTestSuiteStore.targetKey(for: connected.inspector.activeTarget)
        connected.inspector.savedToolTests = [
            SavedToolTestCall(
                targetKey: testKey,
                name: "Menu Check",
                toolName: "get-menu",
                argumentsJSON: "{}",
                lastResult: SavedToolTestStatus(passed: true, latencyMs: 12, summary: "Latte $4.50")
            ),
            SavedToolTestCall(
                targetKey: testKey,
                name: "Order Oat Latte",
                toolName: "place-order",
                argumentsJSON: #"{"drink":"Oat Latte"}"#,
                lastResult: SavedToolTestStatus(passed: true, latencyMs: 18, summary: "Order #42")
            ),
        ]
        connected.inspector.protocolAudit = MCPProtocolLinter.audit(
            serverInfo: serverInfo,
            tools: connected.inspector.tools,
            stdoutPollutants: []
        )
        connected.inspector.lastReconnectDiff = InspectorToolDiff(
            addedTools: ["cancel-order"],
            removedTools: [],
            modifiedTools: ["get-menu"],
            previousToolCount: 1,
            currentToolCount: 2,
            tokenDelta: 134,
            reconnectedAt: Date()
        )
        return Spec(
            name: darkMode ? "Playground (Connected Tools Dark)" : "Playground (Connected Tools)",
            file: darkMode ? "04b-playground-dark.png" : "04-playground-connected.png",
            size: size,
            checkHorizontalOverflow: false,
            darkMode: darkMode,
            view: AnyView(MainShellView().environment(connected))
        )
    }

    static var sampleProtocolAuditReport: ProtocolAuditReport {
        let info = InspectorServerInfo(
            name: "coffee-orders",
            version: "1.0.0",
            protocolVersion: "2026-07-28 (stateless)",
            capabilities: InspectorCapabilities(tools: true, resources: false, prompts: false),
            connectLatencyMs: 14
        )
        let tools = [
            InspectorTool(name: "run", description: "", estimatedTokens: 860, inputSchemaJSON: "{}", fields: []),
            InspectorTool(
                name: "get-menu",
                description: "List coffee drinks and prices.",
                estimatedTokens: 101,
                inputSchemaJSON: "{}",
                fields: []
            ),
        ]
        return MCPProtocolLinter.audit(
            serverInfo: info,
            tools: tools,
            stdoutPollutants: ["Started CoffeeOrdersApplication in 1.18s (process running for 1.6)"]
        )
    }
}
