import Foundation
import Observation
import OSLog
import SwitchboardCore

public enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
    case overview
    case servers
    case profiles
    case secrets
    case traffic
    case backups

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: "Overview"
        case .servers: "Clients & Servers"
        case .profiles: "Profiles"
        case .secrets: "Secrets Vault"
        case .traffic: "Live Traffic"
        case .backups: "Backups"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .overview: "gauge.with.dots.needle.50percent"
        case .servers: "server.rack"
        case .profiles: "square.stack.3d.up"
        case .secrets: "key.fill"
        case .traffic: "waveform.path.ecg"
        case .backups: "clock.arrow.circlepath"
        }
    }

    public var searchPrompt: String {
        switch self {
        case .overview: "Filter servers, profiles, or traffic…"
        case .servers: "Filter servers, tools, env keys, or commands…"
        case .profiles: "Filter profiles or included servers…"
        case .secrets: "Filter secret keys, servers, or clients…"
        case .traffic: "Filter methods, servers, or payloads…"
        case .backups: "Filter backups by client, reason, or path…"
        }
    }
}

public enum WorkspaceMode: String, CaseIterable, Identifiable {
    case demo
    case liveMac

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .demo: "Demo Workspace"
        case .liveMac: "Live Mac"
        }
    }

    public var subtitle: String {
        switch self {
        case .demo: "Isolated sample configs — zero changes to your real Mac"
        case .liveMac: "Scanning real MCP client configs & macOS Keychain"
        }
    }
}

@MainActor
@Observable
public final class AppState {
    static let logger = Logger(subsystem: "dev.danvega.switchboard", category: "AppState")
    private static let budgetDefaultsKey = "switchboard.contextBudget"
    private static let proxyPathDefaultsKey = "switchboard.proxyBinaryPath"

    // Navigation & Filters
    public var selectedSection: SidebarSection = .overview
    public var selectedClientFilter: MCPClientKind?
    public var selectedServerID: String?
    public var selectedTrafficID: UUID?
    public var searchText: String = ""
    public var trafficErrorsOnly: Bool = false
    public var trafficServerFilter: String = "All"

    // Settings & Mode (non-secret UI preferences persisted to UserDefaults)
    public var workspaceMode: WorkspaceMode = .demo
    public var contextBudget: TokenEstimator.ContextBudgetPreset {
        didSet { UserDefaults.standard.set(contextBudget.rawValue, forKey: Self.budgetDefaultsKey) }
    }
    public var proxyBinaryPath: String {
        didSet { UserDefaults.standard.set(proxyBinaryPath, forKey: Self.proxyPathDefaultsKey) }
    }

    // Domain State
    public var snapshots: [MCPClientSnapshot] = []
    public var profiles: [ServerProfile] = []
    public var activeProfileID: UUID?
    public var secretFindings: [SecretFinding] = []
    public var trafficEvents: [TrafficEvent] = []
    public var backups: [ConfigBackup] = []
    public var probeResults: [String: ServerProbeResult] = [:]
    public var probingServerIDs: Set<String> = []

    // UI Feedback & Sheets
    public var pendingProfilePreview: ProfileSwitchPreview?
    public var pendingSecretMigration: SecretMigrationPreview?
    public var statusMessage: String?
    public var errorMessage: String?
    public var isLoading: Bool = false

    // Backing Services
    var configStore: ConfigDocumentStore
    var backupManager: BackupManager
    var profileManager: ProfileManager
    var trafficStore: TrafficStore
    var secretStore: any SecretStore
    let prober = MCPServerProber(timeoutSeconds: 8.0)

    private struct StoredTasks {
        var polling: Task<Void, Never>?
        var status: Task<Void, Never>?
        var workspaceSwitch: Task<Void, Never>?
    }

    var workspaceGeneration: UInt64 = 0
    var lastTrafficFileStamp: String?
    private let tasks = OSAllocatedUnfairLock(initialState: StoredTasks())

    public var bundledProxyBinaryPath: String {
        Bundle.main.url(forAuxiliaryExecutable: "switchboard-proxy")?.path
            ?? "/usr/local/bin/switchboard-proxy"
    }

    public init(autoStart: Bool = true) {
        let savedBudgetRaw = UserDefaults.standard.integer(forKey: Self.budgetDefaultsKey)
        self.contextBudget = TokenEstimator.ContextBudgetPreset(rawValue: savedBudgetRaw) ?? .claude200K

        let bundled = Bundle.main.url(forAuxiliaryExecutable: "switchboard-proxy")?.path
            ?? "/usr/local/bin/switchboard-proxy"
        let savedProxy = UserDefaults.standard.string(forKey: Self.proxyPathDefaultsKey)
        self.proxyBinaryPath = (savedProxy?.isEmpty == false ? savedProxy : nil) ?? bundled

        let home = FileManager.default.homeDirectoryForCurrentUser
        let storage = home.appendingPathComponent(".switchboard", isDirectory: true)
        let backups = BackupManager(storageRoot: storage)
        let registry = ClientConfigRegistry(homeDirectory: home)
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)
        self.backupManager = backups
        self.configStore = store
        self.profileManager = ProfileManager(storageRoot: storage, configStore: store)
        self.trafficStore = TrafficStore(storageRoot: storage)
        self.secretStore = InMemorySecretStore()

