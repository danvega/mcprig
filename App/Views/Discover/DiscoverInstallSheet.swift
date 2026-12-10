import MCPRigCore
import SwiftUI

struct DiscoverInstallSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let item: DiscoverServerItem

    @State private var serverName: String
    @State private var selectedClients: Set<MCPClientKind> = []
    @State private var fieldValues: [String: String] = [:]
    @State private var isInstalling = false

    private let clientColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    init(item: DiscoverServerItem) {
        self.item = item
        _serverName = State(initialValue: item.serverName)
    }

    private var alreadyInstalled: Set<MCPClientKind> {
        Set(appState.installedClients(for: item))
    }

    private var detectedClients: [MCPClientKind] {
        appState.discoveredClients.map(\.client)
    }

    private var canInstall: Bool {
        !serverName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !selectedClients.isEmpty
            && !isInstalling
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerCard

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    serverNameSection
                    targetClientsSection
                    if !item.envFields.isEmpty {
                        credentialsSection
                    }
                }
                .padding(.trailing, 4)
            }

            Divider()

            footerRow
        }
        .padding(20)
        .frame(width: 640, height: item.envFields.isEmpty ? 410 : 560)
        .onAppear {
            if selectedClients.isEmpty {
                let candidates = detectedClients.filter { !alreadyInstalled.contains($0) }
                if let first = candidates.first ?? detectedClients.first ?? MCPClientKind.allCases.first {
                    selectedClients = [first]
                }
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.accentColor.opacity(0.14))
                .frame(width: 40, height: 40)
                .overlay {
                    Image(systemName: item.sfSymbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Install \(item.displayName)")
                        .font(.title3.weight(.semibold))
                    Text(item.source.badgeTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(item.source == .curated ? Color.green : Color.blue)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            (item.source == .curated ? Color.green : Color.blue).opacity(0.14),
                            in: Capsule()
                        )
                }
                Text(item.transport.commandPreview)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
        }
    }

    private var serverNameSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SERVER KEY NAME")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField("e.g., github, stripe, postgres", text: $serverName)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var targetClientsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("TARGET AI CLIENTS")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !detectedClients.isEmpty {
                    Button("Select Detected (\(detectedClients.count))") {
                        selectedClients = Set(detectedClients)
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
                Button("Select All") {
                    selectedClients = Set(MCPClientKind.allCases)
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }

            LazyVGrid(columns: clientColumns, spacing: 8) {
                ForEach(MCPClientKind.allCases) { client in
                    clientCheckboxRow(client)
                }
            }
        }
    }

    private func clientCheckboxRow(_ client: MCPClientKind) -> some View {
        let isSelected = selectedClients.contains(client)
        let isExisting = alreadyInstalled.contains(client)
        return Button {
            if isSelected {
                selectedClients.remove(client)
            } else {
                selectedClients.insert(client)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.callout)
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                Image(systemName: client.sfSymbol)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 13)
                Text(client.displayName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if isExisting {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                        .help("Already installed in \(client.displayName)")
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.accentColor.opacity(0.1) : Color.secondary.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.45) : Color.clear,
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    private var credentialsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("CREDENTIALS & CONFIGURATION")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !item.transport.isHTTP && item.hasSecretFields {
                    Label("Stored in macOS Keychain", systemImage: "lock.shield.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }

            ForEach(item.envFields) { field in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(field.key)
                            .font(.caption.monospaced().weight(.semibold))
                        if field.isRequired {
                            Text("Required")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                        if field.isSecret && !item.transport.isHTTP {
                            Text("Keychain")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.green)
                        }
                    }

                    let binding = Binding<String>(
                        get: { fieldValues[field.key] ?? "" },
                        set: { fieldValues[field.key] = $0 }
                    )

                    if field.isSecret {
                        SecureField(
                            field.placeholder.isEmpty ? "Enter secret value…" : field.placeholder,
                            text: binding
                        )
                        .textFieldStyle(.roundedBorder)
                    } else {
                        TextField(
                            field.placeholder.isEmpty ? "Enter value…" : field.placeholder,
                            text: binding
                        )
                        .textFieldStyle(.roundedBorder)
                    }
                }
            }

            if !item.transport.isHTTP && item.hasSecretFields {
                Text(
                    "MCP Rig writes keychain:// references to client configs and injects raw "
                        + "secrets in-memory via mcprig-proxy so plaintext keys never touch disk."
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
    }

    private var footerRow: some View {
        HStack {
            Button("Try in Playground") {
                dismiss()
                appState.tryDiscoveredInPlayground(item)
            }
            .buttonStyle(.borderless)
            .font(.callout)

            Spacer()

            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)

            Button {
                installNow()
            } label: {
                let count = selectedClients.count
                Text(count <= 1 ? "Install Server" : "Install to \(count) Clients")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(!canInstall)
        }
    }

    private func installNow() {
        isInstalling = true
        var secretEnv: [String: String] = [:]
        var plainEnv: [String: String] = [:]
        var headers: [String: String] = [:]

        for field in item.envFields {
            let value = (fieldValues[field.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            if field.isHeader || item.transport.isHTTP {
                headers[field.key] = value
            } else if field.isSecret {
                secretEnv[field.key] = value
            } else {
                plainEnv[field.key] = value
            }
        }

        let orderedClients = MCPClientKind.allCases.filter { selectedClients.contains($0) }
        let request = DiscoverInstallRequest(
            item: item,
            serverName: serverName.trimmingCharacters(in: .whitespacesAndNewlines),
            clients: orderedClients,
            secretEnvValues: secretEnv,
            plainEnvValues: plainEnv,
            headerValues: headers
        )

        Task {
            await appState.installDiscoveredServer(request)
            isInstalling = false
        }
    }
}
