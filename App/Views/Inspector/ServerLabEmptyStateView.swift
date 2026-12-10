import SwitchboardCore
import SwiftUI

struct ServerLabEmptyStateView: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        let inspector = appState.inspector
        let hasMeaningfulLogs = inspector.wireEntries.contains { $0.direction != .system }
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.accentColor)
                    Text("Switchboard Native Server Lab")
                        .font(.title3.weight(.semibold))
                    Text(
                        "Built-in Swift MCP protocol client — test work-in-progress stdio and Streamable HTTP/SSE " +
                        "servers directly inside Switchboard with zero external npm inspector or browser tabs."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 560)
                }
                .padding(.top, 16)

                if !inspector.savedTargets.isEmpty {
                    SavedLabTargetsSection(title: "Saved & Recent Lab Servers", maxItems: 10)
                        .frame(maxWidth: 700)
                }

                VStack(alignment: .leading, spacing: 10) {
                    if !inspector.savedTargets.isEmpty {
                        Text("Quick-Start Templates")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    starterCard(
                        title: "Local HTTP / SSE",
                        subtitle: "http://localhost:8080/mcp (Spring AI, FastMCP, Express, Go)",
                        symbol: "globe",
                        tint: .blue
                    ) {
                        inspector.applyStarter(.localHTTP, bundledProxyPath: appState.bundledProxyBinaryPath)
                    }

                    starterCard(
                        title: "Java / JAR (stdio)",
                        subtitle: "java -jar target/my-mcp-server.jar (sdkman & Homebrew auto-found)",
                        symbol: "cup.and.saucer.fill",
                        tint: .orange
                    ) {
                        inspector.applyStarter(.javaJar, bundledProxyPath: appState.bundledProxyBinaryPath)
                    }

                    starterCard(
                        title: "Node / TypeScript (stdio)",
                        subtitle: "npx tsx src/index.ts or node dist/index.js (nvm/volta/bun ready)",
                        symbol: "chevron.left.forwardslash.chevron.right",
                        tint: .teal
                    ) {
                        inspector.applyStarter(.nodeTypeScript, bundledProxyPath: appState.bundledProxyBinaryPath)
                    }

                    starterCard(
                        title: "Python / uv (stdio)",
                        subtitle: "uv run server.py (FastMCP & official Python SDK)",
                        symbol: "terminal",
                        tint: .indigo
                    ) {
                        inspector.applyStarter(.pythonUV, bundledProxyPath: appState.bundledProxyBinaryPath)
                    }

                    starterCard(
                        title: "Docker Container (stdio)",
                        subtitle: "docker run -i --rm my-mcp-server",
                        symbol: "shippingbox.fill",
                        tint: .cyan
                    ) {
                        inspector.applyStarter(.dockerStdio, bundledProxyPath: appState.bundledProxyBinaryPath)
                    }

                    starterCard(
                        title: "Test Switchboard Built-in MCP",
                        subtitle: "Connect live to Switchboard's own native Swift MCP server",
                        symbol: "bolt.shield.fill",
                        tint: .green
                    ) {
                        inspector.applyStarter(.switchboardBuiltIn, bundledProxyPath: appState.bundledProxyBinaryPath)
                        Task {
                            await inspector.connect(secretStore: appState.secretStore, simulatedDemo: false)
                        }
                    }
                }
                }
                .frame(maxWidth: 700)

                HStack(spacing: 10) {
                    Button {
                        inspector.browseForLocalArtifact()
                    } label: {
                        Label("Browse Local JAR / Script / Binary…", systemImage: "folder")
                    }
                    if appState.workspaceMode == .demo {
                        Button {
                            Task { await appState.connectInspector(simulatedDemo: true) }
                        } label: {
                            Label("Launch Demo Simulation", systemImage: "sparkles")
                        }
                    }
                }

                if hasMeaningfulLogs {
                    GroupBox("Last Session Wire Log / Stderr") {
                        InspectorConsoleView()
                            .frame(height: 180)
                    }
                    .frame(maxWidth: 700)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }

    private func starterCard(
        title: String,
        subtitle: String,
        symbol: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundStyle(tint)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
