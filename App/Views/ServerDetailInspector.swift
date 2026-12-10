import SwitchboardCore
import SwiftUI

struct ServerDetailInspector: View {
    @Environment(AppState.self) private var appState
    let server: MCPServerConfig
    @State private var confirmingKeychainUnwrap = false
    @State private var confirmingDeleteServer = false

    var body: some View {
        let probe = appState.probeResults[server.id]
        let isProbing = appState.probingServerIDs.contains(server.id)
        let findings = appState.findings(for: server)
        let clientSnapshot = appState.snapshots.first { $0.client == server.client }

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header(clientSnapshot: clientSnapshot, isProbing: isProbing)
                transportSection
                if case let .http(_, headers, _) = server.transport, !headers.isEmpty {
                    httpHeadersSection(headers: headers, findings: findings)
                }
                envSection(findings: findings)
                probeSection(probe: probe, isProbing: isProbing)
            }
            .padding(20)
        }
        .confirmationDialog(
            "Unwrap Proxy While Keychain References Are Active?",
            isPresented: $confirmingKeychainUnwrap
        ) {
            Button("Unwrap Anyway", role: .destructive) {
                Task { await appState.toggleProxyWrap(for: server, forceUnwrapKeychainRefs: true) }
            }
            Button("Keep Wrapped", role: .cancel) {}
        } message: {
            Text(
                "'\(server.name)' uses keychain:// references in its environment. " +
                "Without Switchboard Proxy, the server will receive literal placeholder strings."
            )
        }
        .confirmationDialog(
            "Delete '\(server.name)' from \(server.client.displayName)?",
            isPresented: $confirmingDeleteServer
        ) {
            Button("Delete Server", role: .destructive) {
                Task { await appState.deleteServer(server) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Switchboard will create a timestamped backup before removing '\(server.name)'.")
        }
    }

    private func header(clientSnapshot: MCPClientSnapshot?, isProbing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Text(server.name)
                    .font(.title2.weight(.bold))
                    .lineLimit(1)
                Text(server.transport.displayKind.uppercased())
                    .font(.caption2.monospaced().weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                Spacer()
                Button {
                    appState.openInInspector(server)
                } label: {
                    Label("Inspect", systemImage: "wrench.and.screwdriver")
                }
                .controlSize(.small)
                .help("Open and interactively test '\(server.name)' in MCP Inspector")
                .accessibilityLabel("Test \(server.name) in MCP Inspector")
                .accessibilityIdentifier("inspector.openInMCPInspector")

                Button {
                    appState.editingServer = server
                } label: {
                    Image(systemName: "pencil")
                }
                .help("Edit server configuration (⌘E)")
                .accessibilityLabel("Edit \(server.name)")
                .accessibilityIdentifier("inspector.editServer")

                Button {
                    appState.copyingServer = server
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .help("Copy server to other MCP clients")
                .accessibilityLabel("Copy \(server.name) to other clients")
                .accessibilityIdentifier("inspector.copyServer")

                if let url = clientSnapshot?.configURL {
                    Button {
                        appState.revealInFinder(url)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .help("Reveal \(url.lastPathComponent) in Finder")
                    .accessibilityLabel("Reveal \(url.lastPathComponent) in Finder")
                    .accessibilityIdentifier("inspector.revealInFinder")
                }

                Button(role: .destructive) {
                    confirmingDeleteServer = true
                } label: {
                    Image(systemName: "trash")
                }
                .help("Delete server from \(server.client.displayName)")
                .accessibilityLabel("Delete \(server.name)")
                .accessibilityIdentifier("inspector.deleteServer")
            }

            Text("\(server.client.displayName) • \(server.enabled ? "Enabled" : "Disabled (stashed safely)")")
                .font(.callout)
                .foregroundStyle(.secondary)

            if case .stdio = server.transport {
                stdioActionBar(isProbing: isProbing)
            }
        }
    }

    private func stdioActionBar(isProbing: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                Task { await appState.probeServer(server) }
            } label: {
                if isProbing {
                    ProgressView().controlSize(.small)
                } else {
                    Label("Probe Tools", systemImage: "stethoscope")
                }
            }
            .disabled(isProbing)
            .help("Run initialize → tools/list to measure exact tool schema tokens")
            .accessibilityIdentifier("inspector.probeServer")

            Button(server.isWrappedByProxy ? "Unwrap Proxy" : "Wrap with Proxy") {
                if server.isWrappedByProxy && server.hasKeychainReferences {
                    confirmingKeychainUnwrap = true
                } else {
                    Task { await appState.toggleProxyWrap(for: server) }
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(server.isWrappedByProxy ? .secondary : .accentColor)
            .accessibilityIdentifier("inspector.toggleProxy")

            if !server.isWrappedByProxy && !appState.isProxyBinaryValid && appState.workspaceMode == .liveMac {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help("Proxy binary not found at \(appState.proxyBinaryPath). Configure in Settings (⌘,).")
                    .accessibilityLabel("Proxy binary path not found")
            }
        }
    }

    private var transportSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TRANSPORT & LAUNCH")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                if let effective = server.effectiveCommand {
                    labeledMono("Command", effective)
                    if !server.effectiveArgs.isEmpty {
                        let safeArgs = appState.displayRedactor
                            .redact(server.effectiveArgs.joined(separator: " "))
                        labeledMono("Arguments", safeArgs)
                    }
                    labeledMono("Proxy Intercept", server.isWrappedByProxy ? "Active (switchboard-proxy)" : "Direct launch")
                } else {
                    labeledMono("Endpoint URL", appState.displayRedactor.redact(server.transport.summary))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func httpHeadersSection(headers: [String: String], findings: [SecretFinding]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("HTTP HEADERS")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 8) {
                ForEach(headers.keys.sorted(), id: \.self) { key in
                    let value = headers[key] ?? ""
                    let finding = findings.first { $0.key == key && $0.location == .httpHeader }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(key)
                                .font(.callout.monospaced().weight(.medium))
                            Text(finding?.maskedPreview ?? value)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if KeychainReference.isReference(value) {
                            Label("Keychain", systemImage: "checkmark.shield.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.green)
                        } else if finding != nil {
                            Label("Plaintext Header", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
    }

    private func envSection(findings: [SecretFinding]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ENVIRONMENT & CREDENTIALS")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if server.env.isEmpty {
                Text("No environment variables configured for this server.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            } else {
                VStack(spacing: 8) {
                    ForEach(server.env.keys.sorted(), id: \.self) { key in
                        envRow(key: key, value: server.env[key] ?? "", findings: findings)
                    }
                }
            }
        }
    }

    private func envRow(key: String, value: String, findings: [SecretFinding]) -> some View {
        let finding = findings.first { $0.key == key && $0.location == .environmentVariable }
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(key)
                    .font(.callout.monospaced().weight(.medium))
                Text(finding?.maskedPreview ?? value)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let finding, !finding.isKeychainReference {
                Button("Move to Keychain") {
                    Task { await appState.previewSecretMigration(for: [finding]) }
                }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .accessibilityIdentifier("inspector.migrate.\(key)")
            } else if KeychainReference.isReference(value) {
                Label("Keychain", systemImage: "checkmark.shield.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }

    private func probeSection(probe: ServerProbeResult?, isProbing: Bool) -> some View {
        let isMeasured = probe?.succeeded == true
        let tokens = appState.effectiveTokens(for: server)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("TOOL SCHEMA & TOKEN AUDIT")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(isMeasured ? "Measured" : "Estimated"): \(TokenEstimator.formatCompact(tokens)) tokens")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ServerProbeResultPanel(server: server, probe: probe, isProbing: isProbing)
        }
    }

    private func labeledMono(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .font(.caption.monospaced())
                .textSelection(.enabled)
        }
    }
}

private struct ServerProbeResultPanel: View {
    @Environment(AppState.self) private var appState
    let server: MCPServerConfig
    let probe: ServerProbeResult?
    let isProbing: Bool

    var body: some View {
        if isProbing {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Running MCP initialize → tools/list handshake…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        } else if let probe, probe.succeeded {
            let pol = appState.policy(for: server.name)
            let enabledToolsCount = probe.tools.count { !pol.disabledTools.contains($0.name) }
            let savedTokens = probe.tools
                .filter { pol.disabledTools.contains($0.name) }
                .reduce(0) { $0 + $1.estimatedTokens }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(
                        "\(probe.serverTitle ?? server.name) • \(enabledToolsCount)/\(probe.tools.count) enabled • " +
                        "\(String(format: "%.0f ms", probe.latencyMs))"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
                    if savedTokens > 0 {
                        Text("Saving ~\(TokenEstimator.formatCompact(savedTokens)) tok")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.teal.opacity(0.16), in: Capsule())
                            .foregroundStyle(.teal)
                    }
                    Spacer()
                }

                HStack(spacing: 12) {
                    Toggle("Rug-Pull Shield", isOn: Binding(
                        get: { pol.rugPullShieldEnabled },
                        set: { next in Task { await appState.setRugPullShield(enabled: next, for: server.name) } }
                    ))
                    .toggleStyle(.checkbox)
                    .controlSize(.small)

                    Toggle("Redact Responses", isOn: Binding(
                        get: { pol.redactResponses },
                        set: { next in Task { await appState.setResponseRedaction(enabled: next, for: server.name) } }
                    ))
                    .toggleStyle(.checkbox)
                    .controlSize(.small)

                    Spacer()

                    Button("Pin \(probe.tools.count) Schemas") {
                        Task { await appState.pinCurrentTools(for: server) }
                    }
                    .controlSize(.small)
                    .help("Save SHA-256 hashes of all tool descriptions and schemas for Rug-Pull Shield")
                }

                ForEach(probe.tools) { tool in
                    let isAllowed = !pol.disabledTools.contains(tool.name)
                    HStack {
                        Toggle("", isOn: Binding(
                            get: { isAllowed },
                            set: { _ in Task { await appState.toggleToolAllowed(serverName: server.name, toolName: tool.name) } }
                        ))
                        .labelsHidden()
                        .toggleStyle(.checkbox)
                        .controlSize(.small)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(tool.name)
                                .font(.callout.monospaced())
                                .strikethrough(!isAllowed)
                                .foregroundStyle(isAllowed ? .primary : .secondary)
                            if !tool.description.isEmpty {
                                Text(tool.description)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer()
                        Text("\(tool.estimatedTokens) tok")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
                }
            }
        } else if let probe, let err = probe.errorMessage {
            VStack(alignment: .leading, spacing: 8) {
                Label(err, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
                HStack(spacing: 8) {
                    Button("Retry Probe") { Task { await appState.probeServer(server) } }
                        .controlSize(.small)
                    Button("Copy Error") { appState.copyTransient(err, label: "probe error") }
                        .controlSize(.small)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        } else if case .http = server.transport {
            Text(
                "Live stdio probing applies to local stdio servers. " +
                "Showing estimated schema token footprint for this HTTP endpoint."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        } else {
            Text("Click 'Probe Tools' to run a live MCP initialize → tools/list check and measure exact per-tool token cost.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}
