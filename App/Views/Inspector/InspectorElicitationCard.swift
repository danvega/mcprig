import AppKit
import SwitchboardCore
import SwiftUI

/// Interactive MCP Elicitation card rendered when a tool call returns `input_required`
/// (supports both Form Mode with auto-generated JSON Schema controls and URL Mode).
struct InspectorElicitationCard: View {
    @Environment(AppState.self) private var appState
    let prompt: InspectorElicitationPrompt

    var body: some View {
        let inspector = appState.inspector
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "questionmark.bubble.fill")
                        .foregroundStyle(Color.accentColor)
                    Text(prompt.message)
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Text(prompt.mode == .form ? "Elicitation · Form" : "Elicitation · URL")
                        .font(.caption2.monospaced().weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }

                if prompt.mode == .url, let urlStr = prompt.url {
                    HStack {
                        Text(urlStr)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                        Spacer()
                        if let url = URL(string: urlStr) {
                            Button("Open URL in Browser") {
                                NSWorkspace.shared.open(url)
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(8)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(prompt.fields) { field in
                            fieldRow(field)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button("Accept & Continue") {
                        Task { await inspector.respondToElicitation(action: "accept") }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(inspector.isExecuting)

                    Button("Decline") {
                        Task { await inspector.respondToElicitation(action: "decline") }
                    }
                    .disabled(inspector.isExecuting)

                    Button("Cancel") {
                        Task { await inspector.respondToElicitation(action: "cancel") }
                    }
                    .buttonStyle(.borderless)
                    .disabled(inspector.isExecuting)
                }
            }
            .padding(8)
        } label: {
            Text("Server Requested Input")
        }
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor.opacity(0.35), lineWidth: 1))
    }

    private func fieldRow(_ field: InspectorSchemaField) -> some View {
        let inspector = appState.inspector
        let binding = Binding<String>(
            get: { inspector.elicitationValues[field.name] ?? "" },
            set: { inspector.elicitationValues[field.name] = $0 }
        )
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(field.name)
                    .font(.callout.monospaced().weight(.medium))
                if field.isRequired {
                    Text("required")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
            switch field.type {
            case .enumChoice(let choices):
                Picker(field.name, selection: binding) {
                    ForEach(choices, id: \.self) { choice in
                        Text(choice).tag(choice)
                    }
                }
                .labelsHidden()
            case .boolean:
                Toggle(field.name, isOn: Binding(
                    get: { (inspector.elicitationValues[field.name] ?? "false").lowercased() == "true" },
                    set: { inspector.elicitationValues[field.name] = $0 ? "true" : "false" }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
            default:
                TextField("Enter \(field.name)…", text: binding)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
            }
        }
    }
}