        if autoStart {
            let task = Task { [weak self] in
                guard let self else { return }
                await self.switchWorkspaceMode(.demo)
                self.startLiveTrafficPolling()
            }
            tasks.withLock { $0.workspaceSwitch = task }
        }
    }

    deinit {
        tasks.withLock {
            $0.polling?.cancel()
            $0.status?.cancel()
            $0.workspaceSwitch?.cancel()
        }
    }

    // MARK: - Computed Metrics

    public var discoveredClients: [MCPClientSnapshot] { snapshots.filter(\.exists) }
    public var malformedClients: [MCPClientSnapshot] { snapshots.filter { $0.parseError != nil } }
    public var allServers: [MCPServerConfig] { discoveredClients.flatMap(\.servers) }
    public var activeServers: [MCPServerConfig] { allServers.filter(\.enabled) }
    public var exposedSecrets: [SecretFinding] { secretFindings.filter { !$0.isKeychainReference } }
    public var migratableExposedSecrets: [SecretFinding] {
        exposedSecrets.filter { $0.location == .environmentVariable }
    }
    public var securedSecrets: [SecretFinding] { secretFindings.filter(\.isKeychainReference) }
    public var selectedServer: MCPServerConfig? { allServers.first { $0.id == selectedServerID } }
    public var selectedTrafficEvent: TrafficEvent? { trafficEvents.first { $0.id == selectedTrafficID } }
    public var isProxyBinaryValid: Bool { ExecutableResolver.isValidExecutable(atPath: proxyBinaryPath) }

    public var activeSecretStoreDescription: String {
        workspaceMode == .demo
            ? "In-Memory Vault (Demo Mode — real macOS Keychain untouched)"
            : "macOS Data Protection Keychain (WhenUnlockedThisDeviceOnly)"
    }

    /// Returns measured probe tokens only when the last probe succeeded; falls back to estimate otherwise.
    public func effectiveTokens(for server: MCPServerConfig) -> Int {
        if let probe = probeResults[server.id], probe.succeeded {
            return probe.totalSchemaTokens
        }
        return server.estimatedSchemaTokens
    }

    /// Looks up precomputed findings for a server without re-scanning inside SwiftUI `body`.
    public func findings(for server: MCPServerConfig) -> [SecretFinding] {
        secretFindings.filter { $0.client == server.client && $0.serverName == server.name }
    }

    public var totalActiveSchemaTokens: Int {
        var seen: [String: Int] = [:]
        for server in activeServers {
            let tokens = effectiveTokens(for: server)
            seen[server.name] = max(seen[server.name] ?? 0, tokens)
        }
        return seen.values.reduce(0, +)
    }

    public var deduplicatedTopServers: [(name: String, tokens: Int)] {
        var map: [String: Int] = [:]
        for server in activeServers {
            map[server.name] = max(map[server.name] ?? 0, effectiveTokens(for: server))
        }
        return map.map { (name: $0.key, tokens: $0.value) }.sorted { $0.tokens > $1.tokens }
    }

    public var contextUtilizationRatio: Double {
        guard contextBudget.rawValue > 0 else { return 0 }
        return min(1.0, Double(totalActiveSchemaTokens) / Double(contextBudget.rawValue))
    }

    public var filteredServers: [MCPServerConfig] {
        allServers.filter { server in
            if let client = selectedClientFilter, server.client != client { return false }
            guard !searchText.isEmpty else { return true }
            let query = searchText.lowercased()
            let matchesMeta = server.name.lowercased().contains(query) ||
                server.client.displayName.lowercased().contains(query) ||
                server.transport.summary.lowercased().contains(query) ||
                server.env.keys.contains { $0.lowercased().contains(query) }
            if matchesMeta { return true }
            if let probe = probeResults[server.id], probe.succeeded {
                return probe.tools.contains {
                    $0.name.lowercased().contains(query) || $0.description.lowercased().contains(query)
                }
            }
            return false
        }
    }

    public var filteredTrafficSummary: TrafficSummary {
        TrafficStore.summarize(filteredTraffic)
    }

    // MARK: - Workspace Lifecycle

    private struct WorkspaceBootstrap {
        let home: URL
        let storage: URL
        let secrets: any SecretStore
    }

    public func switchWorkspaceMode(_ mode: WorkspaceMode) async {
        workspaceGeneration &+= 1
        let gen = workspaceGeneration
        isLoading = true
        defer { if workspaceGeneration == gen { isLoading = false } }
        errorMessage = nil

        do {
            let nextServices: WorkspaceBootstrap
            switch mode {
            case .demo:
                let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                    ?? FileManager.default.temporaryDirectory
                let demoRoot = appSupport.appendingPathComponent("Switchboard/DemoWorkspace", isDirectory: true)
                let seeded = try await DemoWorkspaceSeeder.seed(at: demoRoot)
                nextServices = WorkspaceBootstrap(
                    home: seeded.homeDirectory,
                    storage: seeded.storageRoot,
                    secrets: seeded.secretStore
                )
            case .liveMac:
                let home = FileManager.default.homeDirectoryForCurrentUser
                let storage = home.appendingPathComponent(".switchboard", isDirectory: true)
                nextServices = WorkspaceBootstrap(home: home, storage: storage, secrets: KeychainSecretStore())
            }

            guard workspaceGeneration == gen else { return }
            workspaceMode = mode
            resetWorkspaceScopedUIState()
            configureServices(home: nextServices.home, storage: nextServices.storage, secrets: nextServices.secrets)
            await reloadAll()
            flashStatus("Switched to \(mode.displayName)")
        } catch {
            guard workspaceGeneration == gen else { return }
            errorMessage = "Failed to initialize \(mode.displayName): \(error.localizedDescription)"
            Self.logger.error("Workspace switch failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func resetWorkspaceScopedUIState() {
        selectedClientFilter = nil
        selectedServerID = nil
        selectedTrafficID = nil
        trafficServerFilter = "All"
        trafficErrorsOnly = false
        activeProfileID = nil
        probeResults = [:]
        probingServerIDs = []
        pendingProfilePreview = nil
        pendingSecretMigration = nil
        lastTrafficFileStamp = nil
    }

    private func configureServices(home: URL, storage: URL, secrets: any SecretStore) {
        let backups = BackupManager(storageRoot: storage)
        let registry = ClientConfigRegistry(homeDirectory: home)
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)
        self.backupManager = backups
        self.configStore = store
        self.profileManager = ProfileManager(storageRoot: storage, configStore: store)
        self.trafficStore = TrafficStore(storageRoot: storage)
        self.secretStore = secrets
    }

    public func reloadAll() async {
        let gen = workspaceGeneration
        let loadedSnapshots = await configStore.discoverAll()
        let loadedProfiles = await profileManager.loadProfiles()
        let loadedTraffic = await trafficStore.loadEvents(limit: 500)
        let loadedBackups = await backupManager.listBackups()
        let stamp = await trafficStore.fileStamp()
        guard workspaceGeneration == gen else { return }

        snapshots = loadedSnapshots
        secretFindings = SecretDetector.scan(snapshots: loadedSnapshots)
        profiles = loadedProfiles
        trafficEvents = loadedTraffic
        backups = loadedBackups
        lastTrafficFileStamp = stamp

        // Revalidate selections so stale IDs from previous workspaces or deletions never linger.
        if let currentID = selectedServerID, !allServers.contains(where: { $0.id == currentID }) {
            selectedServerID = filteredServers.first?.id ?? allServers.first?.id
        } else if selectedServerID == nil {
            selectedServerID = filteredServers.first?.id ?? allServers.first?.id
        }

        if let currentTraffic = selectedTrafficID, !trafficEvents.contains(where: { $0.id == currentTraffic }) {
            selectedTrafficID = filteredTraffic.first?.id ?? trafficEvents.first?.id
        } else if selectedTrafficID == nil {
            selectedTrafficID = filteredTraffic.first?.id ?? trafficEvents.first?.id
        }
    }

    public func rescanManually() async {
        isLoading = true
        defer { isLoading = false }
        await reloadAll()
        let count = discoveredClients.count
        let label = count == 1 ? "client" : "clients"
        flashStatus("Rescanned \(count) \(label) (\(allServers.count) servers)")
    }

    public func startLiveTrafficPolling() {
        let newTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { break }
                let gen = self.workspaceGeneration
                let stamp = await self.trafficStore.fileStamp()
                guard self.workspaceGeneration == gen, stamp != self.lastTrafficFileStamp else { continue }
                let latest = await self.trafficStore.loadEvents(limit: 500)
                guard self.workspaceGeneration == gen else { continue }
                self.lastTrafficFileStamp = stamp
                self.trafficEvents = latest
            }
        }
        tasks.withLock {
            $0.polling?.cancel()
            $0.polling = newTask
        }
    }

    public func dismissError() { errorMessage = nil }

    func flashStatus(_ message: String) {
        statusMessage = message
        let newTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled else { return }
            if self.statusMessage == message { self.statusMessage = nil }
        }
        tasks.withLock {
            $0.status?.cancel()
            $0.status = newTask
        }
    }
}

extension AppState {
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
