import SwiftUI

struct AboutView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .accessibilityHidden(true)

            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
            VStack(spacing: 4) {
                Text("Switchboard")
                    .font(.title2.weight(.bold))
                Text("Version \(version) • Native macOS MCP Control Center")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(
                "Manage, secure in macOS Keychain, profile-switch, and inspect every Model Context Protocol " +
                "server across every AI client on your Mac."
            )
            .font(.callout)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 340)

            Divider()

            VStack(spacing: 8) {
                Text("Built-in Switchboard MCP Server")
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

            Text("Copyright © 2026 Dan Vega. Built with the macOS Personal Software Factory.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(24)
        .frame(width: 400)
    }
}
