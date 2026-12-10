import MCPRigCore
import SwiftUI

struct SecretsVaultView: View {
    @Environment(AppState.self) private var appState
    @State private var remediatingFinding: SecretFinding?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerRow
                if !appState.exposedSecrets.isEmpty {
                    SecretsRiskExplainerCard(
                        exposedCount: appState.exposedSecrets.count,
                        hasStdioExposed: appState.exposedSecrets.contains { $0.location == .environmentVariable },
                        hasHTTPExposed: appState.exposedSecrets.contains { $0.location == .httpHeader },
                        hasArgExposed: appState.exposedSecrets.contains { $0.location == .commandArgument }
                    )
                }
                exposedSection
                securedSection
            }
            .padding(24)
        }
        .navigationTitle("Secrets Vault")
        .sheet(item: $remediatingFinding) { finding in
            SecretRemediationSheet(finding: finding)
                .environment(appState)
        }
    }

    private var headerRow: some View {
        let migratableCount = appState.migratableExposedSecrets.count
        return HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("macOS Keychain Secrets Vault")
                    .font(.title2.weight(.semibold))
                Text(
                    "Replace plaintext tokens in JSON files with keychain:// references injected in-memory by MCP Rig Proxy."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if migratableCount > 0 {
                Button("Preview Migration (\(migratableCount))") {
                    Task { await appState.previewSecretMigration(for: appState.exposedSecrets) }
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .accessibilityIdentifier("secrets.secureAll")
            }
        }
    }

    private var exposedSection: some View {
        let items = appState.filteredExposedSecrets
        return VStack(alignment: .leading, spacing: 10) {
            Label(
                "Exposed Plaintext Secrets (\(items.count))",
                systemImage: "exclamationmark.shield.fill"
            )
            .font(.headline)
            .foregroundStyle(items.isEmpty ? Color.green : Color.orange)

            if items.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(.green)
                        .accessibilityHidden(true)
                    Text(
                        appState.searchText.isEmpty
                            ? "Zero plaintext secrets detected across all discovered MCP configurations."
                            : "No exposed secrets match '\(appState.searchText)'."
                    )
                    .font(.callout)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ForEach(items) { finding in
                    findingRow(finding)
                }
            }
        }
    }

    private var securedSection: some View {
        let items = appState.filteredSecuredSecrets
        return VStack(alignment: .leading, spacing: 10) {
            Label("Keychain-Secured References (\(items.count))", systemImage: "lock.shield.fill")
                .font(.headline)
                .foregroundStyle(.green)

            if items.isEmpty {
                Text(
                    appState.searchText.isEmpty
                        ? "No Keychain references migrated yet."
                        : "No Keychain references match '\(appState.searchText)'."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
            } else {
                ForEach(items) { finding in
                    findingRow(finding)
                }
            }
        }
    }

    private func findingRow(_ finding: SecretFinding) -> some View {
        HStack(spacing: 12) {
            Image(systemName: finding.isKeychainReference ? "key.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(finding.isKeychainReference ? Color.green : Color.orange)
                .frame(width: 22)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(finding.key)
                        .font(.callout.monospaced().weight(.semibold))
                    Text("\(finding.serverName) • \(finding.client.displayName)")
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.14), in: Capsule())
                }
                Text("\(finding.maskedPreview)  —  \(finding.reason)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if !finding.isKeychainReference {
                if finding.location == .environmentVariable {
                    Button("Preview & Move") {
                        Task { await appState.previewSecretMigration(for: [finding]) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.small)
                    .accessibilityIdentifier("secrets.migrate.\(finding.id)")
                } else {
                    HStack(spacing: 6) {
                        Button("How to Fix") {
                            remediatingFinding = finding
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                        .help("See why this secret is exposed and copy a safe Keychain / env-var replacement")

                        Button("Edit Server") {
                            appState.selectedClientFilter = finding.client
                            if let server = appState.allServers.first(where: {
                                $0.client == finding.client && $0.name == finding.serverName
                            }) {
                                appState.selectedServerID = server.id
                                appState.editingServer = server
                            }
                            appState.selectedSection = .servers
                        }
                        .controlSize(.small)
                        .help("Open this server to rotate the secret or switch to an env-var placeholder")

                        Button("View Config") {
                            if let snap = appState.snapshots.first(where: { $0.client == finding.client }) {
                                appState.inspectingClientSnapshot = snap
                            }
                        }
                        .controlSize(.small)
                        .help("Inspect the raw \(finding.client.displayName) config file where this secret lives")
                    }
                }
            } else {
                Text("Secured")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }
}
