import AppKit
import Foundation
import SwitchboardCore

extension AppState {
    // MARK: - Server Operations

    public func toggleServer(_ server: MCPServerConfig) async {
        let verb = server.enabled ? "Disabled" : "Enabled"
        do {
            _ = try await configStore.mutateClient(server.client, reason: "\(verb) \(server.name)") { current in
                var updated = current
                guard let idx = updated.firstIndex(where: { $0.name == server.name }) else {
                    throw ConfigStoreError.serverNotFound(server.name, server.client)
                }
                updated[idx].enabled.toggle()
                return updated
            }
            await reloadAll()
            flashStatus("\(verb) '\(server.name)' in \(server.client.displayName)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func toggleProxyWrap(for server: MCPServerConfig, forceUnwrapKeychainRefs: Bool = false) async {
        let migrator = SecretMigrationService(
            configStore: configStore,
            secretStore: secretStore,
            proxyBinaryPath: proxyBinaryPath
        )
        do {
            let nextWrapped = !server.isWrappedByProxy
            _ = try await migrator.setProxyWrapped(
                nextWrapped,
                client: server.client,
                serverName: server.name,
                allowBreakingKeychainRefs: forceUnwrapKeychainRefs
            )
            await reloadAll()
            flashStatus(nextWrapped ? "Wrapped '\(server.name)' with Switchboard Proxy" : "Unwrapped '\(server.name)'")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func probeServer(_ server: MCPServerConfig) async {
        let gen = workspaceGeneration
        probingServerIDs.insert(server.id)
        defer { if workspaceGeneration == gen { probingServerIDs.remove(server.id) } }

        // Demo Mode guarantee: never execute real `npx` commands on the user's Mac in Demo Mode!
        if workspaceMode == .demo {
            try? await Task.sleep(for: .milliseconds(220))
            guard workspaceGeneration == gen else { return }
            let simulated = Self.makeSimulatedDemoProbe(for: server)
            probeResults[server.id] = simulated
            let tok = TokenEstimator.formatCompact(simulated.totalSchemaTokens)
            flashStatus("Demo probed '\(server.name)': \(simulated.tools.count) tools (\(tok) tokens)")
            return
        }

        let result = await prober.probe(server: server, secretStore: secretStore)
        guard workspaceGeneration == gen else { return }
        probeResults[server.id] = result
        if result.succeeded {
            let tokensText = TokenEstimator.formatCompact(result.totalSchemaTokens)
            flashStatus("Probed '\(server.name)': \(result.tools.count) tools (\(tokensText) tokens)")
        }
    }

    private static func makeSimulatedDemoProbe(for server: MCPServerConfig) -> ServerProbeResult {
        let baseTokens = TokenEstimator.defaultServerEstimate(name: server.name)
        let sampleTools: [MCPToolSummary] = [
            MCPToolSummary(
                name: "\(server.name)_list_items",
                description: "Lists resources managed by \(server.name) (Demo Mode simulated probe)",
                estimatedTokens: max(180, baseTokens / 3)
            ),
            MCPToolSummary(
                name: "\(server.name)_search",
                description: "Full-text query across \(server.name) workspace records",
                estimatedTokens: max(220, baseTokens / 3)
            ),
            MCPToolSummary(
                name: "\(server.name)_execute_action",
                description: "Performs a structured mutation with JSON schema validation",
                estimatedTokens: max(240, baseTokens - (2 * max(180, baseTokens / 3)))
            ),
        ]
        return ServerProbeResult(
            serverName: server.name,
            succeeded: true,
            serverTitle: "\(server.name) (Demo Simulation)",
            serverVersion: "1.0.0",
            protocolVersion: "2024-11-05",
            tools: sampleTools,
            totalSchemaTokens: sampleTools.reduce(0) { $0 + $1.estimatedTokens },
            latencyMs: 42.5
        )
    }

    // MARK: - Secrets Vault Operations

    public func previewSecretMigration(for findings: [SecretFinding]) async {
        let migrator = SecretMigrationService(
            configStore: configStore,
            secretStore: secretStore,
            proxyBinaryPath: proxyBinaryPath
        )
        do {
            pendingSecretMigration = try await migrator.previewMigration(for: findings)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func applySecretMigration(_ preview: SecretMigrationPreview) async {
        let migrator = SecretMigrationService(
            configStore: configStore,
            secretStore: secretStore,
            proxyBinaryPath: proxyBinaryPath
        )
        let grouped = Dictionary(grouping: preview.findingsToMigrate, by: \.client)
        var migratedCount = 0
        var failures: [String] = []

        for client in grouped.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            let items = grouped[client] ?? []
            do {
                _ = try await migrator.migrateClientEnvSecrets(client: client, findings: items)
                migratedCount += items.count
            } catch {
                failures.append("\(client.displayName): \(error.localizedDescription)")
            }
        }

        pendingSecretMigration = nil
        await reloadAll()

        if !failures.isEmpty {
            errorMessage = "Migration finished with errors: \(failures.joined(separator: "; "))"
        }
        if migratedCount > 0 {
            let noun = migratedCount == 1 ? "secret" : "secrets"
            let skippedNote = preview.skippedFindings.isEmpty
                ? ""
                : " (\(preview.skippedFindings.count) non-env skipped)"
            flashStatus("Secured \(migratedCount) plaintext \(noun) in Keychain\(skippedNote)")
        }
    }

    // MARK: - Profiles

    public func previewProfile(_ profile: ServerProfile) async {
        pendingProfilePreview = await profileManager.preview(profile: profile, snapshots: snapshots)
    }

    public func applyProfile(_ profile: ServerProfile) async {
        do {
            let created = try await profileManager.apply(profile: profile, snapshots: snapshots)
            activeProfileID = profile.id
            pendingProfilePreview = nil
            await reloadAll()
            let noun = created.count == 1 ? "backup" : "backups"
            flashStatus("Activated profile '\(profile.name)' (\(created.count) \(noun) created)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func saveProfile(_ profile: ServerProfile, isNew: Bool) async {
        do {
            profiles = try await profileManager.upsertProfile(profile)
            flashStatus(isNew ? "Created profile '\(profile.name)'" : "Updated profile '\(profile.name)'")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteProfile(_ profile: ServerProfile) async {
        do {
            profiles = try await profileManager.deleteProfile(id: profile.id)
            if activeProfileID == profile.id { activeProfileID = nil }
            flashStatus("Deleted profile '\(profile.name)'")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Backups & Traffic

    public func restoreBackup(_ backup: ConfigBackup) async {
        do {
            try await backupManager.restore(backup)
            await reloadAll()
            flashStatus("Restored \(backup.client.displayName) config from backup")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func latestBackup(for client: MCPClientKind) -> ConfigBackup? {
        backups.first { $0.client == client }
    }

    public func loadBackupPreview(_ backup: ConfigBackup, revealRaw: Bool) async -> String {
        guard let content = try? await backupManager.readBackupContents(backup) else {
            return "Unable to read backup file."
        }
        guard !revealRaw else { return content }
        let redactor = makeCurrentSecretRedactor()
        return redactor.redact(content)
    }

    public func loadBackupDiffVsCurrent(_ backup: ConfigBackup) async -> [ConfigDiffLine] {
        guard let backupText = try? await backupManager.readBackupContents(backup) else { return [] }
        let currentURL = URL(fileURLWithPath: backup.originalPath)
        let currentText = (try? String(contentsOf: currentURL, encoding: .utf8)) ?? ""
        let redactor = makeCurrentSecretRedactor()
        let raw = ConfigDocumentStore.computeUnifiedHunks(oldJSON: currentText, newJSON: backupText)
        return raw.map { ConfigDiffLine(id: $0.id, kind: $0.kind, text: redactor.redact($0.text)) }
    }

    public func clearTraffic() async {
        do {
            try await trafficStore.clear()
            trafficEvents = []
            selectedTrafficID = nil
            lastTrafficFileStamp = await trafficStore.fileStamp()
            flashStatus("Cleared live traffic log")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func exportRedactedTrace() async {
        let panel = NSSavePanel()
        panel.title = "Export Redacted MCP Traffic Trace"
        panel.nameFieldStringValue = "switchboard-trace-redacted.json"
        panel.allowedContentTypes = [.json]

        let response: NSApplication.ModalResponse
        if let window = NSApp.keyWindow {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = await panel.begin()
        }
        guard response == .OK, let url = panel.url else { return }

        do {
            let redactor = makeCurrentSecretRedactor()
            let data = try await trafficStore.exportRedactedJSON(events: filteredTraffic, redactor: redactor)
            try data.write(to: url, options: .atomic)
            flashStatus("Exported redacted trace to \(url.lastPathComponent)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Builds a `SecretRedactor` containing ALL stored Keychain values AND all currently exposed
    /// plaintext secrets from snapshots (works in both Live Mac and Demo modes).
    public func makeCurrentSecretRedactor() -> SecretRedactor {
        let stored = secretStore.allSecretValues()
        let exposed = SecretDetector.extractPlaintextSecretValues(from: snapshots)
        return SecretRedactor(knownSecrets: stored + exposed)
    }

    public func chooseProxyBinary() async {
        let panel = NSOpenPanel()
        panel.title = "Choose Switchboard Proxy Executable"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        let response = await panel.begin()
        guard response == .OK, let url = panel.url else { return }
        if ExecutableResolver.isValidExecutable(atPath: url.path) {
            proxyBinaryPath = url.path
            flashStatus("Updated proxy binary path")
        } else {
            errorMessage = "Selected file '\(url.lastPathComponent)' is not executable."
        }
    }

    public func resetProxyBinaryToBundled() {
        proxyBinaryPath = bundledProxyBinaryPath
        flashStatus("Reset proxy path to bundled switchboard-proxy")
    }

    public func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func openInDefaultEditor(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    /// Copies text to macOS clipboard with `org.nspasteboard.TransientType` so clipboard managers don't archive it.
    public func copyTransient(_ text: String, label: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        flashStatus("Copied \(label)")
    }

    // MARK: - Server CRUD, Cross-Client Sync & Built-in MCP

    public func upsertServer(
        _ server: MCPServerConfig,
        directKeychainEnvSecrets: [String: String],
        preserveProxyWrap: Bool = false
    ) async {
        let manager = ServerManagementService(
            configStore: configStore,
            secretStore: secretStore,
            proxyBinaryPath: proxyBinaryPath
        )
        do {
            let (saved, _) = try await manager.upsertServer(
                server,
                directKeychainEnvSecrets: directKeychainEnvSecrets,
                preserveProxyWrap: preserveProxyWrap
            )
            await reloadAll()
            selectedServerID = saved.id
            let count = directKeychainEnvSecrets.count
            let secNote = count == 0
                ? ""
                : " (\(count) \(count == 1 ? "secret" : "secrets") stored in Keychain)"
            flashStatus("Saved '\(saved.name)' in \(saved.client.displayName)\(secNote)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func deleteServer(_ server: MCPServerConfig) async {
        let manager = ServerManagementService(
            configStore: configStore,
            secretStore: secretStore,
            proxyBinaryPath: proxyBinaryPath
        )
        do {
            _ = try await manager.deleteServer(named: server.name, from: server.client)
            await reloadAll()
            flashStatus("Deleted '\(server.name)' from \(server.client.displayName) (backup saved)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func copyServer(
        _ source: MCPServerConfig,
        to targets: [MCPClientKind],
        overwriteExisting: Bool
    ) async {
        let manager = ServerManagementService(
            configStore: configStore,
            secretStore: secretStore,
            proxyBinaryPath: proxyBinaryPath
        )
        do {
            let summary = try await manager.copyServer(
                source,
                to: targets,
                overwriteExisting: overwriteExisting
            )
            await reloadAll()
            let count = summary.copiedToClients.count
            let skipNote = summary.skippedExistingClients.isEmpty
                ? ""
                : " (\(summary.skippedExistingClients.count) already existed)"
            flashStatus("Copied '\(source.name)' to \(count) client\(count == 1 ? "" : "s")\(skipNote)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func copyBuiltInMCPServerConfig() {
        let snippet = """
        {
          "switchboard": {
            "command": "\(proxyBinaryPath)",
            "args": ["mcp"]
          }
        }
        """
        copyTransient(snippet, label: "Switchboard built-in MCP server config")
    }

    // MARK: - Search Filtering Helpers

    public var filteredProfiles: [ServerProfile] {
        guard !searchText.isEmpty else { return profiles }
        let query = searchText.lowercased()
        return profiles.filter { profile in
            profile.name.lowercased().contains(query) ||
                profile.summary.lowercased().contains(query) ||
                profile.enabledServerNames.contains { $0.lowercased().contains(query) }
        }
    }

    public var filteredExposedSecrets: [SecretFinding] { filterFindings(exposedSecrets) }
    public var filteredSecuredSecrets: [SecretFinding] { filterFindings(securedSecrets) }

    public var filteredBackups: [ConfigBackup] {
        guard !searchText.isEmpty else { return backups }
        let query = searchText.lowercased()
        return backups.filter { backup in
            backup.client.displayName.lowercased().contains(query) ||
                backup.reason.lowercased().contains(query) ||
                backup.originalPath.lowercased().contains(query)
        }
    }

    public var filteredTraffic: [TrafficEvent] {
        trafficEvents.filter { event in
            if trafficErrorsOnly && !event.isError { return false }
            if trafficServerFilter != "All" && event.serverName != trafficServerFilter { return false }
            guard !searchText.isEmpty else { return true }
            let query = searchText.lowercased()
            return event.serverName.lowercased().contains(query) ||
                event.method.lowercased().contains(query) ||
                event.redactedPayload.lowercased().contains(query)
        }
    }

    private func filterFindings(_ list: [SecretFinding]) -> [SecretFinding] {
        guard !searchText.isEmpty else { return list }
        let query = searchText.lowercased()
        return list.filter { finding in
            finding.key.lowercased().contains(query) ||
                finding.serverName.lowercased().contains(query) ||
                finding.client.displayName.lowercased().contains(query) ||
                finding.reason.lowercased().contains(query)
        }
    }
}
