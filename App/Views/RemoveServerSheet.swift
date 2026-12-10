import MCPRigCore
import SwiftUI

/// Guided Remove / Prune sheet for detaching an MCP server from one or all clients,
/// cleaning up Keychain secrets & active processes, and revealing local binaries/JARs.
struct RemoveServerSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let server: MCPServerConfig

    @State private var selectedServerIDs: Set<String> = []
    @State private var deleteKeychainSecrets: Bool = true
    @State private var stopRunningProcesses: Bool = true
    @State private var isRemoving: Bool = false

    private var matchingServers: [MCPServerConfig] {
        let matches = appState.matchingServersAcrossClients(named: server.name)
        return matches.isEmpty ? [server] : matches
    }

    private var selectedServers: [MCPServerConfig] {
        matchingServers.filter { selectedServerIDs.contains($0.id) }
    }

    private var keychainAccountsToClean: [String] {
        let selectedIDs = Set(selectedServers.map(\.id))
        let remaining = appState.allServers.filter { !selectedIDs.contains($0.id) }
        let stillReferenced = Set(appState.keychainAccounts(for: remaining))
        return appState.keychainAccounts(for: selectedServers).filter { !stillReferenced.contains($0) }
    }

    private var matchingProcesses: [RunningMCPProcess] {
        let targetName = server.name.lowercased()
        return appState.runningProcesses.filter { $0.matchedServerName?.lowercased() == targetName }
    }

    private var localArtifacts: [URL] {
        appState.localArtifactURLs(for: server)
    }

    private var reclaimedTokens: Int {
        selectedServers.filter(\.enabled).reduce(0) { $0 + $1.estimatedSchemaTokens }
    }

    private var runtimeSummary: String {
        switch server.transport {
        case .http:
            return "HTTP endpoint — removing detaches the client config without stopping any remote service."
        case .stdio:
            let cmd = URL(fileURLWithPath: server.effectiveCommand ?? "").lastPathComponent.lowercased()
            if ["npx", "uvx", "uv", "bunx", "pnpx", "docker"].contains(cmd) {
                return "Runs via ephemeral '\(cmd)' runner — removing the config entry cleanly stops it."
            }
            if !localArtifacts.isEmpty {
                return "MCP Rig never auto-deletes local project files. Reveal the file below if you want to trash it."
            }
            return "Local stdio command — removing detaches this server from the selected client config(s)."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                headerRow
                clientScopeSection
                cleanupSection
                safetyNote
            }
            .padding(22)

            Divider()

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(role: .destructive) {
                    performPrune()
                } label: {
                    let count = selectedServers.count
                    Text(count > 1 ? "Prune from \(count) Clients" : "Remove Server")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(selectedServers.isEmpty || isRemoving)
                .accessibilityIdentifier("removeServer.confirm")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .frame(width: 560)
        .onAppear {
            selectedServerIDs = [server.id]
        }
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "trash.circle.fill")
                .font(.system(size: 32))
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text("Remove '\(server.name)'")
                    .font(.title3.weight(.semibold))
                Text(
                    reclaimedTokens > 0
                        ? "Reclaims ~\(TokenEstimator.formatCompact(reclaimedTokens)) context tokens across selected clients."
                        : "Removes this MCP server configuration cleanly from selected clients."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var clientScopeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(matchingServers.count > 1 ? "INSTALLED IN \(matchingServers.count) CLIENTS" : "CLIENT CONFIG")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if matchingServers.count > 1 {
                    let allSelected = selectedServerIDs.count == matchingServers.count
                    Button(allSelected ? "Only \(server.client.displayName)" : "Select All (\(matchingServers.count))") {
                        selectedServerIDs = allSelected ? [server.id] : Set(matchingServers.map(\.id))
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

            VStack(spacing: 6) {
                ForEach(matchingServers) { item in
                    let isSelected = selectedServerIDs.contains(item.id)
                    let configFile = appState.snapshots
                        .first { $0.client == item.client }?.configURL.lastPathComponent ?? "config"
                    HStack(spacing: 10) {
                        Toggle(isOn: Binding(
                            get: { isSelected },
                            set: { checked in
                                if checked {
                                    selectedServerIDs.insert(item.id)
                                } else {
                                    selectedServerIDs.remove(item.id)
                                }
                            }
                        )) {
                            HStack(spacing: 8) {
                                Image(systemName: item.client.sfSymbol)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16)
                                Text(item.client.displayName)
                                    .font(.callout.weight(.medium))
                                Text(configFile)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                        Text(item.enabled ? "~\(TokenEstimator.formatCompact(item.estimatedSchemaTokens)) tok" : "Disabled")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(.background, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.separator.opacity(0.45), lineWidth: 1))
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private var cleanupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("CLEANUP & LOCAL FILES")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            if !keychainAccountsToClean.isEmpty {
                Toggle(
                    "Also delete \(keychainAccountsToClean.count) unused macOS Keychain " +
                    "secret\(keychainAccountsToClean.count == 1 ? "" : "s")",
                    isOn: $deleteKeychainSecrets
                )
                .toggleStyle(.checkbox)
                .font(.callout)
            }

            if !matchingProcesses.isEmpty {
                Toggle(
                    "Stop \(matchingProcesses.count) running background " +
                    "process\(matchingProcesses.count == 1 ? "" : "es")",
                    isOn: $stopRunningProcesses
                )
                .toggleStyle(.checkbox)
                .font(.callout)
            }

            Text(runtimeSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(localArtifacts, id: \.path) { url in
                HStack(spacing: 8) {
                    Image(systemName: "doc.fill")
                        .foregroundStyle(.secondary)
                    Text(url.path)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Reveal in Finder") {
                        appState.revealInFinder(url)
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.background, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator.opacity(0.45), lineWidth: 1))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private var safetyNote: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(.green)
            Text("A timestamped 0600 backup is saved before removing, so you can restore anytime from Backups.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func performPrune() {
        let targets = selectedServers
        guard !targets.isEmpty else { return }
        isRemoving = true
        Task {
            await appState.pruneServers(
                targets,
                deleteKeychainSecrets: deleteKeychainSecrets,
                stopRunningProcesses: stopRunningProcesses
            )
            dismiss()
        }
    }
}
