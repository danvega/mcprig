import MCPRigCore
import SwiftUI

struct ClientConfigJSONSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let snapshot: MCPClientSnapshot
    @State private var redactedJSON: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Label(snapshot.client.displayName, systemImage: snapshot.client.sfSymbol)
                        .font(.title3.weight(.semibold))
                    Text(snapshot.configURL.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if snapshot.containsJSONComments {
                    Label("JSONC Comments", systemImage: "text.bubble")
                        .font(.caption)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.14), in: Capsule())
                        .foregroundStyle(.blue)
                }
                Label("Secrets Redacted", systemImage: "lock.shield.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                CodeFontZoomControl()
            }

            Divider()

            ScrollView {
                Text(redactedJSON)
                    .font(appState.codeFont)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Button("Open in Editor") {
                    appState.openInDefaultEditor(snapshot.configURL)
                }
                Button("Reveal in Finder") {
                    appState.revealInFinder(snapshot.configURL)
                }
                Button("Copy Redacted JSON") {
                    appState.copyTransient(redactedJSON, label: "redacted client config")
                }
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 680, height: 520)
        .task {
            let url = snapshot.configURL
            let redactor = appState.displayRedactor
            let loaded = await Task.detached(priority: .userInitiated) {
                let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? "Unable to read configuration file."
                return redactor.redact(raw)
            }.value
            guard !Task.isCancelled else { return }
            redactedJSON = loaded
        }
    }
}
