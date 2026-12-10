import AppKit
import SwitchboardCore
import SwiftUI

struct InspectorTargetConfigSheet: View {
    private struct KeyValueRow: Identifiable {
        let id = UUID()
        var key: String
        var value: String
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var workingDirectory: String = ""
    @State private var envRows: [KeyValueRow] = []
    @State private var headerRows: [KeyValueRow] = []
    @State private var confirmingDelete: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Inspector Target Configuration")
                .font(.title3.weight(.semibold))

            Form {
                TextField("Target Name", text: $name)
                if appState.inspector.activeTarget.transport == .stdio {
                    HStack {
                        TextField("Working Directory (optional)", text: $workingDirectory)
                            .font(.callout.monospaced())
                        Button("Choose…") {
                            chooseWorkingDirectory()
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(height: appState.inspector.activeTarget.transport == .stdio ? 130 : 85)

            if appState.inspector.activeTarget.transport == .stdio {
                pairEditorSection(
                    title: "Environment Variables (supports keychain://switchboard/...)",
                    rows: $envRows,
                    keyPlaceholder: "ENV_KEY",
                    valuePlaceholder: "Value or keychain://switchboard/..."
                )
            } else {
                pairEditorSection(
                    title: "HTTP Headers (supports Authorization: Bearer keychain://...)",
                    rows: $headerRows,
                    keyPlaceholder: "Header-Name",
                    valuePlaceholder: "Value or Bearer keychain://..."
                )
            }

            if !appState.inspector.savedTargets.isEmpty {
                Divider()
                HStack {
                    Text("Saved WIP Targets (\(appState.inspector.savedTargets.count))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if appState.inspector.savedTargets.contains(where: { $0.id == appState.inspector.activeTarget.id }) {
                        Button("Delete Current Saved Target", role: .destructive) {
                            confirmingDelete = true
                        }
                        .controlSize(.small)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    applyChanges(andSave: false)
                    dismiss()
                }
                Button("Apply & Save") {
                    applyChanges(andSave: true)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 480)
        .onAppear(perform: loadFromActiveTarget)
        .alert("Remove Saved Lab Server?", isPresented: $confirmingDelete) {
            Button("Remove", role: .destructive) {
                let target = appState.inspector.activeTarget
                Task {
                    await appState.inspector.deleteSavedTarget(id: target.id)
                    appState.flashStatus("Removed '\(target.name)' from Server Lab")
                }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "Remove '\(appState.inspector.activeTarget.name)' from Saved & Recent Lab Servers? " +
                "This won't affect any client configs."
            )
        }
    }

    private func pairEditorSection(
        title: String,
        rows: Binding<[KeyValueRow]>,
        keyPlaceholder: String,
        valuePlaceholder: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button {
                    rows.wrappedValue.append(KeyValueRow(key: "", value: ""))
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .controlSize(.small)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(rows) { $row in
                        let mask = !KeychainReference.isReference(row.value) &&
                            SecretDetector.isSensitiveEnvPair(key: row.key, value: row.value)
                        HStack(spacing: 8) {
                            TextField(keyPlaceholder, text: $row.key)
                                .textFieldStyle(.roundedBorder)
                                .font(.caption.monospaced())
                                .frame(width: 170)
                            Group {
                                if mask {
                                    SecureField(valuePlaceholder, text: $row.value)
                                } else {
                                    TextField(valuePlaceholder, text: $row.value)
                                }
                            }
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())

                            Button(role: .destructive) {
                                rows.wrappedValue.removeAll { $0.id == row.id }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .frame(maxHeight: 190)
        }
    }

    private func loadFromActiveTarget() {
        let target = appState.inspector.activeTarget
        name = target.name
        workingDirectory = target.workingDirectory
        envRows = target.env.keys.sorted().map { KeyValueRow(key: $0, value: target.env[$0] ?? "") }
        headerRows = target.headers.keys.sorted().map { KeyValueRow(key: $0, value: target.headers[$0] ?? "") }
    }

    private func applyChanges(andSave: Bool) {
        appState.inspector.activeTarget.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        appState.inspector.activeTarget.workingDirectory = workingDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        var newEnv: [String: String] = [:]
        for row in envRows {
            let key = row.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { newEnv[key] = row.value }
        }
        var newHeaders: [String: String] = [:]
        for row in headerRows {
            let key = row.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { newHeaders[key] = row.value }
        }
        appState.inspector.activeTarget.env = newEnv
        appState.inspector.activeTarget.headers = newHeaders
        if andSave {
            Task {
                await appState.inspector.saveCurrentTarget()
                appState.flashStatus("Saved Inspector target '\(appState.inspector.activeTarget.name)'")
            }
        }
    }

    private func chooseWorkingDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            workingDirectory = url.path
        }
    }
}
