import MCPRigCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @State private var licenseEmail = ""
    @State private var licenseKey = ""
    @State private var licenseError: String?
    @State private var confirmingDeactivate = false

    var body: some View {
        TabView {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
            proxyAndMCPTab
                .tabItem { Label("Proxy & MCP", systemImage: "terminal") }
            securityTab
                .tabItem { Label("Security", systemImage: "lock.shield") }
            licenseTab
                .tabItem { Label("License", systemImage: "checkmark.seal") }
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
                        ? "Demo switcher is hidden from the toolbar and MCP Rig launches in Live Mac. " +
                          "Turn this off anytime for safe demos or recordings."
                        : appState.workspaceMode.subtitle
                )
                .font(.caption)
                .foregroundStyle(.secondary)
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

    private var licenseTab: some View {
        Form {
            Section("License Status") {
                HStack {
                    Image(systemName: appState.licenseStatus.isLicensed ? "checkmark.seal.fill" : "clock.badge.checkmark")
                        .font(.title2)
                        .foregroundStyle(appState.licenseStatus.isLicensed ? .green : .blue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appState.licenseStatus.badgeTitle)
                            .font(.headline)
                        Text("MCP Rig Indie License — one-time purchase, 100% local-first, zero cloud telemetry.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if case let .licensed(maskedKey, email, activatedAt) = appState.licenseStatus {
                    LabeledContent("Licensed Email", value: email)
                    LabeledContent("License Key", value: maskedKey)
                    LabeledContent("Activated", value: activatedAt.formatted(date: .abbreviated, time: .omitted))
                    Button("Deactivate on This Mac", role: .destructive) {
                        confirmingDeactivate = true
                    }
                    .accessibilityIdentifier("settings.license.deactivate")
                }
            }

            if !appState.licenseStatus.isLicensed {
                Section("Activate Indie License") {
                    TextField("Email Address", text: $licenseEmail)
                        .accessibilityIdentifier("settings.license.email")
                    TextField("License Key (SB1-XXXX-XXXX-XXXX-XXXX)", text: $licenseKey)
                        .font(.callout.monospaced())
                        .accessibilityIdentifier("settings.license.key")
                    if let licenseError {
                        Label(licenseError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    Button("Activate License") {
                        Task {
                            licenseError = nil
                            let err = await appState.activateLicense(key: licenseKey, email: licenseEmail)
                            if let err {
                                licenseError = err
                            } else {
                                licenseKey = ""
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(licenseEmail.isEmpty || licenseKey.isEmpty)
                    .accessibilityIdentifier("settings.license.activate")
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Deactivate License on This Mac?", isPresented: $confirmingDeactivate) {
            Button("Deactivate", role: .destructive) {
                Task { await appState.deactivateLicense() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can re-activate your Indie License anytime on this or another Mac.")
        }
    }
}
