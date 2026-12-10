import MCPRigCore
import SwiftUI

struct ClientsAndServersView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        HorizontalSplitPane(
            idealLeadingWidth: 440,
            minLeadingWidth: 360,
            minTrailingWidth: 390
        ) {
            serverListPane
        } trailing: {
            serverInspectorPane
        }
        .navigationTitle("Clients & Servers")
    }

    private var serverListPane: some View {
        let selectedMalformed = appState.selectedClientFilter.flatMap { filter in
            appState.malformedClients.first { $0.client == filter }
        }

        return VStack(spacing: 0) {
            clientFilterBar
            Divider()

            if let malformed = selectedMalformed {
                malformedRecoveryView(for: malformed)
            } else if appState.filteredServers.isEmpty {
                emptyServersView
            } else {
                List(appState.filteredServers, selection: Binding(
                    get: { appState.selectedServerID },
                    set: { appState.selectedServerID = $0 }
                )) { server in
                    serverRow(server)
                        .tag(server.id)
                        .contextMenu {
                            serverContextMenu(for: server)
                        }
                }
                .listStyle(.inset)
            }
        }
    }

    private func malformedRecoveryView(for snapshot: MCPClientSnapshot) -> some View {
        let latestBackup = appState.latestBackup(for: snapshot.client)
        return VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 36))
                .foregroundStyle(.red)
                .accessibilityHidden(true)

            Text("\(snapshot.client.displayName) Config Has Invalid JSON")
                .font(.headline)

            Text(snapshot.parseError ?? "Syntax error while parsing configuration file.")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            Text(snapshot.configURL.path)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(2)

            HStack(spacing: 8) {
                Button("View Raw File") {
                    appState.inspectingClientSnapshot = snapshot
                }
                .accessibilityIdentifier("malformed.viewRaw")

                Button("Open in Editor") {
                    appState.openInDefaultEditor(snapshot.configURL)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("malformed.openEditor")

                Button("Reveal in Finder") {
                    appState.revealInFinder(snapshot.configURL)
                }
                .accessibilityIdentifier("malformed.revealFinder")

                if let backup = latestBackup {
                    Button("Restore Latest Backup") {
                        Task { await appState.restoreBackup(backup) }
                    }
                    .tint(.orange)
                    .accessibilityIdentifier("malformed.restoreBackup")
                }

                Button("Rescan") {
                    Task { await appState.rescanManually() }
                }
                .accessibilityIdentifier("malformed.rescan")
            }
            .controlSize(.small)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyServersView: some View {
        let hasActiveFilters = appState.selectedClientFilter != nil || !appState.searchText.isEmpty
        return ContentUnavailableView {
            Label(
                hasActiveFilters ? "No Matching Servers" : "No MCP Servers Discovered",
                systemImage: "server.rack"
            )
        } description: {
            Text(
                hasActiveFilters
                    ? "No configured servers matched your current client filter or search query."
                    : "No MCP client configs were found in this workspace yet."
            )
        } actions: {
            if hasActiveFilters {
                Button("Clear Filters") {
                    appState.selectedClientFilter = nil
                    appState.searchText = ""
                }
                .buttonStyle(.borderedProminent)
            } else {
                if !appState.hideDemoWorkspace {
                    Button("Try Demo Workspace") {
                        appState.requestWorkspaceModeSwitch(.demo)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("Rescan") {
                    Task { await appState.rescanManually() }
                }
            }
        }
    }

    private var clientFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                filterChip(
                    title: "All (\(appState.allServers.count))",
                    isSelected: appState.selectedClientFilter == nil,
                    hasError: false
                ) {
                    appState.selectedClientFilter = nil
                }
                ForEach(appState.discoveredClients) { snap in
                    filterChip(
                        title: "\(snap.client.displayName) (\(snap.servers.count))",
                        isSelected: appState.selectedClientFilter == snap.client,
                        hasError: snap.parseError != nil
                    ) {
                        appState.selectedClientFilter = snap.client
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private func filterChip(
        title: String,
        isSelected: Bool,
        hasError: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if hasError {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(
                isSelected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
                in: Capsule()
            )
            .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hasError ? "\(title), syntax error" : title)
        .accessibilityIdentifier("servers.filter.\(title)")
    }

    private func serverRow(_ server: MCPServerConfig) -> some View {
        let findings = appState.findings(for: server)
        let hasPlaintext = findings.contains { !$0.isKeychainReference }
        let tokens = appState.effectiveTokens(for: server)

        return HStack(spacing: 10) {
            Circle()
                .fill(server.enabled ? Color.green : Color.secondary.opacity(0.4))
                .frame(width: 8, height: 8)
                .accessibilityLabel(server.enabled ? "Enabled" : "Disabled")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(server.name)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Text(server.client.displayName)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                    if server.isWrappedByProxy {
                        Image(systemName: "waveform.path.ecg")
                            .font(.caption)
                            .foregroundStyle(.blue)
                            .help("Routed through MCP Rig Proxy")
                            .accessibilityLabel("Proxied")
                    }
                    if hasPlaintext {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .help("Plaintext secret exposed in config")
                            .accessibilityLabel("Plaintext secret warning")
                    }
                }
                Text(appState.displayRedactor.redact(server.transport.summary))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Text("\(TokenEstimator.formatCompact(tokens)) tok")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .help("Estimated or measured tool schema token footprint")

            Toggle("", isOn: Binding(
                get: { server.enabled },
                set: { _ in Task { await appState.toggleServer(server) } }
            ))
            .toggleStyle(.switch)
            .controlSize(.mini)
            .labelsHidden()
            .accessibilityLabel("Enable \(server.name)")
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("server.row.\(server.id)")
    }

    @ViewBuilder
    private func serverContextMenu(for server: MCPServerConfig) -> some View {
        Button(server.enabled ? "Disable Server" : "Enable Server") {
            Task { await appState.toggleServer(server) }
        }
        if case .stdio = server.transport {
            Button("Probe Tools & Tokens") {
                Task { await appState.probeServer(server) }
            }
            if !server.isWrappedByProxy {
                Button("Wrap with MCP Rig Proxy") {
                    Task { await appState.toggleProxyWrap(for: server) }
                }
            }
        }
        Button("Edit Server…") {
            appState.editingServer = server
        }
        Button("Copy to Other Clients…") {
            appState.copyingServer = server
        }
        Divider()
        Button("Copy Launch Summary") {
            let safeSummary = appState.makeCurrentSecretRedactor().redact(server.transport.summary)
            appState.copyTransient(safeSummary, label: "redacted server command")
        }
        if let snap = appState.snapshots.first(where: { $0.client == server.client }) {
            Button("Inspect Client JSON…") {
                appState.inspectingClientSnapshot = snap
            }
            Button("Reveal Config in Finder") {
                appState.revealInFinder(snap.configURL)
            }
        }
    }

    @ViewBuilder
    private var serverInspectorPane: some View {
        if let server = appState.selectedServer {
            ServerDetailInspector(server: server)
        } else {
            ContentUnavailableView(
                "Select an MCP Server",
                systemImage: "sidebar.right",
                description: Text(
                    "Inspect launch arguments, probe live tools and token overhead, or migrate secrets to Keychain."
                )
            )
        }
    }
}
