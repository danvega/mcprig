import MCPRigCore
import SwiftUI

struct BackupsView: View {
    private enum PreviewMode: String, CaseIterable, Identifiable {
        case diffVsCurrent = "Diff vs Current"
        case snapshot = "Snapshot"
        var id: String { rawValue }
    }

    @Environment(AppState.self) private var appState
    @State private var selectedBackupID: UUID?
    @State private var previewMode: PreviewMode = .diffVsCurrent
    @State private var revealRawSecrets = false
    @State private var previewContent: String = ""
    @State private var diffLines: [ConfigDiffLine] = []
    @State private var confirmingRestore: ConfigBackup?

    var body: some View {
        HorizontalSplitPane(
            idealLeadingWidth: 400,
            minLeadingWidth: 340,
            minTrailingWidth: 440
        ) {
            backupList
        } trailing: {
            backupPreview
        }
        .onChange(of: appState.backups, initial: true) { _, newList in
            if let current = selectedBackupID, !newList.contains(where: { $0.id == current }) {
                selectedBackupID = newList.first?.id
            } else if selectedBackupID == nil {
                selectedBackupID = newList.first?.id
            }
        }
        .onChange(of: selectedBackupID) { _, _ in
            revealRawSecrets = false
        }
        .task(id: "\(selectedBackupID?.uuidString ?? "none")-\(revealRawSecrets)") {
            guard let backup = appState.backups.first(where: { $0.id == selectedBackupID }) else {
                previewContent = ""
                diffLines = []
                return
            }
            let loadedContent = await appState.loadBackupPreview(backup, revealRaw: revealRawSecrets)
            let loadedDiff = await appState.loadBackupDiffVsCurrent(backup)
            guard !Task.isCancelled else { return }
            previewContent = loadedContent
            diffLines = loadedDiff
        }
        .confirmationDialog(
            "Restore Configuration Backup?",
            isPresented: Binding(
                get: { confirmingRestore != nil },
                set: { if !$0 { confirmingRestore = nil } }
            ),
            presenting: confirmingRestore
        ) { backup in
            Button("Restore \(backup.client.displayName)", role: .destructive) {
                Task { await appState.restoreBackup(backup) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { backup in
            Text("MCP Rig will snapshot your current config first, then atomically restore '\(backup.reason)'.")
        }
    }

    @ViewBuilder
    private var backupList: some View {
        let items = appState.filteredBackups
        if items.isEmpty {
            ContentUnavailableView {
                Label(
                    appState.searchText.isEmpty ? "No Backups Created Yet" : "No Matching Backups",
                    systemImage: "clock.arrow.circlepath"
                )
            } description: {
                Text(
                    appState.searchText.isEmpty
                        ? "Every time you toggle a server, switch profiles, or migrate a secret, " +
                          "MCP Rig snapshots the previous config here."
                        : "No backup snapshots matched '\(appState.searchText)'."
                )
            } actions: {
                if !appState.searchText.isEmpty {
                    Button("Clear Search") { appState.searchText = "" }
                }
            }
        } else {
            List(items, selection: $selectedBackupID) { backup in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Label(backup.client.displayName, systemImage: backup.client.sfSymbol)
                            .font(.callout.weight(.semibold))
                        Spacer()
                        Text(backup.createdAt, format: .dateTime.month().day().hour().minute())
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text(backup.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(backup.byteCount), countStyle: .file))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 3)
                .tag(backup.id)
                .contextMenu {
                    Button("Restore Snapshot") {
                        confirmingRestore = backup
                    }
                    Button("Reveal Backup in Finder") {
                        appState.revealInFinder(URL(fileURLWithPath: backup.backupPath))
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    @ViewBuilder
    private var backupPreview: some View {
        if let backup = appState.backups.first(where: { $0.id == selectedBackupID }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(backup.client.displayName)
                            .font(.headline)
                        Text(backup.originalPath)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Picker("View", selection: $previewMode) {
                        ForEach(PreviewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                    .accessibilityLabel("Backup preview mode")

                    Button {
                        appState.revealInFinder(URL(fileURLWithPath: backup.backupPath))
                    } label: {
                        Image(systemName: "folder")
                    }
                    .help("Reveal backup file in Finder")
                    .accessibilityLabel("Reveal backup file in Finder")
                    .accessibilityIdentifier("backups.revealInFinder")

                    Button("Restore Snapshot") {
                        confirmingRestore = backup
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("backups.restore")
                }
                .padding(14)
                .background(.bar)

                Divider()

                if previewMode == .diffVsCurrent {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(
                                    "Changes restoring this snapshot would make against your current live file "
                                        + "(secrets redacted):"
                                )
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                CodeFontZoomControl()
                            }
                            DiffLinesBox(lines: diffLines)
                        }
                        .padding(14)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Label(
                                revealRawSecrets ? "Showing Raw Snapshot" : "Secrets Redacted by Default",
                                systemImage: revealRawSecrets ? "eye.fill" : "lock.shield.fill"
                            )
                            .font(.caption)
                            .foregroundStyle(revealRawSecrets ? .orange : .green)
                            Spacer()
                            Toggle("Reveal Raw", isOn: $revealRawSecrets)
                                .toggleStyle(.switch)
                                .controlSize(.mini)
                                .accessibilityIdentifier("backups.revealRawToggle")
                            CodeFontZoomControl()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(.quaternary.opacity(0.25))

                        Divider()

                        ScrollView {
                            Text(previewContent)
                                .font(appState.codeFont)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                        }
                    }
                }
            }
        } else {
            ContentUnavailableView(
                "Select a Backup Snapshot",
                systemImage: "doc.plaintext",
                description: Text(
                    "Inspect exact JSON diffs against your live config and restore any previous state in one click."
                )
            )
        }
    }
}
