import MCPRigCore
import SwiftUI

struct MainShellView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        @Bindable var bindableState = appState
        @Bindable var bindableInspector = appState.inspector
        @Bindable var bindableDiscover = appState.discover

        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                Divider()
                if let error = appState.errorMessage {
                    errorBanner(error)
                }
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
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
        .navigationTitle(appState.selectedSection.title)
        .searchable(
            text: $bindableState.searchText,
            placement: .toolbar,
            prompt: "Search servers, tools, secrets, or registry…"
        )
        .toolbarBackgroundVisibility(.visible, for: .windowToolbar)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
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
        .sheet(item: $bindableDiscover.installingItem) { item in
            DiscoverInstallSheet(item: item)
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

    private var sidebarPrimaryColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.92) : Color.black.opacity(0.88)
    }

    private var sidebarSecondaryColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.58) : Color.black.opacity(0.55)
    }

    private var sidebar: some View {
        @Bindable var bindableState = appState

        return List(selection: $bindableState.selectedSection) {
            Section {
                sidebarRow(.overview)
                sidebarRow(
                    .servers,
                    badge: appState.allServers.count,
                    badgeWarning: !appState.malformedClients.isEmpty
                )
                sidebarRow(.discover)
                sidebarRow(
                    .inspector,
                    badge: appState.inspector.isConnected ? appState.inspector.tools.count : 0
                )
                sidebarRow(.profiles, badge: appState.profiles.count)
            } header: {
                Text("Control Center")
                    .foregroundStyle(sidebarSecondaryColor)
            }

            Section {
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
            } header: {
                Text("Security & Diagnostics")
                    .foregroundStyle(sidebarSecondaryColor)
            }

            if !appState.discoveredClients.isEmpty {
                Section {
                    ForEach(appState.discoveredClients) { snap in
                        let isSelectedClient = appState.selectedSection == .servers
                            && appState.selectedClientFilter == snap.client
                        Button {
                            appState.selectedClientFilter = snap.client
                            appState.selectedSection = .servers
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: snap.client.sfSymbol)
                                    .foregroundStyle(isSelectedClient ? Color.accentColor : sidebarSecondaryColor)
                                    .frame(width: 16)
                                Text(snap.client.displayName)
                                    .foregroundStyle(sidebarPrimaryColor)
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
                                        .foregroundStyle(sidebarSecondaryColor)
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
                } header: {
                    Text("Discovered Clients")
                        .foregroundStyle(sidebarSecondaryColor)
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 210, ideal: 235, max: 280)
        .safeAreaInset(edge: .bottom) {
            WorkspaceSwitcherFooter()
        }
    }

    private func sidebarRow(_ section: SidebarSection, badge: Int = 0, badgeWarning: Bool = false) -> some View {
        let isSelected = appState.selectedSection == section
        return NavigationLink(value: section) {
            HStack {
                Label {
                    Text(section.title)
                        .foregroundStyle(isSelected ? Color.white : sidebarPrimaryColor)
                } icon: {
                    Image(systemName: section.sfSymbol)
                        .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                }
                Spacer()
                if badge > 0 || badgeWarning {
                    Text(badge > 0 ? "\(badge)" : "!")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(
                            isSelected
                                ? Color.white.opacity(0.24)
                                : (badgeWarning ? Color.orange.opacity(0.22) : Color.secondary.opacity(0.18)),
                            in: Capsule()
                        )
                        .foregroundStyle(
                            isSelected ? Color.white : (badgeWarning ? Color.orange : sidebarSecondaryColor)
                        )
                }
            }
        }
        .accessibilityLabel(
            badgeWarning
                ? "\(section.title), \(badge > 0 ? "\(badge), " : "")attention needed"
                : (badge > 0 ? "\(section.title), \(badge)" : section.title)
        )
        .listRowBackground(
            isSelected
                ? RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor)
                : RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.clear)
        )
        .accessibilityIdentifier("sidebar.\(section.rawValue)")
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
        case .discover:
            DiscoverView()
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
