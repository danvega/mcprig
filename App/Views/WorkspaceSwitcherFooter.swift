import MCPRigCore
import SwiftUI

struct WorkspaceSwitcherFooter: View {
    private static let localMachineName: String = {
        let name = Host.current().localizedName?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? "This Mac" : name
    }()

    @Environment(AppState.self) private var appState
    @State private var showingWorkspacePopover = false
    @State private var isHoveringCard = false

    private var activeTitle: String {
        appState.workspaceMode == .liveMac ? Self.localMachineName : "Demo Workspace"
    }

    private var activeStatSubtitle: String {
        let activeCount = appState.activeServers.count
        let clientCount = appState.discoveredClients.count
        let clientWord = clientCount == 1 ? "client" : "clients"
        if appState.workspaceMode == .demo {
            return "Sandbox · \(activeCount) active"
        }
        return "\(activeCount) active · \(clientCount) \(clientWord)"
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            Button {
                showingWorkspacePopover.toggle()
            } label: {
                HStack(spacing: 9) {
                    workspaceIconBadge(
                        symbol: appState.workspaceMode == .liveMac ? "laptopcomputer" : "sparkles",
                        accent: appState.workspaceMode == .liveMac ? .green : .blue
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(activeTitle)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(activeStatSubtitle)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .background(
                    isHoveringCard
                        ? AnyShapeStyle(.quaternary.opacity(0.9))
                        : AnyShapeStyle(.quaternary.opacity(0.55)),
                    in: RoundedRectangle(cornerRadius: 9)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(.separator.opacity(isHoveringCard ? 0.75 : 0.45), lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .onHover { isHoveringCard = $0 }
            .popover(isPresented: $showingWorkspacePopover, arrowEdge: .top) {
                workspacePopover
            }
            .help("Switch active MCP Rig workspace (⇧⌘M)")
            .accessibilityLabel("Workspace Switcher: \(activeTitle), \(activeStatSubtitle)")
            .accessibilityIdentifier("sidebar.workspaceSwitcher")
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .background(.bar)
    }

    private func workspaceIconBadge(symbol: String, accent: Color) -> some View {
        ZStack(alignment: .bottomTrailing) {
            RoundedRectangle(cornerRadius: 7)
                .fill(accent.opacity(0.14))
                .frame(width: 28, height: 28)
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                }
            Circle()
                .fill(accent)
                .frame(width: 7, height: 7)
                .overlay(
                    Circle()
                        .stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                )
                .offset(x: 2, y: 2)
        }
    }

    private var workspacePopover: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("WORKSPACES")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 2)

            workspaceOptionRow(mode: .liveMac)
            if !appState.hideDemoWorkspace {
                workspaceOptionRow(mode: .demo)
            }

            Divider()
                .padding(.vertical, 2)

            Button {
                showingWorkspacePopover = false
                appState.hideDemoWorkspace.toggle()
                appState.flashStatus(
                    appState.hideDemoWorkspace
                        ? "Demo Workspace hidden"
                        : "Demo Workspace re-enabled in switcher"
                )
            } label: {
                Label(
                    appState.hideDemoWorkspace ? "Show Demo Workspace" : "Hide Demo Workspace",
                    systemImage: appState.hideDemoWorkspace ? "eye" : "eye.slash"
                )
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .frame(width: 256)
    }

    private func workspaceOptionRow(mode: WorkspaceMode) -> some View {
        let isActive = appState.workspaceMode == mode
        let title = mode == .liveMac ? Self.localMachineName : "Demo Workspace"
        let subtitle = mode == .liveMac ? "Local MCP configs & Keychain" : "Isolated sample sandbox"
        let symbol = mode == .liveMac ? "laptopcomputer" : "sparkles"
        let accent: Color = mode == .liveMac ? .green : .blue

        return Button {
            showingWorkspacePopover = false
            if !isActive {
                appState.requestWorkspaceModeSwitch(mode)
            }
        } label: {
            HStack(spacing: 10) {
                workspaceIconBadge(symbol: symbol, accent: accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if isActive {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isActive ? Color.accentColor.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }
}
