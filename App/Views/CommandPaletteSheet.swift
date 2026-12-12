import MCPRigCore
import SwiftUI

struct CommandPaletteSheet: View {
    private struct PaletteCommand: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let category: String
        let symbol: String
        let run: () -> Void
    }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var searchFocused: Bool

    var body: some View {
        let matches = filteredCommands
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField("Type a command, profile, or server name…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .onSubmit { executeSelected(from: matches) }
                    .accessibilityIdentifier("commandPalette.input")
                Text("⌘K")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
            }
            .padding(14)

            Divider()

            if matches.isEmpty {
                ContentUnavailableView(
                    "No Matching Commands",
                    systemImage: "command",
                    description: Text("Try searching for a server, profile, or action like 'Rescan' or 'Migrate'.")
                )
                .frame(height: 260)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(matches.enumerated()), id: \.element.id) { idx, item in
                                commandRow(item, isSelected: idx == selectedIndex) {
                                    execute(item)
                                }
                                .id(idx)
                            }
                        }
                        .padding(8)
                    }
                    .frame(height: 300)
                    .onChange(of: selectedIndex) { _, next in
                        proxy.scrollTo(next, anchor: .center)
                    }
                }
            }

            Divider()

            HStack {
                Text("↑↓ Navigate  •  ↵ Run  •  Esc Close")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .frame(width: 560)
        .onAppear {
            searchFocused = true
            selectedIndex = 0
        }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onKeyPress(.upArrow) {
            if selectedIndex > 0 { selectedIndex -= 1 }
            return .handled
        }
        .onKeyPress(.downArrow) {
            if selectedIndex + 1 < matches.count { selectedIndex += 1 }
            return .handled
        }
    }

    private func commandRow(
        _ item: PaletteCommand,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: item.symbol)
                    .frame(width: 20)
                    .foregroundStyle(isSelected ? Color.white : Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(isSelected ? .white : .primary)
                    Text(item.subtitle)
                        .font(.caption2)
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(item.category)
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        isSelected ? Color.white.opacity(0.2) : Color.secondary.opacity(0.14),
                        in: Capsule()
                    )
                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                isSelected ? Color.accentColor : Color.clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("commandPalette.row.\(item.id)")
    }

    private var filteredCommands: [PaletteCommand] {
        let all = buildActionCommands() + buildProfileAndNavCommands() + buildServerCommands() + buildHelpCommands()
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return all }
        return all.filter {
            $0.title.lowercased().contains(needle) ||
            $0.subtitle.lowercased().contains(needle) ||
            $0.category.lowercased().contains(needle)
        }
    }

    private func buildActionCommands() -> [PaletteCommand] {
        var list: [PaletteCommand] = [
            PaletteCommand(
                id: "act.newServer",
                title: "Add New MCP Server…",
                subtitle: "Create a custom server or choose from popular presets (⌘N)",
                category: "Action",
                symbol: "plus.circle"
            ) {
                appState.selectedSection = .servers
                appState.showingNewServerSheet = true
            },
            PaletteCommand(
                id: "act.rescan",
                title: "Rescan All MCP Configs",
                subtitle: "Reload all \(MCPClientKind.allCases.count) supported clients and run MCP Rig Doctor (⌘R)",
                category: "Action",
                symbol: "arrow.clockwise"
            ) {
                Task { await appState.rescanManually() }
            },
            PaletteCommand(
                id: "act.toggleHideDemo",
                title: appState.hideDemoWorkspace ? "Show Demo Workspace in Toolbar" : "Hide Demo Workspace from Toolbar",
                subtitle: appState.hideDemoWorkspace
                    ? "Restore Demo / Live switcher for safe testing or recordings"
                    : "Remove Demo switcher and always launch in Live Mac",
                category: "Workspace",
                symbol: appState.hideDemoWorkspace ? "eye" : "eye.slash"
            ) {
                appState.hideDemoWorkspace.toggle()
            },
            PaletteCommand(
                id: "act.copyBuiltInMCP",
                title: "Copy Built-in MCP Rig Server Config",
                subtitle: "JSON snippet to query MCP Rig from Claude Code / Cursor",
                category: "MCP",
                symbol: "doc.on.doc"
            ) {
                appState.copyBuiltInMCPServerConfig()
            },
        ]

        if !appState.hideDemoWorkspace {
            list.append(
                PaletteCommand(
                    id: "act.toggleMode",
                    title: appState.workspaceMode == .demo ? "Switch to Live Mac Scan" : "Switch to Demo Workspace",
                    subtitle: appState.workspaceMode == .demo
                        ? "Scan real MCP client files and macOS Keychain (⇧⌘M)"
                        : "Switch back to isolated sample configs (⇧⌘M)",
                    category: "Workspace",
                    symbol: "laptopcomputer"
                ) {
                    let next: WorkspaceMode = appState.workspaceMode == .demo ? .liveMac : .demo
                    appState.requestWorkspaceModeSwitch(next)
                }
            )
        }

        if !appState.migratableExposedSecrets.isEmpty {
            list.append(
                PaletteCommand(
                    id: "act.migrateSecrets",
                    title: "Preview Secret Migration (\(appState.migratableExposedSecrets.count))",
                    subtitle: "Move exposed plaintext env tokens into macOS Keychain",
                    category: "Security",
                    symbol: "key.fill"
                ) {
                    Task { await appState.previewSecretMigration(for: appState.exposedSecrets) }
                }
            )
        }
        return list
    }

    private func buildProfileAndNavCommands() -> [PaletteCommand] {
        var list: [PaletteCommand] = []
        for profile in appState.profiles {
            list.append(
                PaletteCommand(
                    id: "prof.\(profile.id.uuidString)",
                    title: "Preview Profile: \(profile.name)",
                    subtitle: "\(profile.enabledServerNames.count) servers • \(profile.summary)",
                    category: "Profile",
                    symbol: profile.icon
                ) {
                    Task { await appState.previewProfile(profile) }
                }
            )
        }
        for section in SidebarSection.allCases {
            list.append(
                PaletteCommand(
                    id: "nav.\(section.rawValue)",
                    title: "Go to \(section.title)",
                    subtitle: "Switch main navigation section",
                    category: "Navigate",
                    symbol: section.sfSymbol
                ) {
                    appState.selectedSection = section
                }
            )
        }
        return list
    }

    private func buildServerCommands() -> [PaletteCommand] {
        appState.allServers.map { server in
            PaletteCommand(
                id: "srv.\(server.id)",
                title: server.name,
                subtitle: "\(server.client.displayName) • \(server.transport.displayKind.uppercased())",
                category: "Server",
                symbol: "server.rack"
            ) {
                appState.selectedClientFilter = nil
                appState.selectedServerID = server.id
                appState.selectedSection = .servers
            }
        }
    }

    private func buildHelpCommands() -> [PaletteCommand] {
        [
            PaletteCommand(
                id: "help.docs",
                title: "Open MCP Rig Documentation",
                subtitle: "Read guides for Secrets Vault, Playground, Profiles & Troubleshooting",
                category: "Help",
                symbol: "book"
            ) {
                if let url = SupportLinks.documentationURL { openURL(url) }
            },
            PaletteCommand(
                id: "help.bug",
                title: "Report a Bug on GitHub…",
                subtitle: "Opens Bug Report form pre-filled with your app & macOS version",
                category: "Help",
                symbol: "ladybug"
            ) {
                if let url = SupportLinks.currentBugReportURL() { openURL(url) }
            },
            PaletteCommand(
                id: "help.feature",
                title: "Request a Feature on GitHub…",
                subtitle: "Suggest a new feature, client adapter, or catalog server",
                category: "Help",
                symbol: "sparkles"
            ) {
                if let url = SupportLinks.featureRequestURL { openURL(url) }
            },
            PaletteCommand(
                id: "help.discussions",
                title: "Ask a Question / Give Feedback (Discussions)",
                subtitle: "Open GitHub Discussions for Q&A, ideas, and feedback",
                category: "Help",
                symbol: "bubble.left.and.bubble.right"
            ) {
                if let url = SupportLinks.discussionsURL { openURL(url) }
            },
        ]
    }

    private func executeSelected(from matches: [PaletteCommand]) {
        guard selectedIndex >= 0 && selectedIndex < matches.count else { return }
        execute(matches[selectedIndex])
    }

    private func execute(_ command: PaletteCommand) {
        dismiss()
        Task { @MainActor in
            await Task.yield()
            command.run()
        }
    }
}
