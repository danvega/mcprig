import MCPRigCore
import SwiftUI

struct SaveLabTargetSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let existing: InspectorTarget?

    @State private var name: String = ""
    @FocusState private var nameFocused: Bool

    private var isRenaming: Bool { existing != nil }

    private var previewSummary: String {
        if let existing {
            return existing.summary
        }
        let target = appState.inspector.activeTarget
        switch target.transport {
        case .http:
            return target.url
        case .stdio:
            let parts = [target.command, appState.inspector.argumentsLine]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return parts.joined(separator: " ")
        }
    }

    private var previewTransport: InspectorTransportKind {
        existing?.transport ?? appState.inspector.activeTarget.transport
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: isRenaming ? "pencil.circle.fill" : "bookmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isRenaming ? "Rename Playground Server" : "Save Playground Server")
                        .font(.headline)
                    Text(
                        isRenaming
                            ? "Give this saved Playground target a memorable display name."
                            : "Name this server for 1-click reconnect from Overview or Playground."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Display Name")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField("e.g., Coffee Orders (Spring AI)", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
                    .onSubmit { commit() }
                    .accessibilityIdentifier("saveLabTarget.nameField")
            }

            HStack(spacing: 8) {
                Text(previewTransport.shortLabel.uppercased())
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (previewTransport == .http ? Color.blue : Color.orange).opacity(0.16),
                        in: Capsule()
                    )
                    .foregroundStyle(previewTransport == .http ? Color.blue : Color.orange)

                Text(previewSummary.isEmpty ? "(No command or URL configured)" : previewSummary)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isRenaming ? "Save Name" : "Save Server") {
                    commit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("saveLabTarget.confirm")
            }
        }
        .padding(20)
        .frame(width: 440)
        .onAppear {
            if let existing {
                name = existing.name
            } else {
                name = appState.inspector.suggestedSaveName()
            }
            nameFocused = true
        }
    }

    private func commit() {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        Task {
            if let existing {
                await appState.inspector.renameSavedTarget(id: existing.id, newName: clean)
                appState.flashStatus("Renamed Playground server to '\(clean)'")
            } else {
                await appState.inspector.saveCurrentTarget(named: clean)
                appState.flashStatus("Saved '\(clean)' to Playground")
            }
            dismiss()
        }
    }
}
