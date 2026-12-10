import MCPRigCore
import SwiftUI

struct WorkspaceSwitcherFooter: View {
    @Environment(AppState.self) private var appState
    @State private var showingWorkspacePopover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            Button {
                showingWorkspacePopover.toggle()
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(appState.workspaceMode == .demo ? Color.blue : Color.green)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("WORKSPACE")
                            .font(.system(size: 9, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(.secondary)
                        Text(appState.workspaceMode == .liveMac ? "This Mac" : "Demo Workspace")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.quaternary.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(.separator.opacity(0.55), lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showingWorkspacePopover, arrowEdge: .top) {
                workspacePopover
            }
            .help("Switch active MCP Rig workspace (⇧⌘M)")
            .accessibilityLabel("Workspace Switcher: \(appState.workspaceMode.displayName)")
            .accessibilityIdentifier("sidebar.workspaceSwitcher")

            Text(appState.workspaceMode.subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.bar)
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
        .frame(width: 248)
    }

    private func workspaceOptionRow(mode: WorkspaceMode) -> some View {
        let isActive = appState.workspaceMode == mode
        let title = mode == .liveMac ? "This Mac" : "Demo Workspace"
        let subtitle = mode == .liveMac ? "Local MCP configs & Keychain" : "Isolated sample sandbox"
        let symbol = mode == .liveMac ? "laptopcomputer" : "sparkles"
        let dotColor: Color = mode == .liveMac ? .green : .blue

        return Button {
            showingWorkspacePopover = false
            if !isActive {
                appState.requestWorkspaceModeSwitch(mode)
            }
        } label: {
            HStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isActive ? Color.accentColor : .secondary)
                        .frame(width: 24, height: 24)
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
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
