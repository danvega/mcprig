import MCPRigCore
import SwiftUI

struct SavedToolTestsList: View {
    @Environment(AppState.self) private var appState

    private var tests: [SavedToolTestCall] {
        appState.inspector.savedTestsForActiveTarget
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack(spacing: 6) {
                Label("Saved Tests", systemImage: "checklist")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("\(tests.count)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: Capsule())
                    .foregroundStyle(.secondary)
                Spacer()
                if !tests.isEmpty {
                    Button {
                        Task { await appState.inspector.runSmokeTestSuite() }
                    } label: {
                        if appState.inspector.isRunningSmokeSuite {
                            HStack(spacing: 4) {
                                ProgressView().controlSize(.mini)
                                Text("Running…")
                            }
                        } else {
                            Label("Run All", systemImage: "play.fill")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(appState.inspector.isExecuting || appState.inspector.isRunningSmokeSuite)
                    .help("Run all saved tool tests sequentially as a smoke test")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)

            if tests.isEmpty {
                Text("Click Save Test on any tool to build a reusable smoke-test suite for this server.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(tests) { test in
                            testRow(test)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .frame(maxHeight: 168)
            }
        }
        .background(.bar)
    }

    private func testRow(_ test: SavedToolTestCall) -> some View {
        HStack(spacing: 6) {
            Button {
                appState.inspector.loadSavedToolTest(test)
            } label: {
                HStack(spacing: 6) {
                    statusIcon(for: test.lastResult)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(test.name)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(test.toolName)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    if let res = test.lastResult {
                        Text("\(Int(res.latencyMs.rounded()))ms")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(res.passed ? Color.green : Color.red)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                Task { await appState.inspector.runSavedToolTest(test) }
            } label: {
                Image(systemName: "play.circle")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.accentColor)
            .disabled(appState.inspector.isExecuting)
            .help("Run '\(test.name)'")

            Button {
                Task { await appState.inspector.deleteSavedToolTest(id: test.id) }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.tertiary)
            .help("Remove saved test")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
    }

    @ViewBuilder
    private func statusIcon(for result: SavedToolTestStatus?) -> some View {
        if let result {
            Image(systemName: result.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.caption2)
                .foregroundStyle(result.passed ? .green : .red)
        } else {
            Image(systemName: "circle")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}
