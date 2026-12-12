import MCPRigCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(AppUpdater.self) private var appUpdater

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
            updatesTab
                .tabItem { Label("Updates", systemImage: "arrow.triangle.2.circlepath") }
            proxyAndMCPTab
                .tabItem { Label("Proxy & MCP", systemImage: "terminal") }
            securityTab
                .tabItem { Label("Security", systemImage: "lock.shield") }
            openSourceTab
                .tabItem { Label("Open Source", systemImage: "heart.text.square") }
        }
        .frame(width: 580, height: 390)
    }

    private var generalTab: some View {
        @Bindable var bindableState = appState

        return Form {
            Section("Appearance") {
                Picker("Theme", selection: $bindableState.appearanceMode) {
                    ForEach(AppAppearanceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.appearanceMode")

                Text(appState.appearanceMode.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    Text("Console & Code Text Size")
                    Spacer()
                    CodeFontZoomControl()
                }

                Text("Use ⌘+ / ⌘- / ⌘0 anywhere to zoom Playground Console, JSON outputs, Traffic payloads, and diffs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Workspace") {
                Toggle("Hide Demo Workspace", isOn: $bindableState.hideDemoWorkspace)
                    .accessibilityIdentifier("settings.hideDemoWorkspace")

                if !appState.hideDemoWorkspace {
                    Picker("Active Mode", selection: Binding(
                        get: { appState.workspaceMode },
                        set: { next in
                            guard next != appState.workspaceMode else { return }
                            appState.requestWorkspaceModeSwitch(next)
                        }
                    )) {
                        ForEach(WorkspaceMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.workspaceMode")
                }

                Text(
                    appState.hideDemoWorkspace
                        ? "Demo Workspace is hidden from the sidebar switcher. " +
                          "Turn this off anytime for safe demos or recordings."
                        : appState.workspaceMode.subtitle
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var updatesTab: some View {
        @Bindable var bindableUpdater = appUpdater

        return Form {
            Section("Software Updates (Sparkle)") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appUpdater.versionSummary)
                            .font(.callout.weight(.medium))
                        Label(
                            appUpdater.readiness.statusTitle,
                            systemImage: appUpdater.readiness.isReady ? "checkmark.circle.fill" : "info.circle"
                        )
                        .font(.caption)
                        .foregroundStyle(appUpdater.readiness.isReady ? .green : .secondary)
                    }
                    Spacer()
                    Button("Check for Updates…") {
                        appUpdater.checkForUpdates()
                    }
                    .disabled(!appUpdater.canTriggerCheck)
                    .accessibilityIdentifier("settings.updates.checkNow")
                }

                Toggle("Automatically check for updates", isOn: $bindableUpdater.automaticallyChecksForUpdates)
                    .disabled(!appUpdater.readiness.isReady)
                    .accessibilityIdentifier("settings.updates.autoCheck")

                Toggle("Automatically download updates", isOn: $bindableUpdater.automaticallyDownloadsUpdates)
                    .disabled(!appUpdater.readiness.isReady || !appUpdater.automaticallyChecksForUpdates)
                    .accessibilityIdentifier("settings.updates.autoDownload")

                LabeledContent("Appcast Feed", value: appUpdater.feedURLDisplay)

                if let note = appUpdater.readiness.explanation {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var proxyAndMCPTab: some View {
        @Bindable var bindableState = appState

        return Form {
            Section("Token Budget & Proxy") {
                Picker("Context Window Target", selection: $bindableState.contextBudget) {
                    ForEach(TokenEstimator.ContextBudgetPreset.allCases) { preset in
                        Text(preset.label).tag(preset)
                    }
                }
                .accessibilityIdentifier("settings.contextBudget")

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Proxy Binary", text: $bindableState.proxyBinaryPath)
                            .font(.callout.monospaced())
                            .accessibilityIdentifier("settings.proxyPath")
                        Button("Choose…") {
                            Task { await appState.chooseProxyBinary() }
                        }
                        .accessibilityIdentifier("settings.chooseProxy")
                        Button("Reset") {
                            appState.resetProxyBinaryToBundled()
                        }
                        .help("Reset to bundled MCP Rig.app proxy executable")
                        .accessibilityIdentifier("settings.resetProxy")
                    }

                    Label(
                        appState.isProxyBinaryValid
                            ? "Executable verified on disk"
                            : "Binary not found or not executable at this path",
                        systemImage: appState.isProxyBinaryValid
                            ? "checkmark.circle.fill"
                            : "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(appState.isProxyBinaryValid ? .green : .orange)
                }
            }

            Section("Built-in MCP Rig Server") {
                Text(
                    "Connect Claude Code, Claude Desktop, or Cursor directly to MCP Rig (`mcprig-proxy mcp`) " +
                    "to query client health, Doctor score, masked secret audits, and context token budgets."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Button {
                    appState.copyBuiltInMCPServerConfig()
                } label: {
                    Label("Copy MCP Server JSON Snippet", systemImage: "doc.on.doc")
                }
                .accessibilityIdentifier("settings.copyBuiltInMCP")
            }
        }
        .formStyle(.grouped)
    }

    private var securityTab: some View {
        Form {
            Section("Safety Guarantees") {
                LabeledContent("Active Secret Store", value: appState.activeSecretStoreDescription)
                LabeledContent("Config Mutations", value: "Symlink-safe atomic write + 0600 timestamped backup")
                LabeledContent("Traffic Logs", value: "0600 flock-locked JSONL with automatic secret redaction")
                LabeledContent("Storage Directory", value: "~/.mcprig (0700 private permissions)")
            }

            Section("Local-First Privacy") {
                Text(
                    "MCP Rig runs 100% locally on your Mac. Secrets live in macOS Keychain and are injected " +
                    "only into child process memory at runtime—never written to client JSON/TOML files or logs."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var openSourceTab: some View {
        Form {
            Section("Free & Open Source for Individuals") {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("MCP Rig — Free for Individual Developers")
                            .font(.headline)
                        Text(
                            "Open source under the GNU AGPLv3. 100% local-first on your Mac with zero cloud " +
                            "accounts and zero telemetry."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }

                LabeledContent("License", value: "GNU AGPLv3")
                LabeledContent("Author", value: "Dan Vega")

                HStack(spacing: 14) {
                    if let docsURL = SupportLinks.documentationURL {
                        Link("Documentation", destination: docsURL)
                            .accessibilityIdentifier("settings.opensource.docs")
                    }
                    if let discussionsURL = SupportLinks.discussionsURL {
                        Link("Discussions & Feedback", destination: discussionsURL)
                            .accessibilityIdentifier("settings.opensource.discussions")
                    }
                    if let bugURL = SupportLinks.currentBugReportURL() {
                        Link("Report a Bug", destination: bugURL)
                            .accessibilityIdentifier("settings.opensource.bug")
                    }
                    if let repoURL = SupportLinks.repositoryURL {
                        Link("GitHub", destination: repoURL)
                            .accessibilityIdentifier("settings.opensource.github")
                    }
                }
                .font(.callout)
            }

            Section("Teams & Enterprise") {
                Text(
                    "MCP Rig is free and open source for individual developers under AGPLv3. Need a commercial " +
                    "license or rolling out across an engineering org? Visit getmcprig.com."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
