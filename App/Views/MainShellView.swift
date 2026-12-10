import MCPRigCore
import SwiftUI

struct MainShellView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var bindableState = appState
        @Bindable var bindableInspector = appState.inspector

        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                if let error = appState.errorMessage {
                    errorBanner(error)
                }
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottomTrailing) {
                        if let status = appState.statusMessage {
                            statusToast(status)
                                .padding(16)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                    }
                    .animation(.easeOut(duration: 0.18), value: appState.statusMessage)
            }
        }
        .searchable(
            text: $bindableState.searchText,
            placement: .toolbar,
            prompt: appState.selectedSection.searchPrompt
        )
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !appState.hideDemoWorkspace {
                    Picker("Workspace", selection: Binding(
                        get: { appState.workspaceMode },
                        set: { next in
                            guard next != appState.workspaceMode else { return }
                            appState.requestWorkspaceModeSwitch(next)
                        }
                    )) {
                        ForEach(WorkspaceMode.allCases) { mode in
                            Text(mode.toolbarLabel).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .fixedSize()
                    .help("Switch between safe Demo Workspace and scanning your real Mac (⇧⌘M)")
                    .accessibilityLabel("Workspace Mode")
                    .accessibilityIdentifier("toolbar.workspaceMode")
                }

                Button {
                    appState.showingCommandPalette = true
                } label: {
                    Label("Commands", systemImage: "command")
                }
                .help("Open Command Palette (⌘K)")
                .accessibilityLabel("Open Command Palette")
                .accessibilityIdentifier("toolbar.commandPalette")

                Button {
                    appState.selectedSection = .servers
                    appState.showingNewServerSheet = true
                } label: {
                    Label("Add Server", systemImage: "plus")
                }
                .help("Add a new MCP server (⌘N)")
                .accessibilityLabel("Add MCP Server")
                .accessibilityIdentifier("toolbar.addServer")

                Button {
                    Task { await appState.rescanManually() }
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                        .symbolEffect(.rotate, isActive: appState.isLoading)
                }
                .disabled(appState.isLoading)
                .help("Rescan all MCP client configs (⌘R)")
                .accessibilityLabel("Rescan MCP Configs")
                .accessibilityIdentifier("toolbar.rescan")
            }
        }
        .sheet(item: Binding(
            get: { appState.pendingProfilePreview },
            set: { appState.pendingProfilePreview = $0 }
        )) { preview in
            ProfileDiffSheet(preview: preview)
                .environment(appState)
        }
        .sheet(item: Binding(
            get: { appState.pendingSecretMigration },
            set: { appState.pendingSecretMigration = $0 }
        )) { preview in
            SecretMigrationPreviewSheet(preview: preview)
                .environment(appState)
        }
        .sheet(
            isPresented: $bindableState.showingNewServerSheet,
            onDismiss: { appState.prefillNewServer = nil },
            content: {
                ServerEditorSheet(existing: nil, prefill: appState.prefillNewServer)
                    .environment(appState)
            }
        )
        .sheet(item: $bindableState.editingServer) { server in
            ServerEditorSheet(existing: server)
                .environment(appState)
        }
        .sheet(item: $bindableState.copyingServer) { server in
            CopyServerSheet(source: server)
                .environment(appState)
        }
        .sheet(isPresented: $bindableState.showingCommandPalette) {
            CommandPaletteSheet()
                .environment(appState)
        }
        .sheet(item: $bindableState.inspectingClientSnapshot) { snap in
            ClientConfigJSONSheet(snapshot: snap)
                .environment(appState)
        }
        .sheet(item: $bindableState.inspectingQuarantineAlert) { alert in
            QuarantineDiffSheet(alert: alert)
                .environment(appState)
        }
        .sheet(item: $bindableState.pendingImportBundle) { bundle in
            TeamBundleImportSheet(bundle: bundle)
                .environment(appState)
        }
        .sheet(isPresented: $bindableInspector.showingSaveTargetSheet) {
            SaveLabTargetSheet(existing: nil)
                .environment(appState)
        }
        .sheet(item: $bindableInspector.renamingTarget) { target in
            SaveLabTargetSheet(existing: target)
                .environment(appState)
        }
        .overlay {
            if appState.showingLaunchSplash {
                LaunchSplashOverlay()
                    .environment(appState)
                    .transition(.opacity.combined(with: .scale(scale: 1.02)))
                    .zIndex(50)
            }
        }
        .animation(.easeOut(duration: 0.28), value: appState.showingLaunchSplash)
    }

    private var sidebar: some View {
        @Bindable var bindableState = appState

        return List(selection: $bindableState.selectedSection) {
            Section("Control Center") {
                sidebarRow(.overview)
                sidebarRow(
                    .servers,
                    badge: appState.allServers.count,
                    badgeWarning: !appState.malformedClients.isEmpty
                )
                sidebarRow(
                    .inspector,
                    badge: appState.inspector.isConnected ? appState.inspector.tools.count : 0
                )
                sidebarRow(.profiles, badge: appState.profiles.count)
            }

            Section("Security & Diagnostics") {
                sidebarRow(
                    .secrets,
                    badge: appState.exposedSecrets.count + appState.quarantinedAlerts.count,
                    badgeWarning: !appState.exposedSecrets.isEmpty || !appState.quarantinedAlerts.isEmpty
                )
                sidebarRow(.traffic, badge: appState.trafficEvents.count)
                sidebarRow(
                    .processes,
                    badge: appState.runningProcesses.count,
                    badgeWarning: appState.orphanedProcessCount > 0
                )
                sidebarRow(.backups, badge: appState.backups.count)
            }

            if !appState.discoveredClients.isEmpty {
                Section("Discovered Clients") {
                    ForEach(appState.discoveredClients) { snap in
                        let isSelectedClient = appState.selectedSection == .servers
                            && appState.selectedClientFilter == snap.client
                        Button {
                            appState.selectedClientFilter = snap.client
                            appState.selectedSection = .servers
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: snap.client.sfSymbol)
                                    .foregroundStyle(isSelectedClient ? Color.accentColor : .secondary)
                                    .frame(width: 16)
                                Text(snap.client.displayName)
                                    .lineLimit(1)
                                Spacer()
                                if snap.parseError != nil {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundStyle(.red)
                                        .help("Malformed JSON: \(snap.parseError ?? "")")
                                        .accessibilityLabel("Malformed config file")
                                } else {
                                    Text("\(snap.activeServerCount)/\(snap.servers.count)")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(
                            isSelectedClient
                                ? Color.accentColor.opacity(0.14)
                                : Color.clear
                        )
                        .accessibilityLabel(
                            snap.parseError != nil
                                ? "\(snap.client.displayName), config syntax error"
                                : "\(snap.client.displayName), \(snap.activeServerCount) of \(snap.servers.count) active"
                        )
                        .accessibilityIdentifier("sidebar.client.\(snap.client.rawValue)")
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 210, ideal: 235, max: 280)
        .safeAreaInset(edge: .bottom) {
            sidebarFooter
        }
    }

    private func sidebarRow(_ section: SidebarSection, badge: Int = 0, badgeWarning: Bool = false) -> some View {
        NavigationLink(value: section) {
            HStack {
                Label(section.title, systemImage: section.sfSymbol)
                Spacer()
                if badge > 0 || badgeWarning {
                    Text(badge > 0 ? "\(badge)" : "!")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(
                            badgeWarning ? Color.orange.opacity(0.22) : Color.secondary.opacity(0.16),
                            in: Capsule()
                        )
                        .foregroundStyle(badgeWarning ? Color.orange : Color.secondary)
                }
            }
        }
        .accessibilityLabel(
            badgeWarning
                ? "\(section.title), \(badge > 0 ? "\(badge), " : "")attention needed"
                : (badge > 0 ? "\(section.title), \(badge)" : section.title)
        )
        .accessibilityIdentifier("sidebar.\(section.rawValue)")
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 6) {
                Circle()
                    .fill(appState.workspaceMode == .demo ? Color.blue : Color.green)
                    .frame(width: 8, height: 8)
                Text(appState.workspaceMode.displayName)
                    .font(.caption.weight(.semibold))
                Spacer()
                if appState.workspaceMode == .demo {
                    Button("Scan Mac") {
                        appState.requestWorkspaceModeSwitch(.liveMac)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .accessibilityIdentifier("sidebar.scanMyMac")
                } else if !appState.hideDemoWorkspace {
                    Button("Hide Demo") {
                        appState.hideDemoWorkspace = true
                        appState.flashStatus("Demo Workspace hidden (re-enable anytime in Settings)")
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                    .help("Remove the Demo switcher from the toolbar and always launch in Live Mac")
                    .accessibilityIdentifier("sidebar.hideDemo")
                }
            }
            .frame(minHeight: 18)
            Text(appState.workspaceMode.subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

private extension MainShellView {
    @ViewBuilder
    var detailContent: some View {
        switch appState.selectedSection {
        case .overview:
            OverviewView()
        case .servers:
            ClientsAndServersView()
        case .inspector:
            MCPInspectorView()
        case .profiles:
            ProfilesView()
        case .secrets:
            SecretsVaultView()
        case .traffic:
            TrafficInspectorView()
        case .processes:
            ProcessesView()
        case .backups:
            BackupsView()
        }
    }

    func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            Text(message)
                .font(.callout)
                .lineLimit(3)
                .textSelection(.enabled)
            Spacer()
            Button("Copy") {
                appState.copyTransient(message, label: "error message")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .accessibilityLabel("Copy error message")

            Button("Dismiss") {
                appState.dismissError()
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .accessibilityLabel("Dismiss error")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.12))
    }

    func statusToast(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(message)
                .font(.callout.weight(.medium))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().stroke(.quaternary, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        .allowsHitTesting(false)
    }
}
