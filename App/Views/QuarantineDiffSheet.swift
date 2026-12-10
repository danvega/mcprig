import SwitchboardCore
import SwiftUI

struct QuarantineDiffSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let alert: QuarantinedToolAlert

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                    .font(.title2)
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Rug-Pull Shield Quarantined '\(alert.toolName)'")
                        .font(.title3.weight(.bold))
                    Text("Server '\(alert.serverName)' changed this tool's definition after SHA-256 pinning.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if !alert.suspiciousIndicators.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Suspicious Prompt-Injection Indicators Detected")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.red)
                    ForEach(alert.suspiciousIndicators, id: \.self) { indicator in
                        Label(indicator, systemImage: "exclamationmark.octagon.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(alignment: .top, spacing: 12) {
                diffColumn(
                    title: "Pinned Baseline (\(alert.previousHash.prefix(10)))",
                    description: alert.previousDescription,
                    schema: alert.previousSchemaJSON,
                    tint: .green
                )
                diffColumn(
                    title: "Current Mutated (\(alert.currentHash.prefix(10)))",
                    description: alert.currentDescription,
                    schema: alert.currentSchemaJSON,
                    tint: .red
                )
            }

            HStack {
                Button("Keep Quarantined") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Dismiss Alert") {
                    Task { await appState.dismissQuarantinedAlert(alert) }
                    dismiss()
                }
                Button("Approve & Re-Pin Tool") {
                    Task { await appState.approveQuarantinedAlert(alert) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 760, height: 520)
    }

    private func diffColumn(title: String, description: String, schema: String, tint: Color) -> some View {
        GroupBox {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Description")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(description.isEmpty ? "(empty)" : description)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    Text("Input Schema")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(schema)
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(6)
            }
        } label: {
            Text(title).foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
