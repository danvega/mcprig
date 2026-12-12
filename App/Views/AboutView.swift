import MCPRigCore
import SwiftUI

struct AboutView: View {
    @Environment(AppState.self) private var appState
    @Environment(AppUpdater.self) private var appUpdater

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .accessibilityHidden(true)

            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
            VStack(spacing: 4) {
                Text("MCP Rig")
                    .font(.title2.weight(.bold))
                Text("Version \(version) • The native macOS workbench for your MCP servers")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(
                "Wire up, test in Playground, secure in macOS Keychain, and inspect every Model Context Protocol " +
                "server across every AI client on your Mac."
            )
            .font(.callout)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 340)

            HStack(spacing: 14) {
                if let siteURL = SupportLinks.websiteURL {
                    Link("getmcprig.com", destination: siteURL)
                }
                if let docsURL = SupportLinks.documentationURL {
                    Link("Docs", destination: docsURL)
                }
                if let discussionsURL = SupportLinks.discussionsURL {
                    Link("Feedback", destination: discussionsURL)
                }
                if let repoURL = SupportLinks.repositoryURL {
                    Link("GitHub", destination: repoURL)
                }
            }
            .font(.callout.weight(.medium))

            Button {
                appUpdater.checkForUpdates()
            } label: {
                Label("Check for Updates…", systemImage: "arrow.triangle.2.circlepath")
            }
            .controlSize(.small)
            .disabled(!appUpdater.canTriggerCheck)
            .accessibilityIdentifier("about.checkForUpdates")

            Divider()

            VStack(spacing: 8) {
                Text("Built-in MCP Rig Server")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Button {
                    appState.copyBuiltInMCPServerConfig()
                } label: {
                    Label("Copy MCP Config for Claude / Cursor", systemImage: "doc.on.doc")
                }
                .controlSize(.small)
                .accessibilityIdentifier("about.copyMCPConfig")
            }

            Text("Free & Open Source for Individual Developers · GNU AGPLv3\nCopyright © 2026 Dan Vega")
                .font(.caption2)
                .multilineTextAlignment(.center)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(width: 400)
    }
}
