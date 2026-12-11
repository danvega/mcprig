import AppKit
import Foundation
import MCPRigCore
import Observation
import OSLog

@MainActor
@Observable
public final class AppState {
    static let logger = Logger(subsystem: "dev.danvega.mcprig", category: "AppState")
    private static let budgetDefaultsKey = "mcprig.contextBudget"
    private static let proxyPathDefaultsKey = "mcprig.proxyBinaryPath"
    private static let onboardingDismissedKey = "mcprig.onboardingDismissed"
    private static let hideDemoDefaultsKey = "mcprig.hideDemoWorkspace"
    private static let appearanceDefaultsKey = "mcprig.appearanceMode"
    private static let codeFontSizeDefaultsKey = "mcprig.codeFontSize"

    // Navigation & Filters
    public var selectedSection: SidebarSection = .overview
    public var selectedClientFilter: MCPClientKind?
    public var selectedServerID: String?
    public var selectedTrafficID: UUID?
    public var searchText: String = ""
    public var trafficErrorsOnly: Bool = false
    public var trafficServerFilter: String = "All"

    // Settings & Mode (non-secret UI preferences persisted to UserDefaults)
    public var workspaceMode: WorkspaceMode = .liveMac
    public var hideDemoWorkspace: Bool {
        didSet {
            UserDefaults.standard.set(hideDemoWorkspace, forKey: Self.hideDemoDefaultsKey)
            if hideDemoWorkspace && workspaceMode == .demo {
                requestWorkspaceModeSwitch(.liveMac)
            }
        }
    }
    public var onboardingDismissed: Bool {
        didSet { UserDefaults.standard.set(onboardingDismissed, forKey: Self.onboardingDismissedKey) }
    }
    public var contextBudget: TokenEstimator.ContextBudgetPreset {
        didSet { UserDefaults.standard.set(contextBudget.rawValue, forKey: Self.budgetDefaultsKey) }
    }
    public var proxyBinaryPath: String {
        didSet { UserDefaults.standard.set(proxyBinaryPath, forKey: Self.proxyPathDefaultsKey) }
    }
    public var appearanceMode: AppAppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: Self.appearanceDefaultsKey)
            applySystemAppearance()
        }
    }
    public var codeFontSize: Double {
        didSet { UserDefaults.standard.set(codeFontSize, forKey: Self.codeFontSizeDefaultsKey) }
    }

    // Domain State
    public var snapshots: [MCPClientSnapshot] = []
    public var profiles: [ServerProfile] = []
    public var activeProfileID: UUID?
    public var secretFindings: [SecretFinding] = []
    public var trafficEvents: [TrafficEvent] = []
    public var backups: [ConfigBackup] = []
    public var toolPolicies = ToolPolicyDocument()
    public var runningProcesses: [RunningMCPProcess] = []
    public var probeResults: [String: ServerProbeResult] = [:]
    public var probingServerIDs: Set<String> = []
    public var doctorReport = DoctorReport(
        score: 100,
        grade: "A+",
        findings: [],
        clientsAudited: 0,
        serversAudited: 0
    )
    /// Cached snapshot-only redactor for SwiftUI `body` rendering (never triggers Keychain IPC on redraw).
    public private(set) var displayRedactor = SecretRedactor()

    // UI Feedback & Sheets
    public let inspector = InspectorState()
    public let discover = DiscoverState()
    public var pendingProfilePreview: ProfileSwitchPreview?
    public var pendingSecretMigration: SecretMigrationPreview?
    public var showingNewServerSheet: Bool = false
    public var prefillNewServer: MCPServerConfig?
    public var showingCommandPalette: Bool = false
    public var editingServer: MCPServerConfig?
    public var copyingServer: MCPServerConfig?
    public var inspectingClientSnapshot: MCPClientSnapshot?
    public var inspectingQuarantineAlert: QuarantinedToolAlert?
    public var pendingImportBundle: TeamProfileBundle?
    public var statusMessage: String?
    public var errorMessage: String?
    public var isLoading: Bool = false
    public var showingLaunchSplash: Bool = true

    // Backing Services
    var configStore: ConfigDocumentStore
    var backupManager: BackupManager
    var profileManager: ProfileManager
    var trafficStore: TrafficStore
    var toolPolicyStore: ToolPolicyStore
    var secretStore: any SecretStore
    let prober = MCPServerProber(timeoutSeconds: 8.0)
    let processWatchdog = ProcessWatchdogService()

    private struct StoredTasks {
        var polling: Task<Void, Never>?
        var status: Task<Void, Never>?
        var workspaceSwitch: Task<Void, Never>?
    }

    var workspaceGeneration: UInt64 = 0
    var lastTrafficFileStamp: String?
    private let tasks = OSAllocatedUnfairLock(initialState: StoredTasks())

    public var bundledProxyBinaryPath: String {
        Bundle.main.url(forAuxiliaryExecutable: "mcprig-proxy")?.path
            ?? "/usr/local/bin/mcprig-proxy"
    }

    public init(autoStart: Bool = true) {
        let hideDemo = UserDefaults.standard.bool(forKey: Self.hideDemoDefaultsKey)
        self.hideDemoWorkspace = hideDemo
        self.workspaceMode = .liveMac
        self.onboardingDismissed = UserDefaults.standard.bool(forKey: Self.onboardingDismissedKey)
        let savedBudgetRaw = UserDefaults.standard.integer(forKey: Self.budgetDefaultsKey)
        self.contextBudget = TokenEstimator.ContextBudgetPreset(rawValue: savedBudgetRaw) ?? .claude200K

        let bundled = Bundle.main.url(forAuxiliaryExecutable: "mcprig-proxy")?.path
            ?? "/usr/local/bin/mcprig-proxy"
        let savedProxy = UserDefaults.standard.string(forKey: Self.proxyPathDefaultsKey)
        self.proxyBinaryPath = (savedProxy?.isEmpty == false ? savedProxy : nil) ?? bundled
        let savedAppearance = UserDefaults.standard.string(forKey: Self.appearanceDefaultsKey)
        self.appearanceMode = savedAppearance.flatMap(AppAppearanceMode.init(rawValue:)) ?? .system
        let savedFontSize = UserDefaults.standard.double(forKey: Self.codeFontSizeDefaultsKey)
        self.codeFontSize = savedFontSize > 0 ? min(max(savedFontSize, 10), 24) : 12

        let home = FileManager.default.homeDirectoryForCurrentUser
        let storage = home.appendingPathComponent(".mcprig", isDirectory: true)
        let legacyStorage = home.appendingPathComponent(".switchboard", isDirectory: true)
        if !FileManager.default.fileExists(atPath: storage.path),
           FileManager.default.fileExists(atPath: legacyStorage.path) {
            try? FileManager.default.copyItem(at: legacyStorage, to: storage)
        }
        let backups = BackupManager(storageRoot: storage)
        let registry = ClientConfigRegistry(homeDirectory: home)
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)
        self.backupManager = backups
        self.configStore = store
        self.profileManager = ProfileManager(storageRoot: storage, configStore: store)
        self.trafficStore = TrafficStore(storageRoot: storage)
        self.toolPolicyStore = ToolPolicyStore(storageRoot: storage)
        self.secretStore = InMemorySecretStore()

        if autoStart {
            applySystemAppearance()
            let task = Task { [weak self] in
                guard let self else { return }
                await self.switchWorkspaceMode(.liveMac, announce: false)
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

// MARK: - Workspace Lifecycle

extension AppState {
    private struct WorkspaceBootstrap {
        let home: URL
        let storage: URL
        let secrets: any SecretStore
    }

    public func requestWorkspaceModeSwitch(_ mode: WorkspaceMode) {
        let previousMode = workspaceMode
        workspaceMode = mode
        workspaceGeneration &+= 1
        let gen = workspaceGeneration
        isLoading = true
        errorMessage = nil

        let task = Task { [weak self] in
            guard let self else { return }
            await self.performWorkspaceSwitch(to: mode, previousMode: previousMode, generation: gen)
        }
        tasks.withLock {
            $0.workspaceSwitch?.cancel()
            $0.workspaceSwitch = task
        }
    }

    public func switchWorkspaceMode(_ mode: WorkspaceMode, announce: Bool = true) async {
        let previousMode = workspaceMode
        workspaceMode = mode
        workspaceGeneration &+= 1
        let gen = workspaceGeneration
        isLoading = true
        errorMessage = nil
        await performWorkspaceSwitch(to: mode, previousMode: previousMode, generation: gen, announce: announce)
    }

    private func performWorkspaceSwitch(
        to mode: WorkspaceMode,
        previousMode: WorkspaceMode,
        generation gen: UInt64,
        announce: Bool = true
    ) async {
        defer { if workspaceGeneration == gen { isLoading = false } }

        do {
            let nextServices: WorkspaceBootstrap
            switch mode {
            case .demo:
                let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                    ?? FileManager.default.temporaryDirectory
                let demoRoot = appSupport.appendingPathComponent("MCP Rig/DemoWorkspace", isDirectory: true)
                let seeded = try await DemoWorkspaceSeeder.seed(at: demoRoot)
                nextServices = WorkspaceBootstrap(
                    home: seeded.homeDirectory,
                    storage: seeded.storageRoot,
                    secrets: seeded.secretStore
                )
            case .liveMac:
                let home = FileManager.default.homeDirectoryForCurrentUser
                let storage = home.appendingPathComponent(".mcprig", isDirectory: true)
                nextServices = WorkspaceBootstrap(home: home, storage: storage, secrets: KeychainSecretStore())
            }

            guard workspaceGeneration == gen, !Task.isCancelled else { return }
            configureServices(home: nextServices.home, storage: nextServices.storage, secrets: nextServices.secrets)
            await inspector.configure(storageRoot: nextServices.storage)
            await reloadAll(resetWorkspaceUI: true)
            guard workspaceGeneration == gen, !Task.isCancelled else { return }
            if announce {
                flashStatus("Switched to \(mode.displayName)")
            }
        } catch {
            guard workspaceGeneration == gen else { return }
            workspaceMode = previousMode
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
        self.toolPolicyStore = ToolPolicyStore(storageRoot: storage)
        self.secretStore = secrets
    }

    public func reloadAll(resetWorkspaceUI: Bool = false) async {
        let gen = workspaceGeneration
        let loadedSnapshots = await configStore.discoverAll()
        let loadedProfiles = await profileManager.loadProfiles()
        let loadedTraffic = await trafficStore.loadEvents(limit: 500)
        let loadedBackups = await backupManager.listBackups()
        let loadedPolicies = await toolPolicyStore.loadDocument()
        let stamp = await trafficStore.fileStamp()
        guard workspaceGeneration == gen else { return }

        if resetWorkspaceUI {
            resetWorkspaceScopedUIState()
        }
        snapshots = loadedSnapshots
        secretFindings = SecretDetector.scan(snapshots: loadedSnapshots)
        displayRedactor = SecretRedactor(
            knownSecrets: SecretDetector.extractPlaintextSecretValues(from: loadedSnapshots)
        )
        profiles = loadedProfiles
        trafficEvents = loadedTraffic
        backups = loadedBackups
        toolPolicies = loadedPolicies
        lastTrafficFileStamp = stamp
        doctorReport = MCPDoctorService().diagnose(
            snapshots: loadedSnapshots,
            secretStore: secretStore,
            proxyBinaryPath: proxyBinaryPath,
            contextBudget: contextBudget.rawValue,
            skipExecutableChecks: workspaceMode == .demo,
            skipKeychainVerification: workspaceMode == .liveMac
        )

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
}
