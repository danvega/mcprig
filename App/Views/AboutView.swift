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
                Text("MCP Rig")
                    .font(.title2.weight(.bold))
                Text("Version \(version) • The native macOS workbench for your MCP servers")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(
                "Wire up, test in Server Lab, secure in macOS Keychain, and inspect every Model Context Protocol " +
                "server across every AI client on your Mac."
            )
            .font(.callout)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 340)

            if let siteURL = URL(string: "https://getmcprig.com") {
                Link("getmcprig.com", destination: siteURL)
                    .font(.callout.weight(.medium))
            }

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

            Text("Copyright © 2026 Dan Vega. All rights reserved.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(24)
        .frame(width: 400)
    }
}
