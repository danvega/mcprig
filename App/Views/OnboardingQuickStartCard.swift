import SwiftUI

struct OnboardingQuickStartCard: View {
    @Environment(AppState.self) private var appState
    @State private var copiedBuiltInMCP = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Quick Start — 4 Steps to Tame Your MCP Setup", systemImage: "sparkles")
                    .font(.headline)
                Spacer()
                Button {
                    appState.onboardingDismissed = true
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("Dismiss Quick Start")
                .accessibilityLabel("Dismiss Quick Start")
                .accessibilityIdentifier("onboarding.dismiss")
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                stepTile(
                    num: "1",
                    title: "Audit Secrets",
                    detail: "Move plaintext tokens into macOS Keychain.",
                    done: appState.exposedSecrets.isEmpty
                ) {
                    appState.selectedSection = .secrets
                }
                stepTile(
                    num: "2",
                    title: "Switch Profiles",
                    detail: "Preview & cut unused context-window tokens.",
                    done: appState.activeProfileID != nil
                ) {
                    appState.selectedSection = .profiles
                }
                stepTile(
                    num: "3",
                    title: "Probe & Sync",
                    detail: "Measure tool costs or copy servers across IDEs.",
                    done: !appState.probeResults.isEmpty
                ) {
                    appState.selectedSection = .servers
                }
                stepTile(
                    num: "4",
                    title: "Built-in MCP",
                    detail: "Copy Switchboard's own MCP server snippet.",
                    done: copiedBuiltInMCP
                ) {
                    appState.copyBuiltInMCPServerConfig()
                    copiedBuiltInMCP = true
                }
            }
        }
        .padding(14)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.accentColor.opacity(0.25), lineWidth: 1)
        )
    }

    private func stepTile(
        num: String,
        title: String,
        detail: String,
        done: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: done ? "checkmark.circle.fill" : "\(num).circle.fill")
                    .foregroundStyle(done ? Color.green : Color.accentColor)
                    .font(.body)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(.background, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(num): \(title). \(detail)")
    }
}
