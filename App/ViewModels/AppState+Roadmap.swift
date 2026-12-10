import AppKit
import Foundation
import MCPRigCore
import UniformTypeIdentifiers

extension AppState {
    // MARK: - Toolsets, Rug-Pull Shield & Mock Rules

    public var quarantinedAlerts: [QuarantinedToolAlert] {
        toolPolicies.quarantinedAlerts
    }

    public var orphanedProcessCount: Int {
        runningProcesses.count { $0.isOrphaned }
    }

    public func policy(for serverName: String) -> ServerToolPolicy {
        toolPolicies.servers[serverName] ?? ServerToolPolicy()
    }

    public func toggleToolAllowed(serverName: String, toolName: String) async {
        var pol = policy(for: serverName)
        if pol.disabledTools.contains(toolName) {
            pol.disabledTools.remove(toolName)
        } else {
            pol.disabledTools.insert(toolName)
        }
        await saveToolPolicy(pol, for: serverName, message: "Updated toolset for '\(serverName)'")
    }

    public func setRugPullShield(enabled: Bool, for serverName: String) async {
        var pol = policy(for: serverName)
        pol.rugPullShieldEnabled = enabled
        await saveToolPolicy(
            pol,
            for: serverName,
            message: enabled ? "Enabled Rug-Pull Shield for '\(serverName)'" : "Disabled Rug-Pull Shield for '\(serverName)'"
        )
    }

    public func setResponseRedaction(enabled: Bool, for serverName: String) async {
        var pol = policy(for: serverName)
        pol.redactResponses = enabled
        await saveToolPolicy(
            pol,
            for: serverName,
            message: enabled ? "Enabled response redaction for '\(serverName)'" : "Disabled response redaction"
        )
    }

