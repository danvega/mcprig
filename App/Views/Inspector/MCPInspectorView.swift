import SwitchboardCore
import SwiftUI

struct MCPInspectorView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let inspector = appState.inspector
        @Bindable var bindableInspector = inspector

        VStack(spacing: 0) {
            connectionBar(bindable: $bindableInspector)
            Divider()
            if let error = inspector.connectionError {
                inspectorErrorStrip(error)
                Divider()
            }
            if inspector.isConnected, let info = inspector.serverInfo {
                connectedStatusBar(info: info, bindable: $bindableInspector)
                Divider()
                activeTabBody
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ServerLabEmptyStateView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Server Lab")
        .sheet(isPresented: $bindableInspector.showingTargetConfigSheet) {
            InspectorTargetConfigSheet()
                .environment(appState)
        }
        .sheet(isPresented: $bindableInspector.showingAuthSheet) {
            ServerLabAuthSheet()
                .environment(appState)
        }
    }

    private func connectionBar(bindable: Bindable<InspectorState>) -> some View {
        let inspector = appState.inspector
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                targetPickerMenu

                Picker("Transport", selection: bindable.activeTarget.transport) {
                    ForEach(InspectorTransportKind.allCases) { kind in
                        Text(kind.shortLabel).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .disabled(inspector.isConnected || inspector.isConnecting)
                .accessibilityLabel("Inspector Transport")

                Spacer(minLength: 8)

                connectionActionButtons
            }

            HStack(spacing: 8) {
                if inspector.activeTarget.transport == .stdio {
                    TextField("Command (e.g., java, npx, uv, ./server)", text: bindable.activeTarget.command)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                        .frame(width: 210)
                        .disabled(inspector.isConnected || inspector.isConnecting)
                        .accessibilityLabel("Executable Command")

                    TextField("Arguments (e.g., -jar target/mcp.jar)", text: bindable.argumentsLine)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                        .disabled(inspector.isConnected || inspector.isConnecting)
                        .accessibilityLabel("Command Arguments")

                    Button {
                        inspector.browseForLocalArtifact()
                    } label: {
                        Label("Browse…", systemImage: "folder")
                    }
                    .disabled(inspector.isConnected || inspector.isConnecting)
                    .help("Pick a local .jar, .py, .ts/.js, or compiled binary from Finder")
                } else {
                    TextField("Endpoint URL (e.g., http://localhost:8080/mcp)", text: bindable.activeTarget.url)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                        .disabled(inspector.isConnected || inspector.isConnecting)
                        .accessibilityLabel("MCP HTTP Endpoint URL")
                }
            }

            targetMetadataRibbon
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    @ViewBuilder
    private var connectionActionButtons: some View {
        let inspector = appState.inspector
        Button {
            inspector.showingAuthSheet = true
        } label: {
            Label(
                "Auth",
                systemImage: inspector.authMode == .none ? "lock" : "lock.fill"
            )
            .foregroundStyle(inspector.authMode == .none ? .primary : Color.green)
        }
        .help("Configure Bearer/API Key/Basic Auth or run Visual OAuth 2.1 PKCE Debugger")

        Button {
            inspector.syncArgumentsFromLine()
            inspector.showingTargetConfigSheet = true
        } label: {
            Label("Config", systemImage: "slider.horizontal.3")
                .labelStyle(.iconOnly)
        }
        .help("Configure Name, Working Directory, Environment Variables & Headers")
        .accessibilityLabel("Target Settings")

        Button {
            Task {
                await inspector.saveCurrentTarget()
                appState.flashStatus("Saved '\(inspector.activeTarget.name)' to Inspector targets")
            }
        } label: {
            Label("Save", systemImage: "bookmark")
                .labelStyle(.iconOnly)
        }
        .help("Save this WIP server target for quick reuse")
        .accessibilityLabel("Save Target")

        Button {
            appState.installInspectorTargetToClient()
        } label: {
            Label("Install to Client…", systemImage: "square.and.arrow.down")
        }
        .controlSize(.regular)
        .help("Promote this tested MCP server into Claude Desktop, Claude Code, Cursor, or another client")

        if inspector.isConnected {
            Button(role: .destructive) {
                Task { await inspector.disconnect() }
            } label: {
                Label("Disconnect", systemImage: "stop.circle.fill")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("inspector.disconnect")
        } else {
            Button {
                Task { await appState.connectInspector() }
            } label: {
                if inspector.isConnecting {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Connecting…")
                    }
                } else {
                    Label("Connect", systemImage: "play.fill")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(inspector.isConnecting)
            .accessibilityIdentifier("inspector.connect")
        }
    }

    @ViewBuilder
    private var targetMetadataRibbon: some View {
        let target = appState.inspector.activeTarget
        if !target.env.isEmpty || !target.headers.isEmpty || !target.workingDirectory.isEmpty {
            HStack(spacing: 10) {
                if !target.workingDirectory.isEmpty {
                    Label(target.workingDirectory, systemImage: "folder")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !target.env.isEmpty {
                    Label("\(target.env.count) env", systemImage: "key")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if !target.headers.isEmpty {
                    Label("\(target.headers.count) headers", systemImage: "network")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var targetPickerMenu: some View {
        let inspector = appState.inspector
        return Menu {
            Section("New Ad-Hoc WIP Server") {
                Button("New Local stdio Server…") {
                    inspector.startNewBlankTarget(transport: .stdio)
                }
                Button("New Local HTTP / SSE Server…") {
                    inspector.startNewBlankTarget(transport: .http)
                }
            }

            if !inspector.savedTargets.isEmpty {
                Section("Saved WIP Targets") {
                    ForEach(inspector.savedTargets) { target in
                        Button {
                            inspector.loadTarget(target)
                        } label: {
                            Label(target.name, systemImage: target.transport == .stdio ? "terminal" : "globe")
                        }
                    }
                }
            }

            if !appState.allServers.isEmpty {
                Section("Load from Discovered Clients") {
                    ForEach(appState.allServers) { server in
                        Button("\(server.name) (\(server.client.displayName))") {
                            inspector.loadFromServer(server)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "wrench.and.screwdriver")
                Text(inspector.activeTarget.name.isEmpty ? "WIP Server" : inspector.activeTarget.name)
                    .lineLimit(1)
            }
            .frame(maxWidth: 160)
        }
        .disabled(inspector.isConnected || inspector.isConnecting)
        .help("Switch WIP targets or load any configured server")
    }

    private func connectedStatusBar(info: InspectorServerInfo, bindable: Bindable<InspectorState>) -> some View {
        let inspector = appState.inspector
        return HStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle()
                    .fill(info.isSimulated ? Color.blue : Color.green)
                    .frame(width: 8, height: 8)
                Text(info.name)
                    .font(.callout.weight(.semibold))
                if let version = info.version, !version.isEmpty {
                    Text("v\(version)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                Text("MCP \(info.protocolVersion)")
                    .font(.caption2.monospaced())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
                Text("\(Int(info.connectLatencyMs.rounded())) ms")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                Button {
                    Task { await inspector.pingServer() }
                } label: {
                    Label(
                        inspector.pingLatencyMs.map { "Ping \(Int($0.rounded()))ms" } ?? "Ping",
                        systemImage: "waveform.path.ecg"
                    )
                }
                .controlSize(.small)
                .help("Send native MCP ping request")

                if info.capabilities.logging {
                    Picker("Log", selection: Binding(
                        get: { inspector.logLevel },
                        set: { next in Task { await inspector.updateLogLevel(next) } }
                    )) {
                        ForEach(["debug", "info", "warning", "error"], id: \.self) { lvl in
                            Text(lvl).tag(lvl)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 82)
                    .help("Set MCP server logging level (logging/setLevel)")
                }
            }

            Spacer()

            Picker("Section", selection: bindable.selectedTab) {
                Text("Tools (\(inspector.tools.count))").tag(InspectorTab.tools)
                Text("Resources (\(inspector.resources.count))").tag(InspectorTab.resources)
                Text("Prompts (\(inspector.prompts.count))").tag(InspectorTab.prompts)
                Text(
                    inspector.stderrCount > 0
                        ? "Console (\(inspector.wireEntries.count) · \(inspector.stderrCount) err)"
                        : "Console (\(inspector.wireEntries.count))"
                ).tag(InspectorTab.console)
            }
            .pickerStyle(.segmented)
            .fixedSize()

            Button {
                Task { await inspector.refreshCapabilities() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(inspector.isExecuting)
            .help("Refresh tools, resources, and prompts from server")
            .accessibilityLabel("Refresh MCP Capabilities")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.background)
    }

    @ViewBuilder
    private var activeTabBody: some View {
        switch appState.inspector.selectedTab {
        case .tools:
            InspectorToolRunnerView()
        case .resources:
            InspectorResourcesView()
        case .prompts:
            InspectorPromptsView()
        case .console:
            InspectorConsoleView()
        }
    }
}

private extension MCPInspectorView {
    func inspectorErrorStrip(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.callout)
                .textSelection(.enabled)
            Spacer()
            Button("View Console") {
                appState.inspector.selectedTab = .console
            }
            .controlSize(.small)
            .disabled(appState.inspector.wireEntries.isEmpty)
            Button("Dismiss") {
                appState.inspector.connectionError = nil
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.11))
    }
}
