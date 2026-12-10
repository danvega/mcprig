import MCPRigCore
import SwiftUI

struct SaveToolTestSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var testName: String = ""

    private var toolName: String {
        appState.inspector.selectedTool?.name ?? ""
    }

    private var argsPreview: String {
        appState.inspector.currentPreparedArgumentsJSON()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "bookmark.fill")
                    .foregroundStyle(Color.accentColor)
                Text("Save Tool Test Call")
                    .font(.headline)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("TEST NAME")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextField("e.g., Order Large Oat Latte", text: $testName)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("TOOL & ARGUMENTS")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("\(toolName)  \(argsPreview)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save Test") {
                    let chosen = testName.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task {
                        await appState.inspector.saveCurrentToolAsTest(named: chosen)
                        appState.flashStatus("Saved test '\(chosen.isEmpty ? toolName : chosen)'")
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(toolName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420, height: 225)
        .onAppear {
            if testName.isEmpty {
                testName = toolName
            }
        }
    }
}
