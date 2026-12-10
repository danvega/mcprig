import SwitchboardCore
import SwiftUI

struct ProfilesView: View {
    @Environment(AppState.self) private var appState
    @State private var editingProfile: ServerProfile?
    @State private var showingNewSheet = false
    @State private var confirmingDelete: ServerProfile?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Server Profiles")
                            .font(.title2.weight(.semibold))
                        Text(
                            "Switch active MCP servers across all clients in one click — without losing disabled configurations."
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        Task { await appState.chooseTeamBundleToImport() }
                    } label: {
                        Label("Import Bundle…", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        showingNewSheet = true
                    } label: {
                        Label("New Profile", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("profiles.new")
                }

                if appState.filteredProfiles.isEmpty {
                    ContentUnavailableView {
                        Label(
                            appState.searchText.isEmpty ? "No Profiles Yet" : "No Matching Profiles",
                            systemImage: "square.stack.3d.up"
                        )
                    } description: {
                        Text(
                            appState.searchText.isEmpty
                                ? "Create profiles like 'Spring Dev' or 'Writing' to slash unused tool-schema tokens."
                                : "No profiles matched '\(appState.searchText)'."
                        )
                    } actions: {
                        if !appState.searchText.isEmpty {
                            Button("Clear Search") { appState.searchText = "" }
                        } else {
                            Button("New Profile") { showingNewSheet = true }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 14)], spacing: 14) {
                        ForEach(appState.filteredProfiles) { profile in
                            profileCard(profile)
                                .contextMenu {
                                    Button("Preview Diff & Switch") {
                                        Task { await appState.previewProfile(profile) }
                                    }
                                    Button("Edit Profile…") {
                                        editingProfile = profile
                                    }
                                    Button("Export Secret-Free Team Bundle…") {
                                        Task { await appState.exportTeamBundle(for: profile) }
                                    }
                                    Divider()
                                    Button("Delete Profile", role: .destructive) {
                                        confirmingDelete = profile
                                    }
                                }
                        }
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("Profiles")
        .sheet(isPresented: $showingNewSheet) {
            ProfileEditorSheet(existing: nil)
                .environment(appState)
        }
        .sheet(item: $editingProfile) { profile in
            ProfileEditorSheet(existing: profile)
                .environment(appState)
        }
        .confirmationDialog(
            "Delete Server Profile?",
            isPresented: Binding(
                get: { confirmingDelete != nil },
                set: { if !$0 { confirmingDelete = nil } }
            ),
            presenting: confirmingDelete
        ) { profile in
            Button("Delete '\(profile.name)'", role: .destructive) {
                Task { await appState.deleteProfile(profile) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { profile in
            Text("Deleting '\(profile.name)' removes this saved preset. Your MCP client configs will not be changed.")
        }
    }

    private func profileCard(_ profile: ServerProfile) -> some View {
        let isActive = appState.activeProfileID == profile.id
        let estTokens = profile.enabledServerNames.reduce(0) { sum, name in
            let match = appState.allServers.first { $0.name == name }
            let val = match.map { appState.effectiveTokens(for: $0) } ?? TokenEstimator.defaultServerEstimate(name: name)
            return sum + val
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: profile.icon)
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(profile.name)
                            .font(.headline)
                        if isActive {
                            Text("ACTIVE")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.18), in: Capsule())
                                .foregroundStyle(.green)
                        }
                    }
                    Text("~\(TokenEstimator.formatCompact(estTokens)) context tokens • \(profile.enabledServerNames.count) servers")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if !profile.summary.isEmpty {
                Text(profile.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            FlowTagList(tags: profile.enabledServerNames.sorted())

            Divider()

            HStack {
                Button("Preview Diff & Switch") {
                    Task { await appState.previewProfile(profile) }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("profiles.preview.\(profile.name)")

                Button("Edit") {
                    editingProfile = profile
                }
                .controlSize(.small)
                .accessibilityIdentifier("profiles.edit.\(profile.name)")

                Spacer()

                Button(role: .destructive) {
                    confirmingDelete = profile
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help("Delete \(profile.name)")
                .accessibilityLabel("Delete \(profile.name)")
                .accessibilityIdentifier("profiles.delete.\(profile.name)")
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isActive ? Color.green.opacity(0.6) : Color.secondary.opacity(0.2), lineWidth: isActive ? 1.5 : 1)
        )
    }
}

private struct FlowTagList: View {
    let tags: [String]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tags, id: \.self) { tag in
                    Text(tag)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                }
            }
        }
    }
}

struct ProfileDiffSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    let preview: ProfileSwitchPreview

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Preview Switch: \(preview.profile.name)")
                        .font(.title3.weight(.semibold))
                    Text(
                        "Timestamped backups will be created automatically before any file is written. " +
                        "Secrets are redacted below."
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                tokenDeltaBadge
            }

