import Foundation
import MCPRigCore

public struct DiscoverInstallRequest: Sendable {
    public let item: DiscoverServerItem
    public let serverName: String
    public let clients: [MCPClientKind]
    public let secretEnvValues: [String: String]
    public let plainEnvValues: [String: String]
    public let headerValues: [String: String]

    public init(
        item: DiscoverServerItem,
        serverName: String,
        clients: [MCPClientKind],
        secretEnvValues: [String: String],
        plainEnvValues: [String: String],
        headerValues: [String: String]
    ) {
        self.item = item
        self.serverName = serverName
        self.clients = clients
        self.secretEnvValues = secretEnvValues
        self.plainEnvValues = plainEnvValues
        self.headerValues = headerValues
    }
}

extension AppState {
    public var curatedDiscoverItems: [DiscoverServerItem] {
        DiscoverCatalog.allCurated(proxyBinaryPath: proxyBinaryPath)
    }

    /// Returns all MCP clients in the active workspace that already have this server installed.
    public func installedClients(for item: DiscoverServerItem) -> [MCPClientKind] {
        var seen = Set<MCPClientKind>()
        var result: [MCPClientKind] = []
        for server in allServers where item.matchesExistingServer(server) {
            if seen.insert(server.client).inserted {
                result.append(server.client)
            }
        }
        return result
    }

    /// Installs a discovered server into one or more MCP clients at once, storing all stdio
    /// secret fields directly inside macOS Keychain (never writing raw keys to disk).
    public func installDiscoveredServer(_ request: DiscoverInstallRequest) async {
        guard !request.clients.isEmpty else { return }
        let manager = ServerManagementService(
            configStore: configStore,
            secretStore: secretStore,
            proxyBinaryPath: proxyBinaryPath
        )

        var installedNames: [String] = []
        var firstSavedID: String?
        do {
            for client in request.clients {
                let config = request.item.toServerConfig(
                    for: client,
                    customServerName: request.serverName,
                    plainEnv: request.plainEnvValues,
                    headers: request.headerValues
                )
                let (saved, _) = try await manager.upsertServer(
                    config,
                    directKeychainEnvSecrets: request.item.transport.isHTTP ? [:] : request.secretEnvValues
                )
                if firstSavedID == nil { firstSavedID = saved.id }
                installedNames.append(client.displayName)
            }
            discover.installingItem = nil
            await reloadAll()
            if let firstSavedID {
                selectedServerID = firstSavedID
            }
            let secretCount = request.item.transport.isHTTP ? 0 : request.secretEnvValues.count
            let keyNote = secretCount == 0
                ? ""
                : " · \(secretCount) \(secretCount == 1 ? "key" : "keys") saved to Keychain"
            let clientSummary = installedNames.count == 1
                ? installedNames[0]
                : "\(installedNames.count) clients"
            flashStatus("Installed '\(request.serverName)' to \(clientSummary)\(keyNote)")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Loads any discovered server straight into the native Playground so the user can inspect
    /// its tools, schemas, and token footprint before installing it into any client.
    public func tryDiscoveredInPlayground(_ item: DiscoverServerItem) {
        let target = item.toInspectorTarget()
        inspector.loadTarget(target)
        selectedSection = .inspector
        if item.hasSecretFields {
            inspector.showingAuthSheet = item.transport.isHTTP
            inspector.showingTargetConfigSheet = !item.transport.isHTTP
            flashStatus("Loaded '\(item.displayName)' into Playground — add credentials to connect")
        } else {
            flashStatus("Connecting '\(item.displayName)' in Playground…")
            let store = secretStore
            let isDemo = workspaceMode == .demo
            Task { @MainActor in
                await Task.yield()
                await inspector.connect(secretStore: store, simulatedDemo: isDemo)
            }
        }
    }
}
