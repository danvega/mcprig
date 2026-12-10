import MCPRigCore
import SwiftUI

struct OverviewView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerRow
                if !appState.onboardingDismissed {
                    OnboardingQuickStartCard()
                }
                kpiGrid
                if appState.workspaceMode == .liveMac && !appState.isLoading && appState.allServers.isEmpty {
                    emptyLiveMacBanner
                }
                if !appState.quarantinedAlerts.isEmpty {
                    quarantineBanner
                }
                if !appState.malformedClients.isEmpty {
                    malformedConfigBanner
                }
                if !appState.exposedSecrets.isEmpty {
                    securityAlertBanner
                }
                if !appState.inspector.savedTargets.isEmpty {
                    SavedLabTargetsSection(
                        title: "Playground — Saved & Recent",
                        maxItems: 5,
                        showOpenLabLink: true
                    )
                }
                DoctorHealthCard()
                contextBudgetCard
                quickProfilesCard
                recentTrafficCard
            }
            .padding(24)
        }
        .navigationTitle("Overview")
    }

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("MCP Rig")
                    .font(.title2.weight(.semibold))
                Text("The native macOS workbench for your MCP servers — configs, Keychain vault, Playground, and live traffic.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private var kpiGrid: some View {
        let cols = Array(repeating: GridItem(.flexible(minimum: 150), spacing: 14), count: 4)
        return LazyVGrid(columns: cols, spacing: 14) {
            kpiCard(
                title: "Discovered Clients",
                value: "\(appState.discoveredClients.count)",
                subtitle: "of \(MCPClientKind.allCases.count) supported",
                symbol: "laptopcomputer",
                tint: .blue
            ) {
                appState.selectedClientFilter = nil
                appState.selectedSection = .servers
            }

            kpiCard(
                title: "Active Servers",
                value: "\(appState.activeServers.count)",
                subtitle: "\(appState.allServers.count) total configured",
                symbol: "server.rack",
                tint: .indigo
            ) {
                appState.selectedSection = .servers
            }

            kpiCard(
                title: "Exposed Secrets",
                value: "\(appState.exposedSecrets.count)",
                subtitle: "\(appState.securedSecrets.count) in Keychain",
                symbol: appState.exposedSecrets.isEmpty ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                tint: appState.exposedSecrets.isEmpty ? .green : .orange
            ) {
                appState.selectedSection = .secrets
            }

            kpiCard(
                title: "Context Overhead",
                value: TokenEstimator.formatCompact(appState.totalActiveSchemaTokens),
                subtitle: "\(Int((appState.contextUtilizationRatio * 100).rounded()))% of \(appState.contextBudget.label)",
                symbol: "gauge.with.dots.needle.67percent",
                tint: appState.contextUtilizationRatio > 0.25 ? .orange : .teal
            ) {
                appState.selectedSection = .profiles
            }
        }
    }

    // swiftlint:disable:next function_parameter_count
    private func kpiCard(
        title: String,
        value: String,
        subtitle: String,
        symbol: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: symbol)
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                }
                Text(value)
                    .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.separator.opacity(0.6), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value), \(subtitle)")
    }

    private var quarantineBanner: some View {
        let count = appState.quarantinedAlerts.count
        return HStack(spacing: 12) {
            Image(systemName: "shield.slash.fill")
                .font(.title3)
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 2) {
                Text("Rug-Pull Shield quarantined \(count) mutated tool\(count == 1 ? "" : "s")")
                    .font(.callout.weight(.semibold))
                Text("Tool descriptions or schemas changed after SHA-256 pinning. Review diffs before approving.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let first = appState.quarantinedAlerts.first {
                Button("Review Diff") {
                    appState.inspectingQuarantineAlert = first
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(Color.red.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.red.opacity(0.35), lineWidth: 1))
    }
}

private extension OverviewView {
    var emptyLiveMacBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.title2)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("No MCP servers detected on your Mac yet")
                    .font(.headline)
                Text("Add your first server, test one in Playground, or explore sample data in the Demo Workspace.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Add Server") {
                appState.showingNewServerSheet = true
            }
            .buttonStyle(.borderedProminent)
            if !appState.hideDemoWorkspace {
                Button("Try Demo") {
                    appState.requestWorkspaceModeSwitch(.demo)
                }
            }
        }
        .padding(14)
        .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1))
    }

    var malformedConfigBanner: some View {
        let names = appState.malformedClients.map(\.client.displayName).joined(separator: ", ")
        return HStack(spacing: 12) {
            Image(systemName: "exclamationmark.octagon.fill")
                .font(.title2)
                .foregroundStyle(.red)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Malformed JSON detected in \(names)")
                    .font(.headline)
                Text("Inspect the syntax error, open the config file in your editor, or restore a previous backup.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Inspect & Recover") {
                appState.selectedClientFilter = appState.malformedClients.first?.client
                appState.selectedSection = .servers
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .accessibilityIdentifier("overview.recoverMalformed")
        }
        .padding(14)
        .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.red.opacity(0.35), lineWidth: 1)
        )
    }

    var securityAlertBanner: some View {
        let count = appState.exposedSecrets.count
        let noun = count == 1 ? "plaintext secret" : "plaintext secrets"
        let migratableCount = appState.migratableExposedSecrets.count

        return HStack(spacing: 12) {
            Image(systemName: "key.radiowaves.forward.fill")
                .font(.title2)
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(count) \(noun) detected in MCP JSON configs")
                    .font(.headline)
                Text("Preview exact diffs before moving credentials into macOS Keychain.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Review Vault") {
                appState.selectedSection = .secrets
            }
            .accessibilityIdentifier("overview.reviewVault")

            if migratableCount > 0 {
                Button("Preview Migration (\(migratableCount))") {
                    Task { await appState.previewSecretMigration(for: appState.exposedSecrets) }
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .accessibilityIdentifier("overview.secureAll")
            }
        }
        .padding(14)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.orange.opacity(0.35), lineWidth: 1)
        )
    }

    var contextBudgetCard: some View {
        let query = appState.searchText.lowercased()
        let topServers = appState.deduplicatedTopServers.filter {
            query.isEmpty || $0.name.lowercased().contains(query)
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Context Window Token Footprint", systemImage: "chart.bar.xaxis")
                    .font(.headline)
                Spacer()
                Text(
                    "\(TokenEstimator.formatCompact(appState.totalActiveSchemaTokens)) / " +
                    "\(TokenEstimator.formatCompact(appState.contextBudget.rawValue)) tokens"
                )
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            ProgressView(value: appState.contextUtilizationRatio)
                .tint(appState.contextUtilizationRatio > 0.25 ? .orange : .accentColor)

            if topServers.isEmpty {
                Text(
                    appState.searchText.isEmpty
                        ? "No active MCP servers found."
                        : "No active servers match '\(appState.searchText)'."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 6) {
                    ForEach(topServers.prefix(5), id: \.name) { item in
                        HStack {
                            Text(item.name)
                                .font(.callout.monospaced())
                                .lineLimit(1)
                                .frame(width: 150, alignment: .leading)
                            GeometryReader { geo in
                                let maxTokens = max(topServers.first?.tokens ?? 1, 1)
                                let ratio = CGFloat(item.tokens) / CGFloat(maxTokens)
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(item.tokens > 8_000 ? Color.orange.opacity(0.75) : Color.accentColor.opacity(0.7))
                                    .frame(width: max(8, geo.size.width * ratio), height: 10)
                                    .frame(maxHeight: .infinity, alignment: .center)
                            }
                            .frame(height: 16)
                            Text("\(TokenEstimator.formatCompact(item.tokens)) tok")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 72, alignment: .trailing)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(item.name): \(item.tokens) estimated tokens")
                    }
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    var quickProfilesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Server Profiles", systemImage: "square.stack.3d.up")
                    .font(.headline)
                Spacer()
                Button("Manage Profiles") {
                    appState.selectedSection = .profiles
                }
                .buttonStyle(.link)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 10)], spacing: 10) {
                ForEach(appState.filteredProfiles) { profile in
                    HStack(spacing: 10) {
                        Image(systemName: profile.icon)
                            .font(.title3)
                            .frame(width: 28)
                            .foregroundStyle(.tint)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.name)
                                .font(.callout.weight(.semibold))
                            Text("\(profile.enabledServerNames.count) servers • \(profile.summary)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button("Preview") {
                            Task { await appState.previewProfile(profile) }
                        }
                        .controlSize(.small)
                        .accessibilityIdentifier("overview.profile.\(profile.name)")
                    }
                    .padding(12)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(
                                appState.activeProfileID == profile.id ? Color.accentColor : Color.secondary.opacity(0.2),
                                lineWidth: appState.activeProfileID == profile.id ? 1.5 : 1
                            )
                    )
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    var recentTrafficCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Recent MCP Traffic", systemImage: "waveform.path.ecg")
                    .font(.headline)
                Spacer()
                Button("Open Inspector") { appState.selectedSection = .traffic }
                    .buttonStyle(.link)
            }
            if appState.filteredTraffic.isEmpty {
                Text(
                    appState.searchText.isEmpty
                        ? "No proxied traffic recorded yet. Wrap any stdio server with MCP Rig Proxy to inspect live calls."
                        : "No recent traffic matches '\(appState.searchText)'."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            } else {
                ForEach(appState.filteredTraffic.prefix(5)) { event in
                    OverviewTrafficRow(event: event) {
                        appState.selectedTrafficID = event.id
                        appState.selectedSection = .traffic
                    }
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct OverviewTrafficRow: View {
    let event: TrafficEvent
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                TrafficDirectionBadge(direction: event.direction)
                Text(event.serverName)
                    .font(.callout.monospaced().weight(.medium))
                    .lineLimit(1)
                    .frame(width: 115, alignment: .leading)
                Text(event.method)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if let latency = event.latencyMs {
                    Text(String(format: "%.0f ms", latency))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text("\(TokenEstimator.formatCompact(event.estimatedTokens)) tok")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 65, alignment: .trailing)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
