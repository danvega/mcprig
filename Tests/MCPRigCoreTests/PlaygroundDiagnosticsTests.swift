import Foundation
@testable import MCPRigCore
import Testing

@Suite("Playground Protocol Linter, Saved Tool Tests & Reconnect Diff")
struct PlaygroundDiagnosticsTests {
    @Test("Protocol linter flags stdout pollution, missing docs, heavy schemas, and generic names")
    func protocolLinterDetectsIssues() {
        let info = InspectorServerInfo(
            name: "coffee-orders",
            version: "1.0.0",
            protocolVersion: "2026-07-28 (stateless)",
            capabilities: InspectorCapabilities(tools: true, resources: false, prompts: false),
            connectLatencyMs: 12
        )
        let tools = [
            InspectorTool(
                name: "run",
                description: "",
                estimatedTokens: 920,
                inputSchemaJSON: "{}",
                fields: [
                    InspectorSchemaField(
                        name: "drink",
                        type: .string,
                        description: "",
                        isRequired: true,
                        defaultValue: nil
                    ),
                ]
            ),
        ]

        let report = MCPProtocolLinter.audit(
            serverInfo: info,
            tools: tools,
            stdoutPollutants: ["Started CoffeeOrdersApplication in 1.2s"]
        )

        #expect(report.criticalCount == 1)
        #expect(report.warningCount == 3)
        #expect(report.score < 60)
        #expect(report.findings.contains { $0.id == "stdout.pollution" })
        #expect(report.findings.contains { $0.id == "tools.missingDescription" })
        #expect(report.findings.contains { $0.id == "tools.heavySchemas" })
        #expect(report.findings.contains { $0.id == "tools.missingParamDescriptions" })
        #expect(report.findings.contains { $0.id == "tools.genericNames" })
        #expect(report.findings.contains { $0.id == "protocol.stateless" })
    }

    @Test("Clean well-documented server earns A+ audit score")
    func cleanServerEarnsAPlus() {
        let info = InspectorServerInfo(
            name: "coffee-orders",
            version: "1.0.0",
            protocolVersion: "2026-07-28 (stateless)",
            capabilities: InspectorCapabilities(tools: true, resources: false, prompts: false),
            connectLatencyMs: 8
        )
        let tools = [
            InspectorTool(
                name: "coffee_get_menu",
                description: "List all available coffee drinks and current prices.",
                estimatedTokens: 110,
                inputSchemaJSON: "{}",
                fields: []
            ),
        ]

        let report = MCPProtocolLinter.audit(serverInfo: info, tools: tools, stdoutPollutants: [])
        #expect(report.score == 100)
        #expect(report.grade == "A+")
        #expect(report.issueCount == 0)
    }

    @Test("Tool diff engine detects added, removed, modified tools and exact token delta")
    func toolDiffDetectsChanges() {
        let before = [
            InspectorTool(name: "get-menu", description: "Old desc", estimatedTokens: 100, inputSchemaJSON: "{}", fields: []),
            InspectorTool(name: "legacy-ping", description: "Ping", estimatedTokens: 60, inputSchemaJSON: "{}", fields: []),
        ]
        let after = [
            InspectorTool(name: "get-menu", description: "Updated desc", estimatedTokens: 120, inputSchemaJSON: "{}", fields: []),
            InspectorTool(name: "cancel-order", description: "Cancel", estimatedTokens: 90, inputSchemaJSON: "{}", fields: []),
        ]

        let diff = MCPProtocolLinter.diffTools(previous: before, current: after)
        #expect(diff.hasChanges == true)
        #expect(diff.addedTools == ["cancel-order"])
        #expect(diff.removedTools == ["legacy-ping"])
        #expect(diff.modifiedTools == ["get-menu"])
        #expect(diff.tokenDelta == 50)
        #expect(diff.compactSummary.contains("+1 added"))
        #expect(diff.compactSummary.contains("-1 removed"))
        #expect(diff.compactSummary.contains("~1 changed"))
        #expect(diff.compactSummary.contains("+50 tok"))
    }

    @Test("Saved tool test store persists, updates smoke-test results, and deletes cleanly")
    func savedToolTestStoreRoundTrip() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcprig-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = InspectorTestSuiteStore(storageRoot: tempDir)
        let target = InspectorTarget(name: "Coffee Orders", transport: .http, url: "http://localhost:8080/mcp/")
        let key = InspectorTestSuiteStore.targetKey(for: target)
        #expect(key == "http::http://localhost:8080/mcp")

        let savedCall = SavedToolTestCall(
            targetKey: key,
            name: "Order Oat Latte",
            toolName: "place-order",
            argumentsJSON: #"{"drink":"Oat Latte"}"#
        )
        let afterSave = try await store.save(savedCall)
        #expect(afterSave.count == 1)

        let status = SavedToolTestStatus(passed: true, latencyMs: 18.4, summary: "Order #42 placed")
        let afterRecord = try await store.recordResult(status, for: savedCall.id)
        #expect(afterRecord.first?.lastResult?.passed == true)

        let reloaded = await store.loadAll()
        #expect(reloaded.count == 1)
        #expect(reloaded.first?.name == "Order Oat Latte")

        let afterDelete = try await store.delete(id: savedCall.id)
        #expect(afterDelete.isEmpty)
    }

    @Test("Stdio server printing non-JSON banner on stdout surfaces clear stdout pollution error")
    func stdioStdoutPollutionErrorDetected() async {
        let session = MCPInspectorSession()
        let target = InspectorTarget(
            name: "Polluted Stdio",
            transport: .stdio,
            command: "/bin/sh",
            args: ["-c", "echo 'Started Spring Boot banner on stdout'; sleep 0.1"]
        )

        do {
            _ = try await session.connect(target: target, secretStore: InMemorySecretStore())
            Issue.record("Expected stdout pollution failure")
        } catch {
            #expect(error.localizedDescription.contains("Non-JSON output detected on stdout"))
            #expect(error.localizedDescription.contains("Started Spring Boot banner"))
        }
    }
}
