import Foundation
import MCPRigCore
import Observation

public enum DiscoverSourceFilter: String, CaseIterable, Identifiable {
    case all
    case curated
    case officialRegistry

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "All"
        case .curated: "Verified"
        case .officialRegistry: "Registry"
        }
    }
}

@MainActor
@Observable
public final class DiscoverState {
    public var selectedCategory: DiscoverCategory = .all
    public var sourceFilter: DiscoverSourceFilter = .all
    public var registryResults: [DiscoverServerItem] = []
    public var isSearchingRegistry: Bool = false
    public var registryError: String?
    public var hasLoadedRegistry: Bool = false
    public var lastRegistryQuery: String = ""
    public var installingItem: DiscoverServerItem?

    private let client = MCPRegistryClient()
    private var searchTask: Task<Void, Never>?

    public init() {}

    /// Debounces live searches against `registry.modelcontextprotocol.io` as the user types.
    public func scheduleRegistrySearch(query: String, debounceNanoseconds: UInt64 = 350_000_000) {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty && sourceFilter != .officialRegistry && !hasLoadedRegistry {
            return
        }
        if trimmed == lastRegistryQuery && hasLoadedRegistry && registryError == nil {
            return
        }

        searchTask = Task { [weak self] in
            if debounceNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: debounceNanoseconds)
            }
            guard !Task.isCancelled else { return }
            await self?.performRegistrySearch(query: trimmed)
        }
    }

    /// Triggers an immediate live query against the official MCP Registry.
    public func searchRegistryNow(query: String) {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        searchTask = Task { [weak self] in
            await self?.performRegistrySearch(query: trimmed)
        }
    }

    private func performRegistrySearch(query: String) async {
        isSearchingRegistry = true
        registryError = nil
        do {
            let items = try await client.searchServers(query: query, limit: 30)
            guard !Task.isCancelled else { return }
            registryResults = items
            lastRegistryQuery = query
            hasLoadedRegistry = true
            isSearchingRegistry = false
        } catch {
            guard !Task.isCancelled else { return }
            registryError = error.localizedDescription
            isSearchingRegistry = false
        }
    }
}
