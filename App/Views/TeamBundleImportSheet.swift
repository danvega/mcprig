import SwitchboardCore
import SwiftUI

struct TeamBundleImportSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let bundle: TeamProfileBundle

    @State private var secretInputs: [String: String] = [:]
    @State private var selectedClients: Set<MCPClientKind> = [.claudeDesktop, .claudeCode]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Import Team Profile: \(bundle.name)")
                    .font(.title3.weight(.semibold))
                Text(
                    bundle.description.isEmpty
                        ? "\(bundle.servers.count) server(s) ready to install. Secrets are saved directly into your macOS Keychain."
                        : bundle.description
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            GroupBox("Target MCP Clients") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], alignment: .leading, spacing: 6) {
                    ForEach(MCPClientKind.allCases) { client in
                        Toggle(client.displayName, isOn: Binding(
                            get: { selectedClients.contains(client) },
                            set: { on in
                                if on { selectedClients.insert(client) } else { selectedClients.remove(client) }
                            }
                        ))
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                    }
                }
                .padding(6)
            }

            if !bundle.requiredSecrets.isEmpty {
                GroupBox("Required Keychain Secrets (\(bundle.requiredSecrets.count))") {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(bundle.requiredSecrets) { spec in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(spec.serverName) / \(spec.envKey)")
                                        .font(.caption.monospaced().weight(.semibold))
                                    SecureField("Enter value for \(spec.envKey) (stored in macOS Keychain)", text: Binding(
                                        get: { secretInputs[spec.id] ?? "" },
                                        set: { secretInputs[spec.id] = $0 }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 180)
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Import & Wire Clients") {
                    let clients = Array(selectedClients)
                    Task {
                        await appState.confirmImportTeamBundle(
                            bundle,
                            secretValues: secretInputs,
                            targetClients: clients
                        )
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedClients.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear {
            let existing = Set(appState.discoveredClients.map(\.client))
            if !existing.isEmpty { selectedClients = existing }
        }
    }
}
