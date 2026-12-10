import AppKit
import MCPRigCore
import SwiftUI

struct DiscoverServerCard: View {
    let item: DiscoverServerItem
    let installedClients: [MCPClientKind]
    let onTryInPlayground: () -> Void
    let onInstall: () -> Void

    @State private var isHovering = false

    private var iconAccent: Color {
        switch item.category {
        case .all, .devCode: .blue
        case .cloudInfra: .cyan
        case .databases: .indigo
        case .designDocs: .purple
        case .productivity: .orange
        case .webSearch: .teal
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow

            Text(item.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)

            commandStrip

            installedClientsRow

            Divider()

            actionRow
        }
        .padding(14)
        .background(
            isHovering
                ? Color(nsColor: .controlBackgroundColor)
                : Color(nsColor: .controlBackgroundColor).opacity(0.75),
            in: RoundedRectangle(cornerRadius: 11)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(
                    installedClients.isEmpty
                        ? Color.secondary.opacity(isHovering ? 0.35 : 0.18)
                        : Color.green.opacity(isHovering ? 0.55 : 0.35),
                    lineWidth: 1
                )
        )
        .onHover { isHovering = $0 }
    }

    private var headerRow: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 8)
                .fill(iconAccent.opacity(0.14))
                .frame(width: 34, height: 34)
                .overlay {
                    Image(systemName: item.sfSymbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(iconAccent)
                }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    sourceBadge
                }
                Text(item.publisher)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var sourceBadge: some View {
        let isCurated = item.source == .curated
        let tint: Color = isCurated ? .green : .blue
        return HStack(spacing: 3) {
            Image(systemName: isCurated ? "checkmark.seal.fill" : "globe")
                .font(.system(size: 9))
            Text(item.source.badgeTitle)
                .font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(tint.opacity(0.13), in: Capsule())
    }

    private var commandStrip: some View {
        HStack(spacing: 6) {
            Text(item.transport.badgeLabel)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(item.transport.isHTTP ? Color.blue : Color.orange)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    (item.transport.isHTTP ? Color.blue : Color.orange).opacity(0.14),
                    in: RoundedRectangle(cornerRadius: 4)
                )

            Text(item.transport.commandPreview)
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 4)

            if let tokens = item.estimatedTokens {
                Text("~\(TokenEstimator.formatCompact(tokens)) tok")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if item.hasSecretFields {
                Image(systemName: "key.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .help("Requires API key — MCP Rig stores stdio keys directly in macOS Keychain")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private var installedClientsRow: some View {
        if !installedClients.isEmpty {
            let names = installedClients.map(\.displayName).joined(separator: ", ")
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption2)
                    .foregroundStyle(.green)
                Text("Installed in \(names)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.green)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        } else {
            HStack(spacing: 5) {
                Image(systemName: "circle.dashed")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Text("Not yet installed in this workspace")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button(action: onTryInPlayground) {
                Label("Try in Playground", systemImage: "wrench.and.screwdriver")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Spacer()

            if let docsString = item.docsURL, let url = URL(string: docsString) {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Open documentation")
                .accessibilityLabel("Open \(item.displayName) documentation")
            }

            Button(action: onInstall) {
                Label(
                    installedClients.isEmpty ? "Install…" : "Add to More…",
                    systemImage: installedClients.isEmpty ? "plus.circle.fill" : "plus.circle"
                )
                .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
    }
}
