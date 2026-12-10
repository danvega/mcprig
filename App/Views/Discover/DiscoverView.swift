import MCPRigCore
import SwiftUI

struct DiscoverView: View {
    @Environment(AppState.self) private var appState

    private let columns = [
        GridItem(.adaptive(minimum: 340, maximum: 520), spacing: 12),
    ]

    private var searchQuery: String {
        appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredCurated: [DiscoverServerItem] {
        guard appState.discover.sourceFilter != .officialRegistry else { return [] }
        return filterItems(appState.curatedDiscoverItems)
    }

    private var filteredRegistry: [DiscoverServerItem] {
        guard appState.discover.sourceFilter != .curated else { return [] }
        let curatedNames = Set(appState.curatedDiscoverItems.map { $0.serverName.lowercased() })
        let items = appState.discover.registryResults.filter { item in
            appState.discover.sourceFilter == .officialRegistry
                || !curatedNames.contains(item.serverName.lowercased())
        }
        return filterItems(items)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                filterControlsSection
                curatedSection
                registrySection
            }
            .padding(20)
        }
        .navigationTitle("Discover")
        .onChange(of: appState.searchText) { _, newValue in
            appState.discover.scheduleRegistrySearch(query: newValue)
        }
        .onChange(of: appState.discover.sourceFilter) { _, newFilter in
            if newFilter == .officialRegistry && !appState.discover.hasLoadedRegistry {
                appState.discover.searchRegistryNow(query: searchQuery)
            }
        }
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Discover MCP Servers")
                    .font(.title2.weight(.semibold))
                Text(
                    "Browse verified developer servers or search the official MCP Registry, "
                        + "test in Playground, and install securely with macOS Keychain."
                )
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Picker("Source", selection: Binding(
                get: { appState.discover.sourceFilter },
                set: { appState.discover.sourceFilter = $0 }
            )) {
                ForEach(DiscoverSourceFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 210)

            Button {
                appState.discover.searchRegistryNow(query: searchQuery)
            } label: {
                if appState.discover.isSearchingRegistry {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Searching…")
                    }
                } else {
                    Label(
                        appState.discover.hasLoadedRegistry ? "Refresh Registry" : "Browse Registry",
                        systemImage: "globe"
                    )
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(appState.discover.isSearchingRegistry)
            .accessibilityIdentifier("discover.browseRegistry")
        }
    }

    private var filterControlsSection: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(DiscoverCategory.allCases) { category in
                    categoryPill(category)
                }
            }
        }
    }

    private func categoryPill(_ category: DiscoverCategory) -> some View {
        let isSelected = appState.discover.selectedCategory == category
        return Button {
            appState.discover.selectedCategory = category
        } label: {
            HStack(spacing: 5) {
                Image(systemName: category.sfSymbol)
                    .font(.caption2)
                Text(category.title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                isSelected ? Color.accentColor : Color.secondary.opacity(0.12),
                in: Capsule()
            )
            .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var curatedSection: some View {
        if appState.discover.sourceFilter != .officialRegistry {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("Verified Curated Catalog", systemImage: "checkmark.seal.fill")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("\(filteredCurated.count)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Offline-ready · Verified commands & Keychain fields")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if filteredCurated.isEmpty {
                    emptyCuratedCard
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(filteredCurated) { item in
                            DiscoverServerCard(
                                item: item,
                                installedClients: appState.installedClients(for: item),
                                onTryInPlayground: { appState.tryDiscoveredInPlayground(item) },
                                onInstall: { appState.discover.installingItem = item }
                            )
                        }
                    }
                }
            }
        }
    }

    private var emptyCuratedCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            Text("No curated servers matched '\(searchQuery)'. Check Official MCP Registry results below.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            if !appState.discover.isSearchingRegistry {
                Button("Search Official Registry") {
                    appState.discover.searchRegistryNow(query: searchQuery)
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder
    private var registrySection: some View {
        if appState.discover.sourceFilter != .curated {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("Official MCP Registry", systemImage: "globe")
                        .font(.headline)
                    if appState.discover.hasLoadedRegistry {
                        Text("\(filteredRegistry.count)")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(.quaternary, in: Capsule())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("Live from registry.modelcontextprotocol.io")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                registryBody
            }
        }
    }

    @ViewBuilder
    private var registryBody: some View {
        if let err = appState.discover.registryError {
            HStack(spacing: 10) {
                Image(systemName: "wifi.exclamationmark")
                    .foregroundStyle(.orange)
                Text(err)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Retry") {
                    appState.discover.searchRegistryNow(query: searchQuery)
                }
                .controlSize(.small)
            }
            .padding(14)
            .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        } else if appState.discover.isSearchingRegistry && filteredRegistry.isEmpty {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Querying official MCP Registry…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
        } else if !appState.discover.hasLoadedRegistry {
            HStack(spacing: 12) {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Search thousands of community & vendor MCP servers")
                        .font(.callout.weight(.medium))
                    Text("Type in the search bar above or click Browse Official Registry to load live results.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Browse Official Registry") {
                    appState.discover.searchRegistryNow(query: searchQuery)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(14)
            .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.blue.opacity(0.22), lineWidth: 1)
            )
        } else if filteredRegistry.isEmpty {
            Text("No additional Official Registry servers matched your current filter.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        } else {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(filteredRegistry) { item in
                    DiscoverServerCard(
                        item: item,
                        installedClients: appState.installedClients(for: item),
                        onTryInPlayground: { appState.tryDiscoveredInPlayground(item) },
                        onInstall: { appState.discover.installingItem = item }
                    )
                }
            }
        }
    }

    private func filterItems(_ items: [DiscoverServerItem]) -> [DiscoverServerItem] {
        let query = searchQuery.lowercased()
        let selectedCategory = appState.discover.selectedCategory
        return items.filter { item in
            let matchesCategory = selectedCategory == .all || item.category == selectedCategory
            guard matchesCategory else { return false }
            guard !query.isEmpty else { return true }
            return item.displayName.lowercased().contains(query)
                || item.serverName.lowercased().contains(query)
                || item.publisher.lowercased().contains(query)
                || item.summary.lowercased().contains(query)
                || item.tags.contains { $0.lowercased().contains(query) }
        }
    }
}
