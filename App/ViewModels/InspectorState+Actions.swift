import AppKit
import Foundation
import SwitchboardCore

public enum ServerLabStarter: String, CaseIterable, Identifiable {
    case localHTTP
    case javaJar
    case nodeTypeScript
    case pythonUV
    case dockerStdio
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
                name: "Java / Spring AI JAR",
                transport: .stdio,
                command: "java",
                args: ["-jar", "target/my-mcp-server.jar"]
            ))
        case .nodeTypeScript:
            loadTarget(InspectorTarget(
                name: "Node / TypeScript MCP",
                transport: .stdio,
                command: "npx",
                args: ["tsx", "src/index.ts"]
            ))
        case .pythonUV:
            loadTarget(InspectorTarget(
                name: "Python / uv MCP",
                transport: .stdio,
                command: "uv",
                args: ["run", "server.py"]
            ))
        case .dockerStdio:
            loadTarget(InspectorTarget(
                name: "Docker MCP Container",
                transport: .stdio,
                command: "docker",
                args: ["run", "-i", "--rm", "my-mcp-server"]
            ))
        case .localBinary:
            loadTarget(InspectorTarget(
                name: "Go / Rust / Swift Binary",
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

    /// Lets developers pick a local `.jar`, `.py`, `.ts`/`.js`, or compiled binary from Finder
    /// and automatically fills the appropriate stdio launcher command, arguments, and working directory.
    public func browseForLocalArtifact() {
        let panel = NSOpenPanel()
        panel.title = "Choose MCP Server Binary, JAR, or Script"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let ext = url.pathExtension.lowercased()
        let baseName = url.deletingPathExtension().lastPathComponent
        let parentDir = url.deletingLastPathComponent().path

        let target: InspectorTarget
        switch ext {
        case "jar":
            target = InspectorTarget(
                name: baseName,
                transport: .stdio,
                command: "java",
                args: ["-jar", url.path],
                workingDirectory: parentDir
            )
        case "py":
            target = InspectorTarget(
                name: baseName,
                transport: .stdio,
                command: "uv",
                args: ["run", url.lastPathComponent],
                workingDirectory: parentDir
            )
        case "ts":
            target = InspectorTarget(
                name: baseName,
                transport: .stdio,
                command: "npx",
                args: ["tsx", url.path],
                workingDirectory: parentDir
            )
        case "js", "mjs", "cjs":
            target = InspectorTarget(
                name: baseName,
                transport: .stdio,
                command: "node",
                args: [url.path],
                workingDirectory: parentDir
            )
        default:
            target = InspectorTarget(
                name: url.lastPathComponent,
                transport: .stdio,
                command: url.path,
                args: [],
                workingDirectory: parentDir
            )
        }
        loadTarget(target)
    }

    public func activateElicitation(_ prompt: InspectorElicitationPrompt) {
        pendingElicitation = prompt
        var defaults: [String: String] = [:]
        for field in prompt.fields {
            if let def = field.defaultValue {
                defaults[field.name] = def
            } else if case .enumChoice(let choices) = field.type, let first = choices.first {
                defaults[field.name] = first
            } else if case .boolean = field.type {
                defaults[field.name] = "false"
            } else {
                defaults[field.name] = ""
            }
        }
        elicitationValues = defaults
    }

    public func respondToElicitation(action: String) async {
        guard isConnected, let tool = selectedTool, let prompt = pendingElicitation else { return }
        isExecuting = true
        executionError = nil
        defer { isExecuting = false }

        do {
            var entry: [String: Any] = ["action": action]
            if action == "accept" && prompt.mode == .form {
                let contentJSON = try InspectorSchemaParser.buildArgumentsJSON(
                    fields: prompt.fields,
                    values: elicitationValues
                )
                if let contentObj = try? JSONSerialization.jsonObject(with: Data(contentJSON.utf8)) {
                    entry["content"] = contentObj
                }
            }
            let payload: [String: Any] = [prompt.requestKey: entry]
            let respData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
            // swiftlint:disable:next optional_data_string_conversion
            let respJSON = String(decoding: respData, as: UTF8.self)

            let result = try await session.callTool(
                name: tool.name,
                argumentsJSON: lastToolArgumentsJSON,
                inputResponsesJSON: respJSON
            )
            lastToolResult = result
            if let nextPrompt = result.elicitation {
                activateElicitation(nextPrompt)
            } else {
                pendingElicitation = nil
            }
            wireEntries = await session.currentWireEntries()
        } catch {
            executionError = error.localizedDescription
            wireEntries = await session.currentWireEntries()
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

    public func suggestedSaveName() -> String {
        let current = activeTarget.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !InspectorTarget.genericPlaceholderNames.contains(current) {
            return current
        }
        if let liveName = serverInfo?.name.trimmingCharacters(in: .whitespacesAndNewlines),
           !liveName.isEmpty, liveName != "MCP Server", liveName != "Stateless MCP Server" {
            return liveName
        }
        if activeTarget.transport == .http, let host = URL(string: activeTarget.url)?.host {
            return host
        }
        let trimmedCmd = activeTarget.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCmd.isEmpty else { return "My MCP Server" }
        let cmdBase = URL(fileURLWithPath: trimmedCmd).lastPathComponent
        return cmdBase.isEmpty ? "My MCP Server" : cmdBase
    }

    public func saveCurrentTarget(named customName: String) async {
        let clean = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty {
            activeTarget.name = clean
        }
        await saveCurrentTarget()
    }

    public func renameSavedTarget(id: UUID, newName: String) async {
        guard let store = targetStore else { return }
        do {
            savedTargets = try await store.renameTarget(id: id, newName: newName)
            if activeTarget.id == id {
                activeTarget.name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        } catch {
            connectionError = "Could not rename target: \(error.localizedDescription)"
        }
    }

    func recordSuccessfulConnection(serverName: String) async {
        syncArgumentsFromLine()
        let currentName = activeTarget.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if InspectorTarget.genericPlaceholderNames.contains(currentName) {
            if let existing = savedTargets.first(where: { $0.matchesEndpoint(of: activeTarget) }),
               !InspectorTarget.genericPlaceholderNames.contains(existing.name.trimmingCharacters(in: .whitespacesAndNewlines)) {
                activeTarget.id = existing.id
                activeTarget.name = existing.name
            } else if !serverName.isEmpty, serverName != "MCP Server", serverName != "Stateless MCP Server" {
                activeTarget.name = serverName
            }
        }
        activeTarget.lastConnectedAt = Date()
        await saveCurrentTarget()
    }
}
