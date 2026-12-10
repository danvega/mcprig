import SwitchboardCore
import SwiftUI

struct CopyServerSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let source: MCPServerConfig
    @State private var selectedClients: Set<MCPClientKind> = []
    @State private var overwriteExisting: Bool = false

    var body: some View {
        let targets = MCPClientKind.allCases.filter { $0 != source.client }

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Copy '\(source.name)' to Other Clients")
                    .font(.title3.weight(.semibold))
                Text(
                    "Automatically translates JSON schemas (mcpServers, VS Code servers, Zed context_servers) " +
                    "and clones scoped Keychain secret references safely."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            List(targets) { target in
                let snap = appState.snapshots.first { $0.client == target }
                let hasParseError = snap?.parseError != nil
                let alreadyHas = snap?.servers.contains { $0.name == source.name } == true
                HStack {
                    Toggle(isOn: Binding(
                        get: { !hasParseError && selectedClients.contains(target) },
                        set: { isOn in
                            if isOn { selectedClients.insert(target) } else { selectedClients.remove(target) }
                        }
                    )) {
                        Label(target.displayName, systemImage: target.sfSymbol)
                    }
                    .disabled(hasParseError)
                    Spacer()
                    if hasParseError {
                        Text("Invalid JSON")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.red)
                    } else if alreadyHas {
                        Text("Already exists")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    } else if snap?.exists == true {
                        Text("Detected")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    } else {
                        Text("Creates config")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .help(hasParseError ? "Fix malformed JSON in \(target.displayName) before copying." : "")
            }
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            Toggle("Overwrite if a server named '\(source.name)' already exists in destination", isOn: $overwriteExisting)
                .font(.caption)

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Copy to \(selectedClients.count) Client\(selectedClients.count == 1 ? "" : "s")") {
                    Task {
                        await appState.copyServer(
                            source,
                            to: Array(selectedClients),
                            overwriteExisting: overwriteExisting
                        )
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedClients.isEmpty)
                .accessibilityIdentifier("copyServer.confirm")
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