    public func pinCurrentTools(for server: MCPServerConfig) async {
        guard let probe = probeResults[server.id], probe.succeeded, !probe.tools.isEmpty else {
            errorMessage = "Probe '\(server.name)' first so MCP Rig can hash its tool schemas."
            return
        }
        let records = probe.tools.map { tool in
            let hash = ToolSchemaHasher.hashTool(name: tool.name, description: tool.description, inputSchemaJSON: "{}")
            return PinnedToolRecord(name: tool.name, sha256: hash, description: tool.description, inputSchemaJSON: "{}")
        }
        do {
            toolPolicies = try await toolPolicyStore.pinTools(records, for: server.name)
            flashStatus("Pinned \(records.count) tool schemas for '\(server.name)'")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func saveToolMock(serverName: String, toolName: String, rule: ToolMockRule?) async {
        var pol = policy(for: serverName)
        if let rule {
            pol.mockRules[toolName] = rule
        } else {
            pol.mockRules.removeValue(forKey: toolName)
        }
        await saveToolPolicy(
            pol,
            for: serverName,
            message: rule != nil ? "Saved mock response for '\(toolName)'" : "Removed mock for '\(toolName)'"
        )
    }

    public func approveQuarantinedAlert(_ alert: QuarantinedToolAlert) async {
        do {
            toolPolicies = try await toolPolicyStore.approveQuarantinedAlert(id: alert.id)
            if inspectingQuarantineAlert?.id == alert.id { inspectingQuarantineAlert = nil }
            flashStatus("Approved updated schema for '\(alert.toolName)'")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func dismissQuarantinedAlert(_ alert: QuarantinedToolAlert) async {
        do {
            toolPolicies = try await toolPolicyStore.dismissQuarantinedAlert(id: alert.id)
            if inspectingQuarantineAlert?.id == alert.id { inspectingQuarantineAlert = nil }
            flashStatus("Dismissed quarantine alert for '\(alert.toolName)'")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveToolPolicy(_ policy: ServerToolPolicy, for serverName: String, message: String) async {
        do {
            toolPolicies = try await toolPolicyStore.savePolicy(policy, for: serverName)
            flashStatus(message)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Process Watchdog & Zombie Reaper

    public func refreshRunningProcesses() async {
        let redactor = makeCurrentSecretRedactor()
        runningProcesses = await processWatchdog.listRunningMCPProcesses(
            configuredServers: allServers,
            redactor: redactor
        )
    }

    public func terminateProcess(_ proc: RunningMCPProcess, force: Bool = false) async {
        let ok = processWatchdog.terminate(pid: proc.pid, force: force)
        if ok {
            flashStatus(force ? "Force-killed PID \(proc.pid)" : "Sent SIGTERM to PID \(proc.pid)")
            try? await Task.sleep(for: .milliseconds(250))
            await refreshRunningProcesses()
        } else {
            errorMessage = "Could not terminate PID \(proc.pid)."
        }
    }

    public func reapAllOrphanedProcesses() async {
        let orphans = runningProcesses.filter(\.isOrphaned)
        guard !orphans.isEmpty else {
            flashStatus("No orphaned MCP processes found")
            return
        }
        var killed = 0
        for proc in orphans where processWatchdog.terminate(pid: proc.pid, force: false) {
            killed += 1
        }
        try? await Task.sleep(for: .milliseconds(300))
        await refreshRunningProcesses()
        flashStatus("Reaped \(killed) orphaned MCP process\(killed == 1 ? "" : "es")")
    }

    // MARK: - Team-Safe Profile Bundle Export & Import

    public func exportTeamBundle(for profile: ServerProfile) async {
        let matching = allServers.filter { profile.enabledServerNames.contains($0.name) }
        let bundle = ProfileBundleService.exportBundle(
            name: profile.name,
            description: profile.summary,
            servers: matching
        )
        let panel = NSSavePanel()
        panel.title = "Export Secret-Free Team Profile Bundle"
        panel.allowedContentTypes = [.json]
        let slug = profile.name.lowercased().replacingOccurrences(of: " ", with: "-")
        panel.nameFieldStringValue = "\(slug).mcprig-profile.json"

        let resp = await panel.begin()
        guard resp == .OK, let url = panel.url else { return }
        do {
            let data = try ProfileBundleService.encodeJSON(bundle)
            try data.write(to: url, options: .atomic)
            flashStatus("Exported secret-free team bundle (\(bundle.servers.count) servers)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func chooseTeamBundleToImport() async {
        let panel = NSOpenPanel()
        panel.title = "Import Team Profile Bundle"
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        let resp = await panel.begin()
        guard resp == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            pendingImportBundle = try ProfileBundleService.decodeJSON(data)
        } catch {
            errorMessage = "Invalid team profile bundle: \(error.localizedDescription)"
        }
    }

    public func confirmImportTeamBundle(
        _ bundle: TeamProfileBundle,
        secretValues: [String: String],
        targetClients: [MCPClientKind]
    ) async {
        guard !targetClients.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let count = try await ProfileBundleService.importBundle(
                bundle,
                secretValues: secretValues,
                targetClients: targetClients,
                configStore: configStore,
                secretStore: secretStore,
                proxyBinaryPath: proxyBinaryPath
            )
            pendingImportBundle = nil
            await reloadAll()
            flashStatus("Imported '\(bundle.name)' (\(count) server entries wired)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Live Traffic Replay into Playground

    public func replayTrafficEventInServerLab(_ event: TrafficEvent) {
        if let server = allServers.first(where: { $0.name == event.serverName }) {
            inspector.loadFromServer(server)
        }
        if let data = event.redactedPayload.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let params = obj["params"] as? [String: Any],
           let toolName = params["name"] as? String {
            let argsObj = (params["arguments"] as? [String: Any]) ?? [:]
            let argsJSON = InspectorSchemaParser.prettyJSON(from: argsObj)
            inspector.selectedToolName = toolName
            inspector.inputMode = .rawJSON
            inspector.rawArgumentsJSON = argsJSON
        }
        selectedSection = .inspector
        flashStatus("Loaded '\(event.serverName)' call into Playground — click Connect to replay")
    }

    // MARK: - Server Pruning & Cleanup

    public func matchingServersAcrossClients(named name: String) -> [MCPServerConfig] {
        allServers.filter { $0.name == name }
            .sorted { $0.client.displayName < $1.client.displayName }
    }

    public func keychainAccounts(for servers: [MCPServerConfig]) -> [String] {
        var accounts = Set<String>()
        for server in servers {
            for value in server.env.values {
                if let acct = KeychainReference.accountName(fromReference: value) {
                    accounts.insert(acct)
                }
            }
            if case let .http(_, headers, _) = server.transport {
                for value in headers.values {
                    let stripped = value
                        .replacingOccurrences(of: "Bearer ", with: "")
                        .replacingOccurrences(of: "Basic ", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if let acct = KeychainReference.accountName(fromReference: stripped) {
                        accounts.insert(acct)
                    }
                }
            }
        }
        return accounts.sorted()
    }

    public func localArtifactURLs(for server: MCPServerConfig) -> [URL] {
        guard case .stdio = server.transport else { return [] }
        let fm = FileManager.default
        var found: [URL] = []
        var seen = Set<String>()
        let candidates = ([server.effectiveCommand].compactMap { $0 } + server.effectiveArgs)
        for raw in candidates {
            let expanded = NSString(string: raw).expandingTildeInPath
            guard expanded.hasPrefix("/"),
                  !expanded.hasPrefix("/usr/bin"),
                  !expanded.hasPrefix("/bin/"),
                  !expanded.hasPrefix("/opt/homebrew/bin/"),
                  !expanded.contains("/.sdkman/"),
                  !expanded.contains("/.nvm/"),
                  fm.fileExists(atPath: expanded) else { continue }
            if seen.insert(expanded).inserted {
                found.append(URL(fileURLWithPath: expanded))
            }
        }
        return found
    }

    public func pruneServers(
        _ targets: [MCPServerConfig],
        deleteKeychainSecrets: Bool,
        stopRunningProcesses: Bool
    ) async {
        guard !targets.isEmpty else { return }
        let manager = ServerManagementService(
            configStore: configStore,
            secretStore: secretStore,
            proxyBinaryPath: proxyBinaryPath
        )

        var removedCount = 0
        for target in targets {
            do {
                _ = try await manager.deleteServer(named: target.name, from: target.client)
                removedCount += 1
            } catch {
                errorMessage = "Failed to remove '\(target.name)' from \(target.client.displayName): " +
                    error.localizedDescription
            }
        }

        var deletedSecrets = 0
        if deleteKeychainSecrets {
            let targetIDs = Set(targets.map(\.id))
            let remaining = allServers.filter { !targetIDs.contains($0.id) }
            let stillReferenced = Set(keychainAccounts(for: remaining))
            for account in keychainAccounts(for: targets) where !stillReferenced.contains(account) {
                if (try? secretStore.deleteSecret(account: account)) != nil {
                    deletedSecrets += 1
                }
            }
        }

        var stoppedProcs = 0
        if stopRunningProcesses {
            let names = Set(targets.map { $0.name.lowercased() })
            let matchingProcs = runningProcesses.filter { proc in
                guard let matched = proc.matchedServerName?.lowercased() else { return false }
                return names.contains(matched)
            }
            for proc in matchingProcs {
                await terminateProcess(proc, force: false)
                stoppedProcs += 1
            }
        }

        await reloadAll()
        let name = targets.first?.name ?? "server"
        var extras: [String] = []
        if deletedSecrets > 0 {
            extras.append("\(deletedSecrets) Keychain secret\(deletedSecrets == 1 ? "" : "s") removed")
        }
        if stoppedProcs > 0 {
            extras.append("\(stoppedProcs) process\(stoppedProcs == 1 ? "" : "es") stopped")
        }
        let suffix = extras.isEmpty ? "backup saved" : extras.joined(separator: ", ") + "; backup saved"
        flashStatus(
            "Removed '\(name)' from \(removedCount) client\(removedCount == 1 ? "" : "s") (\(suffix))"
        )
    }
}
