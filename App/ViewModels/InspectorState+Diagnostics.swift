import Foundation
import MCPRigCore

extension InspectorState {
    public var activeTargetTestKey: String {
        InspectorTestSuiteStore.targetKey(for: activeTarget)
    }

    public var savedTestsForActiveTarget: [SavedToolTestCall] {
        let key = activeTargetTestKey
        return savedToolTests.filter { $0.targetKey == key }
    }

    /// Recomputes the Protocol & Schema Audit report from live tools & captured stdout pollution.
    public func refreshProtocolAudit() async {
        guard let info = serverInfo else {
            protocolAudit = nil
            return
        }
        let livePollutants = await session.currentStdoutPollutants()
        if !livePollutants.isEmpty {
            stdoutPollutants = livePollutants
        }
        protocolAudit = MCPProtocolLinter.audit(
            serverInfo: info,
            tools: tools,
            stdoutPollutants: stdoutPollutants
        )
    }

    /// Reconnects to the active MCP target and computes a tool/schema/token diff against
    /// the previously discovered toolset (ideal after rebuilding a local JAR / Node / Python server).
    public func reconnectAndDiff(secretStore: any SecretStore, simulatedDemo: Bool) async {
        let previousTools = tools
        let previousSelection = selectedToolName
        lastReconnectDiff = nil

        await connect(secretStore: secretStore, simulatedDemo: simulatedDemo)
        guard isConnected else { return }

        lastReconnectDiff = MCPProtocolLinter.diffTools(previous: previousTools, current: tools)
        if let previousSelection, let match = tools.first(where: { $0.name == previousSelection }) {
            selectTool(match)
        }
    }

    /// Returns the currently prepared JSON arguments string for the selected tool.
    public func currentPreparedArgumentsJSON() -> String {
        if inputMode == .form {
            syncRawJSONFromForm()
        }
        let trimmed = rawArgumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "{}" : trimmed
    }

    public func saveCurrentToolAsTest(named customName: String) async {
        guard let tool = selectedTool else { return }
        let cleanName = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? tool.name : cleanName
        let argsJSON = currentPreparedArgumentsJSON()

        let test = SavedToolTestCall(
            targetKey: activeTargetTestKey,
            name: finalName,
            toolName: tool.name,
            argumentsJSON: argsJSON
        )
        if let store = testSuiteStore {
            do {
                savedToolTests = try await store.save(test)
            } catch {
                executionError = "Could not save tool test: \(error.localizedDescription)"
            }
        } else {
            savedToolTests.insert(test, at: 0)
        }
    }

    public func deleteSavedToolTest(id: UUID) async {
        if let store = testSuiteStore {
            do {
                savedToolTests = try await store.delete(id: id)
            } catch {
                executionError = "Could not delete tool test: \(error.localizedDescription)"
            }
        } else {
            savedToolTests.removeAll { $0.id == id }
        }
    }

    public func loadSavedToolTest(_ test: SavedToolTestCall) {
        if let tool = tools.first(where: { $0.name == test.toolName }) {
            selectTool(tool)
        } else {
            selectedToolName = test.toolName
        }
        inputMode = .rawJSON
        rawArgumentsJSON = test.argumentsJSON
    }

    public func runSavedToolTest(_ test: SavedToolTestCall) async {
        guard isConnected else { return }
        loadSavedToolTest(test)
        isExecuting = true
        executionError = nil
        defer { isExecuting = false }

        do {
            let result = try await session.callTool(name: test.toolName, argumentsJSON: test.argumentsJSON)
            lastToolResult = result
            wireEntries = await session.currentWireEntries()
            let preview = result.blocks.first?.text?.prefix(80).description
                ?? (result.succeeded ? "Passed" : "Error")
            let status = SavedToolTestStatus(
                passed: result.succeeded,
                latencyMs: result.latencyMs,
                summary: preview
            )
            await recordTestStatus(status, for: test.id)
        } catch {
            executionError = error.localizedDescription
            wireEntries = await session.currentWireEntries()
            let status = SavedToolTestStatus(
                passed: false,
                latencyMs: 0,
                summary: error.localizedDescription
            )
            await recordTestStatus(status, for: test.id)
        }
    }

    /// Runs every saved tool test for the active server sequentially and records pass/fail + latency.
    public func runSmokeTestSuite() async {
        let suite = savedTestsForActiveTarget
        guard isConnected, !suite.isEmpty else { return }
        isRunningSmokeSuite = true
        defer { isRunningSmokeSuite = false }

        for test in suite {
            await runSavedToolTest(test)
        }
    }

    private func recordTestStatus(_ status: SavedToolTestStatus, for id: UUID) async {
        if let store = testSuiteStore {
            if let updated = try? await store.recordResult(status, for: id) {
                savedToolTests = updated
            }
        } else if let idx = savedToolTests.firstIndex(where: { $0.id == id }) {
            savedToolTests[idx].lastResult = status
        }
    }
}
