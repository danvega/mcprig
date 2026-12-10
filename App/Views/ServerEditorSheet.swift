import SwitchboardCore
import SwiftUI

struct ServerEditorSheet: View {
    private enum TransportChoice: String, CaseIterable, Identifiable {
        case stdio = "Stdio Command"
        case http = "HTTP / SSE"
        var id: String { rawValue }
    }

    private struct EnvRowItem: Identifiable {
        let id = UUID()
        var key: String
        var value: String
        var storeInKeychain: Bool
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let existing: MCPServerConfig?
    let prefill: MCPServerConfig?

    init(existing: MCPServerConfig?, prefill: MCPServerConfig? = nil) {
        self.existing = existing
        self.prefill = prefill
    }

    @State private var name: String = ""
    @State private var client: MCPClientKind = .claudeDesktop
    @State private var transportChoice: TransportChoice = .stdio
    @State private var command: String = "npx"
    @State private var argumentsText: String = ""
    @State private var endpointURL: String = ""
    @State private var envRows: [EnvRowItem] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "Add MCP Server" : "Edit '\(existing?.name ?? "")'")
                .font(.title3.weight(.semibold))

            if existing == nil {
                presetStrip
            }

            Form {
                TextField("Server Name (e.g., github, clearing)", text: $name)
                    .disabled(existing != nil)
                    .accessibilityIdentifier("serverEditor.name")

                Picker("Target Client", selection: $client) {
                    ForEach(MCPClientKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .disabled(existing != nil)
                .accessibilityIdentifier("serverEditor.client")

                Picker("Transport", selection: $transportChoice) {
                    ForEach(TransportChoice.allCases) { choice in
                        Text(choice.rawValue).tag(choice)
                    }
                }
                .pickerStyle(.segmented)

                if transportChoice == .stdio {
                    TextField("Executable Command (e.g., npx, uvx, /path/to/bin)", text: $command)
                        .font(.callout.monospaced())
                        .accessibilityIdentifier("serverEditor.command")
                    TextField("Arguments (space-separated, e.g., -y @modelcontextprotocol/server-github)", text: $argumentsText)
                        .font(.callout.monospaced())
                        .accessibilityIdentifier("serverEditor.args")
                } else {
                    TextField("Endpoint URL (e.g., https://danvega.dev/mcp)", text: $endpointURL)
                        .font(.callout.monospaced())
                        .accessibilityIdentifier("serverEditor.url")
                }
            }
            .formStyle(.grouped)
            .frame(height: 275)

            if isOverwritingExistingName {
                Label(
                    "A server named '\(trimmedName)' already exists in \(client.displayName) and will be updated.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
            }

            envSection

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(existing == nil ? "Add Server" : "Save Changes") {
                    save()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
                .accessibilityIdentifier("serverEditor.save")
            }
        }
        .padding(20)
        .frame(width: 560, height: existing == nil ? 610 : 540)
        .onAppear(perform: populateIfEditing)
    }

    private var presetStrip: some View {
        let presets = MCPServerPresetCatalog.allPresets(proxyBinaryPath: appState.proxyBinaryPath)
        return VStack(alignment: .leading, spacing: 6) {
            Text("QUICK PRESETS")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(presets) { preset in
                        Button(preset.displayName) {
                            applyPreset(preset)
                        }
                        .controlSize(.small)
                        .buttonStyle(.bordered)
                        .help(preset.summary)
                        .accessibilityIdentifier("serverEditor.preset.\(preset.id)")
                    }
                }
            }
        }
    }

    private func applyPreset(_ preset: MCPServerPreset) {
        name = preset.serverName
        if preset.isHTTP {
            transportChoice = .http
            endpointURL = preset.endpointURL
        } else {
            transportChoice = .stdio
            command = preset.command
            argumentsText = preset.arguments.joined(separator: " ")
        }
        envRows = preset.recommendedKeychainEnvKeys.map { key in
            EnvRowItem(key: key, value: "", storeInKeychain: !preset.isHTTP)
        }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isOverwritingExistingName: Bool {
        guard existing == nil, !trimmedName.isEmpty else { return false }
        let snap = appState.snapshots.first { $0.client == client }
        return snap?.servers.contains { $0.name == trimmedName } == true
    }

    private var envSection: some View {
        let supportsKeychainWrap = transportChoice == .stdio
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ENVIRONMENT VARIABLES & SECRETS")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    envRows.append(EnvRowItem(key: "", value: "", storeInKeychain: supportsKeychainWrap))
                } label: {
                    Label("Add Variable", systemImage: "plus")
                }
                .controlSize(.small)
                .accessibilityIdentifier("serverEditor.addEnv")
            }

            if envRows.isEmpty {
                Text("Add environment variables or API tokens. Toggle Keychain on stdio servers to keep raw tokens off disk.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach($envRows) { $row in
                            let shouldMask = !KeychainReference.isReference(row.value) && (
                                row.storeInKeychain || SecretDetector.isSensitiveEnvPair(key: row.key, value: row.value)
                            )
                            HStack(spacing: 8) {
                                TextField("KEY", text: $row.key)
                                    .font(.caption.monospaced())
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 155)
                                Group {
                                    if shouldMask {
                                        SecureField("Secret value", text: $row.value)
                                    } else {
                                        TextField("Value", text: $row.value)
                                    }
                                }
                                .font(.caption.monospaced())
                                .textFieldStyle(.roundedBorder)

                                Toggle("Keychain", isOn: $row.storeInKeychain)
                                    .toggleStyle(.checkbox)
                                    .controlSize(.small)
                                    .disabled(!supportsKeychainWrap)
                                    .help(
                                        supportsKeychainWrap
                                            ? "Save value in macOS Keychain and write a keychain:// reference to JSON"
                                            : "Automatic Keychain env injection is available for stdio servers"
                                    )

                                Button(role: .destructive) {
                                    envRows.removeAll { $0.id == row.id }
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Remove variable")
                            }
                        }
                    }
                }
                .frame(maxHeight: 150)
            }
        }
    }

    private var isValid: Bool {
        guard !trimmedName.isEmpty else { return false }
        switch transportChoice {
        case .stdio:
            return !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .http:
            return !endpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func populateIfEditing() {
        if let selectedFilter = appState.selectedClientFilter, existing == nil {
            client = selectedFilter
        }
        guard let source = existing ?? prefill else { return }
        name = source.name
        client = source.client
        switch source.transport {
        case .stdio:
            transportChoice = .stdio
            command = source.effectiveCommand ?? ""
            argumentsText = InspectorTarget.formatArgumentLine(source.effectiveArgs)
        case let .http(url, _, _):
            transportChoice = .http
            endpointURL = url
        }
        envRows = source.env.keys.sorted().map { key in
            let val = source.env[key] ?? ""
            return EnvRowItem(
                key: key,
                value: val,
                storeInKeychain: KeychainReference.isReference(val)
            )
        }
    }

    private func save() {
        let transport: MCPTransport
        switch transportChoice {
        case .stdio:
            let parsedArgs = argumentsText
                .split(whereSeparator: \.isWhitespace)
                .map(String.init)
            transport = .stdio(
                command: command.trimmingCharacters(in: .whitespacesAndNewlines),
                args: parsedArgs
            )
        case .http:
            let existingHeaders: [String: String]
            let existingURLField: String
            if case let .http(_, headers, urlFieldName) = (existing ?? prefill)?.transport {
                existingHeaders = headers
                existingURLField = urlFieldName
            } else {
                existingHeaders = [:]
                existingURLField = "url"
            }
            transport = .http(
                url: endpointURL.trimmingCharacters(in: .whitespacesAndNewlines),
                headers: existingHeaders,
                urlFieldName: existingURLField
            )
        }

        var plainEnv: [String: String] = [:]
        var directKeychain: [String: String] = [:]
        let allowKeychainEnv = transportChoice == .stdio
        for row in envRows {
            let key = row.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            if allowKeychainEnv && row.storeInKeychain && !KeychainReference.isReference(row.value) && !row.value.isEmpty {
                directKeychain[key] = row.value
            } else {
                plainEnv[key] = row.value
            }
        }

        // Always pass clean unwrapped transport; ServerManagementService re-wraps cleanly if previously wrapped or Keychain-secured.
        let model = MCPServerConfig(
            name: trimmedName,
            client: client,
            transport: transport,
            env: plainEnv,
            enabled: existing?.enabled ?? true,
            isWrappedByProxy: false,
            originalCommand: nil,
            originalArgs: nil,
            estimatedSchemaTokens: existing?.estimatedSchemaTokens ?? TokenEstimator.defaultServerEstimate(name: trimmedName)
        )
        let shouldPreserveWrap = transportChoice == .stdio && (existing?.isWrappedByProxy == true)

        Task {
            await appState.upsertServer(
                model,
                directKeychainEnvSecrets: directKeychain,
                preserveProxyWrap: shouldPreserveWrap
            )
            dismiss()
        }
    }
}
