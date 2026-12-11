import MCPRigCore
import SwiftUI

struct SecretMigrationPreviewSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let preview: SecretMigrationPreview

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if !preview.proxyBinaryExecutable {
                proxyWarningBanner
            }
            if !preview.skippedFindings.isEmpty {
                skippedNotice
            }
            Divider()
            diffScrollArea
            Divider()
            footer
        }
        .padding(20)
        .frame(width: 720, height: 540)
    }

    private var header: some View {
        let count = preview.findingsToMigrate.count
        let noun = count == 1 ? "Secret" : "Secrets"
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Migrate \(count) Plaintext \(noun) to macOS Keychain")
                    .font(.title3.weight(.semibold))
                Text(
                    "Raw credentials will be moved into Keychain, replaced with keychain:// references, " +
                    "and scrubbed from the pre-migration backup snapshot."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var proxyWarningBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(
                "Proxy binary not found at '\(appState.proxyBinaryPath)'. " +
                "Verify Settings (⌘,) before launching wrapped servers in external AI clients."
            )
            .font(.caption)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    private var skippedNotice: some View {
        let count = preview.skippedFindings.count
        let noun = count == 1 ? "finding" : "findings"
        return HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.blue)
            Text(
                "\(count) non-environment \(noun) (HTTP headers or CLI arguments) " +
                "will be skipped automatically."
            )
            .font(.caption)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }

    private var diffScrollArea: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(preview.clientDiffs) { clientDiff in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(clientDiff.client.displayName, systemImage: clientDiff.client.sfSymbol)
                                .font(.callout.weight(.semibold))
                            Spacer()
                            if !clientDiff.serversToWrap.isEmpty {
                                Text("Wraps: \(clientDiff.serversToWrap.joined(separator: ", "))")
                                    .font(.caption)
                                    .foregroundStyle(.blue)
                            }
                        }
                        Text(clientDiff.configPath)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        DiffLinesBox(lines: clientDiff.diffLines)
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button("Move to Keychain & Apply") {
                Task {
                    await appState.applySecretMigration(preview)
                    dismiss()
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .keyboardShortcut(.defaultAction)
            .disabled(preview.findingsToMigrate.isEmpty)
            .accessibilityIdentifier("secretMigration.confirm")
        }
    }
}

/// Reusable unified diff viewer component shared by ProfileDiffSheet, SecretMigrationPreviewSheet, and BackupsView.
struct DiffLinesBox: View {
    @Environment(AppState.self) private var appState
    let lines: [ConfigDiffLine]

    var body: some View {
        if lines.isEmpty {
            Text("No changes to this file.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
        } else {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(lines) { line in
                    Text(prefixSymbol(line.kind) + line.text)
                        .font(appState.codeFont)
                        .foregroundStyle(line.kind == .hunkHeader ? .secondary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(backgroundColor(line.kind))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(.separator, lineWidth: 1)
            )
        }
    }

    private func prefixSymbol(_ kind: ConfigDiffLine.Kind) -> String {
        switch kind {
        case .added: "+ "
        case .removed: "- "
        case .context: "  "
        case .hunkHeader: ""
        }
    }

    private func backgroundColor(_ kind: ConfigDiffLine.Kind) -> Color {
        switch kind {
        case .added: Color.green.opacity(0.15)
        case .removed: Color.red.opacity(0.15)
        case .hunkHeader: Color.secondary.opacity(0.12)
        case .context: Color.clear
        }
    }
}
