import SwitchboardCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var bindableState = appState

        Form {
            Section("Workspace") {
                Picker("Active Mode", selection: Binding(
                    get: { appState.workspaceMode },
                    set: { next in Task { await appState.switchWorkspaceMode(next) } }
                )) {
                    ForEach(WorkspaceMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("settings.workspaceMode")

                Text(appState.workspaceMode.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Token Budget & Proxy") {
                Picker("Context Window Target", selection: $bindableState.contextBudget) {
                    ForEach(TokenEstimator.ContextBudgetPreset.allCases) { preset in
                        Text(preset.label).tag(preset)
                    }
                }
                .accessibilityIdentifier("settings.contextBudget")

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Switchboard Proxy Binary", text: $bindableState.proxyBinaryPath)
                            .font(.callout.monospaced())
                            .accessibilityIdentifier("settings.proxyPath")
                        Button("Choose…") {
                            Task { await appState.chooseProxyBinary() }
                        }
                        .accessibilityIdentifier("settings.chooseProxy")
                        Button("Reset") {
                            appState.resetProxyBinaryToBundled()
                        }
                        .help("Reset to bundled Switchboard.app proxy executable")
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

            Section("Safety Guarantees") {
                LabeledContent("Active Secret Store", value: appState.activeSecretStoreDescription)
                LabeledContent("Config Mutations", value: "Symlink-safe atomic write + 0600 timestamped backup")
                LabeledContent("Traffic Logs", value: "0600 flock-locked JSONL with automatic secret redaction")
            }
        }
        .formStyle(.grouped)
        .frame(width: 560, height: 390)
    }
}