            if preview.hasBlockingParseErrors {
                Label(
                    "One or more target clients have malformed JSON. Fix or restore them before applying this profile.",
                    systemImage: "exclamationmark.octagon.fill"
                )
                .font(.caption)
                .foregroundStyle(.red)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(preview.changes) { change in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Label(change.client.displayName, systemImage: change.client.sfSymbol)
                                    .font(.callout.weight(.semibold))
                                Spacer()
                                if change.parseError != nil {
                                    Text("Syntax Error")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.red)
                                } else if !change.hasChanges {
                                    Text("No changes")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("\(change.enabledCountBefore) → \(change.enabledCountAfter) active servers")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Text(change.configPath)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)

                            if let err = change.parseError {
                                Text(err)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.red)
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            } else {
                                DiffLinesBox(lines: change.diffLines)
                            }
                        }
                    }
                }
            }

            Divider()

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Apply Profile with Backup") {
                    Task {
                        await appState.applyProfile(preview.profile)
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(preview.hasBlockingParseErrors)
                .accessibilityIdentifier("profileDiff.apply")
            }
        }
        .padding(20)
        .frame(width: 720, height: 540)
    }

    private var tokenDeltaBadge: some View {
        let delta = preview.tokenDelta
        let label = delta <= 0
            ? "Saves \(TokenEstimator.formatCompact(abs(delta))) tokens"
            : "+\(TokenEstimator.formatCompact(delta)) tokens"
        return Text(label)
            .font(.callout.monospacedDigit().weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                (delta <= 0 ? Color.green : Color.orange).opacity(0.16),
                in: Capsule()
            )
            .foregroundStyle(delta <= 0 ? Color.green : Color.orange)
    }
}

private struct ProfileEditorSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    let existing: ServerProfile?
    @State private var name: String = ""
    @State private var summary: String = ""
    @State private var icon: String = "square.stack.3d.up"
    @State private var selectedServers: Set<String> = []
    @State private var targetClients: Set<MCPClientKind> = Set(MCPClientKind.allCases)

    private static let iconChoices = [
        "square.stack.3d.up", "cup.and.saucer", "video.badge.waveform",
        "gauge.with.dots.needle.33percent", "terminal", "hammer", "sparkles", "square.grid.2x2",
    ]

    var body: some View {
        let uniqueServerNames = Array(Set(appState.allServers.map(\.name)).union(selectedServers)).sorted()

        VStack(alignment: .leading, spacing: 14) {
            Text(existing == nil ? "Create Server Profile" : "Edit Server Profile")
                .font(.title3.weight(.semibold))

            TextField("Profile Name (e.g., Spring Dev, Writing)", text: $name)
                .textFieldStyle(.roundedBorder)

            TextField("Short Description", text: $summary)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 8) {
                Text("Icon")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(Self.iconChoices, id: \.self) { symbol in
                    Button {
                        icon = symbol
                    } label: {
                        Image(systemName: symbol)
                            .frame(width: 26, height: 26)
                            .background(
                                icon == symbol ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.1),
                                in: RoundedRectangle(cornerRadius: 6)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Icon \(symbol)")
                }
            }

            Text("Enabled Servers")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            List(uniqueServerNames, id: \.self) { serverName in
                Toggle(serverName, isOn: Binding(
                    get: { selectedServers.contains(serverName) },
                    set: { isOn in
                        if isOn { selectedServers.insert(serverName) } else { selectedServers.remove(serverName) }
                    }
                ))
                .font(.callout.monospaced())
            }
            .frame(height: 190)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(existing == nil ? "Create Profile" : "Save Changes") {
                    let profile = ServerProfile(
                        id: existing?.id ?? UUID(),
                        name: name.trimmingCharacters(in: .whitespaces),
                        icon: icon,
                        summary: summary,
                        enabledServerNames: selectedServers,
                        targetClients: targetClients
                    )
                    Task {
                        await appState.saveProfile(profile, isNew: existing == nil)
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            if let existing {
                name = existing.name
                summary = existing.summary
                icon = existing.icon
                selectedServers = existing.enabledServerNames
                targetClients = existing.targetClients
            }
        }
    }
}
