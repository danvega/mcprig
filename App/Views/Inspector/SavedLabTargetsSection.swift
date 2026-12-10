import MCPRigCore
import SwiftUI

struct SavedLabTargetsSection: View {
    @Environment(AppState.self) private var appState

    let title: String
    let maxItems: Int
    let showOpenLabLink: Bool

    @State private var pendingDeletion: InspectorTarget?

    init(title: String = "Saved & Recent Playground Servers", maxItems: Int = 8, showOpenLabLink: Bool = false) {
        self.title = title
        self.maxItems = maxItems
        self.showOpenLabLink = showOpenLabLink
    }

    private var visibleTargets: [InspectorTarget] {
        let query = appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = appState.inspector.savedTargets.filter { target in
            query.isEmpty
                || target.name.lowercased().contains(query)
                || target.summary.lowercased().contains(query)
        }
        return Array(filtered.prefix(maxItems))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: "wrench.and.screwdriver")
                    .font(.headline)
                Text("\(appState.inspector.savedTargets.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
                    .foregroundStyle(.secondary)
                Spacer()
                if showOpenLabLink {
                    Button("Open Playground") {
                        appState.selectedSection = .inspector
                    }
                    .buttonStyle(.link)
                }
            }

            if visibleTargets.isEmpty {
                Text("No saved Playground servers match '\(appState.searchText)'.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    ForEach(visibleTargets) { target in
                        SavedLabTargetRow(target: target) {
                            pendingDeletion = target
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
        .alert(
            "Remove Saved Playground Server?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { target in
            Button("Remove", role: .destructive) {
                Task {
                    await appState.inspector.deleteSavedTarget(id: target.id)
                    appState.flashStatus("Removed '\(target.name)' from Playground")
                }
                pendingDeletion = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeletion = nil
            }
        } message: { target in
            let endpoint = target.summary.isEmpty ? "no endpoint configured" : target.summary
            Text("Remove '\(target.name)' (\(endpoint)) from Saved & Recent Playground Servers? This won't affect any client configs.")
        }
    }
}

private struct SavedLabTargetRow: View {
    @Environment(AppState.self) private var appState
    let target: InspectorTarget
    let onRequestDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(target.transport.shortLabel.uppercased())
                .font(.caption2.weight(.semibold))
                .frame(width: 44)
                .padding(.vertical, 3)
                .background(
                    (target.transport == .http ? Color.blue : Color.orange).opacity(0.15),
                    in: RoundedRectangle(cornerRadius: 5)
                )
                .foregroundStyle(target.transport == .http ? Color.blue : Color.orange)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(target.name)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    if let connectedAt = target.lastConnectedAt {
                        Text(Self.formatRelative(connectedAt))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    } else {
                        Text("Saved")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Text(target.summary.isEmpty ? "(No endpoint configured)" : target.summary)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            Button {
                appState.inspector.loadTarget(target)
                appState.selectedSection = .inspector
                Task { @MainActor in
                    await Task.yield()
                    await appState.connectInspector()
                }
            } label: {
                Label("Connect", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityIdentifier("savedLab.connect.\(target.name)")

            Button {
                appState.inspector.renamingTarget = target
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Rename '\(target.name)'")
            .accessibilityLabel("Rename \(target.name)")

            Button(role: .destructive) {
                onRequestDelete()
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Remove '\(target.name)' from saved servers")
            .accessibilityLabel("Remove \(target.name)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.separator.opacity(0.45), lineWidth: 1)
        )
    }

    private static func formatRelative(_ date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        if elapsed < 60 { return "just now" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
