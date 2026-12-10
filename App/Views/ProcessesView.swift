import SwitchboardCore
import SwiftUI

struct ProcessesView: View {
    @Environment(AppState.self) private var appState
    @State private var orphansOnly = false

    private var filteredProcesses: [RunningMCPProcess] {
        let query = appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return appState.runningProcesses.filter { proc in
            if orphansOnly && !proc.isOrphaned { return false }
            guard !query.isEmpty else { return true }
            return "\(proc.pid)".contains(query)
                || proc.commandName.lowercased().contains(query)
                || (proc.matchedServerName?.lowercased().contains(query) ?? false)
                || proc.redactedCommandLine.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            if filteredProcesses.isEmpty {
                ContentUnavailableView(
                    orphansOnly ? "No Orphaned MCP Processes" : "No Running MCP Processes Detected",
                    systemImage: orphansOnly ? "checkmark.shield" : "cpu",
                    description: Text(
                        orphansOnly
                            ? "All active MCP server child processes have live parent clients."
                            : "Click Refresh to scan for local stdio MCP server processes on this Mac."
                    )
                )
            } else {
                List(filteredProcesses) { proc in
                    processRow(proc)
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle("Processes")
        .task {
            await appState.refreshRunningProcesses()
        }
    }

    private var headerBar: some View {
        let totalMB = appState.runningProcesses.reduce(0.0) { $0 + $1.memoryMB }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Live MCP Process Watchdog")
                    .font(.headline)
                Text(
                    "\(appState.runningProcesses.count) running · " +
                    "\(appState.orphanedProcessCount) orphaned · " +
                    "\(String(format: "%.1f", totalMB)) MB RSS"
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Orphans only", isOn: $orphansOnly)
                .toggleStyle(.checkbox)
                .controlSize(.small)

            if appState.orphanedProcessCount > 0 {
                Button(role: .destructive) {
                    Task { await appState.reapAllOrphanedProcesses() }
                } label: {
                    Label("Reap \(appState.orphanedProcessCount) Orphan\(appState.orphanedProcessCount == 1 ? "" : "s")", systemImage: "trash")
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .controlSize(.small)
            }

            Button {
                Task { await appState.refreshRunningProcesses() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func processRow(_ proc: RunningMCPProcess) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Circle()
                .fill(proc.isOrphaned ? Color.orange : Color.green)
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(proc.matchedServerName ?? proc.commandName)
                        .font(.callout.weight(.semibold))
                    Text("PID \(proc.pid)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if proc.isOrphaned {
                        Text("ORPHANED (ppid=1)")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
                Text(proc.redactedCommandLine)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 2) {
                Text("\(String(format: "%.1f", proc.memoryMB)) MB")
                    .font(.caption.monospacedDigit().weight(.medium))
                Text("\(String(format: "%.1f", proc.cpuPercent))% CPU · \(proc.elapsedTime)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Button("Stop") {
                Task { await appState.terminateProcess(proc, force: false) }
            }
            .controlSize(.small)

            Button("Kill", role: .destructive) {
                Task { await appState.terminateProcess(proc, force: true) }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }
}
