import MCPRigCore
import SwiftUI

@main
struct MCPRigApp: App {
    @State private var appState = AppState()
    @State private var appUpdater = AppUpdater()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openURL) private var openURL

    init() {
        if let auditDir = VisualAuditRunner.outputDirectoryFromArguments() {
            Task { @MainActor in
                await VisualAuditRunner.runAndExit(outputDir: auditDir)
            }
        }
    }

    var body: some Scene {
        WindowGroup("MCP Rig", id: "main") {
            MainShellView()
                .environment(appState)
                .preferredColorScheme(appState.appearanceMode.colorScheme)
                .frame(minWidth: 1020, minHeight: 660)
        }
        .defaultSize(width: 1220, height: 780)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About MCP Rig") {
                    openWindow(id: "about")
                }

                Button("Check for Updates…") {
                    appUpdater.checkForUpdates()
                }
                .disabled(!appUpdater.canTriggerCheck)
            }

            CommandGroup(replacing: .newItem) {
                Button("New MCP Server…") {
                    appState.selectedSection = .servers
                    appState.showingNewServerSheet = true
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("Edit Selected Server…") {
                    if let selected = appState.selectedServer {
                        appState.editingServer = selected
                    }
                }
                .keyboardShortcut("e", modifiers: .command)
                .disabled(appState.selectedServer == nil)
            }

            CommandMenu("Navigate") {
                Button("Command Palette…") {
                    appState.showingCommandPalette = true
                }
                .keyboardShortcut("k", modifiers: .command)

                Divider()

                ForEach(Array(SidebarSection.allCases.enumerated()), id: \.element.id) { idx, section in
                    Button(section.title) {
                        appState.selectedSection = section
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(idx + 1)")), modifiers: .command)
                }

                Divider()

                Button("Rescan MCP Configs") {
                    Task { await appState.rescanManually() }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Open Playground") {
                    appState.selectedSection = .inspector
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                if !appState.hideDemoWorkspace {
                    Button(appState.workspaceMode == .demo ? "Switch to Live Mac Scan" : "Switch to Demo Workspace") {
                        let next: WorkspaceMode = appState.workspaceMode == .demo ? .liveMac : .demo
                        appState.requestWorkspaceModeSwitch(next)
                    }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                }

                Divider()

                Button("Copy Built-in MCP Rig Server Config") {
                    appState.copyBuiltInMCPServerConfig()
                }
            }

            CommandGroup(after: .toolbar) {
                Divider()

                Button("Zoom In") {
                    appState.increaseCodeFontSize()
                }
                .keyboardShortcut("+", modifiers: .command)
                .disabled(!appState.canIncreaseCodeFontSize)

                Button("Zoom Out") {
                    appState.decreaseCodeFontSize()
                }
                .keyboardShortcut("-", modifiers: .command)
                .disabled(!appState.canDecreaseCodeFontSize)

                Button("Actual Size") {
                    appState.resetCodeFontSize()
                }
                .keyboardShortcut("0", modifiers: .command)
                .disabled(appState.codeFontSize == AppState.defaultCodeFontSize)
            }

            CommandGroup(replacing: .help) {
                Button("MCP Rig Documentation") {
                    if let url = SupportLinks.documentationURL { openURL(url) }
                }

                Button("Troubleshooting Guide") {
                    if let url = SupportLinks.troubleshootingURL { openURL(url) }
                }

                Divider()

                Button("Report a Bug…") {
                    if let url = SupportLinks.currentBugReportURL() { openURL(url) }
                }

                Button("Request a Feature…") {
                    if let url = SupportLinks.featureRequestURL { openURL(url) }
                }

                Button("Ask a Question / Give Feedback…") {
                    if let url = SupportLinks.discussionsURL { openURL(url) }
                }

                Divider()

                Button("View Releases & Changelog") {
                    if let url = SupportLinks.releasesURL { openURL(url) }
                }
            }
        }

        Window("About MCP Rig", id: "about") {
            AboutView()
                .environment(appState)
                .environment(appUpdater)
                .preferredColorScheme(appState.appearanceMode.colorScheme)
        }
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarContentView()
                .environment(appState)
                .preferredColorScheme(appState.appearanceMode.colorScheme)
        } label: {
            let showWarning = appState.workspaceMode == .liveMac && !appState.exposedSecrets.isEmpty
            HStack(spacing: 4) {
                Image(systemName: showWarning ? "exclamationmark.shield.fill" : "switch.2")
                Text(appState.workspaceMode == .demo ? "Demo" : "\(appState.activeServers.count)")
                    .monospacedDigit()
            }
            .accessibilityLabel(
                showWarning
                    ? "MCP Rig — \(appState.exposedSecrets.count) exposed secrets"
                    : "MCP Rig — Native macOS MCP Workbench"
            )
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(appState)
                .environment(appUpdater)
                .preferredColorScheme(appState.appearanceMode.colorScheme)
        }
    }
}

struct MenuBarContentView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 7) {
                    MCPRigLogoMark(size: 18)
                    Text("MCP Rig")
                        .font(.headline)
                }
                Spacer()
                Text(appState.workspaceMode.displayName)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        appState.workspaceMode == .demo ? Color.blue.opacity(0.15) : Color.green.opacity(0.15),
                        in: Capsule()
                    )
            }

            if let status = appState.statusMessage {
                Label(status, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .lineLimit(2)
            }
            if let error = appState.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }

            HStack(spacing: 12) {
                statBlock("ACTIVE SERVERS", "\(appState.activeServers.count) / \(appState.allServers.count)", .primary)
                Divider().frame(height: 24)
                statBlock("CONTEXT LOAD", TokenEstimator.formatCompact(appState.totalActiveSchemaTokens) + " tok", .primary)
                Divider().frame(height: 24)
                statBlock(
                    "EXPOSED KEYS",
                    "\(appState.exposedSecrets.count)",
                    appState.exposedSecrets.isEmpty ? .green : .orange
                )
            }

            Divider()

            Text("Quick Switch Profile")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if appState.profiles.isEmpty {
                Text("No profiles configured yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(appState.profiles) { profile in
                    Button {
                        Task { await appState.applyProfile(profile) }
                    } label: {
                        HStack {
                            Image(systemName: profile.icon)
                                .frame(width: 16)
                            Text(profile.name)
                            Spacer()
                            if appState.activeProfileID == profile.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                                    .accessibilityLabel("Active profile")
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 3)
                    .accessibilityIdentifier("menubar.profile.\(profile.name)")
                }
            }

            Divider()

            HStack {
                Button("Open Control Center") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .accessibilityIdentifier("menubar.openMain")

                Spacer()

                Button("Rescan") {
                    Task { await appState.rescanManually() }
                }
                .disabled(appState.isLoading)
                .accessibilityIdentifier("menubar.rescan")

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .accessibilityIdentifier("menubar.quit")
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 320)
    }

    private func statBlock(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(tint)
        }
        .accessibilityElement(children: .combine)
    }
}
