import MCPRigCore
import SwiftUI

extension MCPInspectorView {
    func connectedStatusBar(info: InspectorServerInfo, bindable: Bindable<InspectorState>) -> some View {
        let inspector = appState.inspector
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                serverInfoBadges(info: info)

                Button {
                    Task { await inspector.pingServer() }
                } label: {
                    Label(
                        inspector.pingLatencyMs.map { "\(Int($0.rounded()))ms" } ?? "Ping",
                        systemImage: "waveform.path.ecg"
                    )
                }
                .controlSize(.small)
                .fixedSize()
                .help("Send native MCP ping request")

                auditAndReconnectControls

                if info.capabilities.logging {
                    Picker("Log", selection: Binding(
                        get: { inspector.logLevel },
                        set: { next in Task { await inspector.updateLogLevel(next) } }
                    )) {
                        ForEach(["debug", "info", "warning", "error"], id: \.self) { lvl in
                            Text(lvl).tag(lvl)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 76)
                    .help("Set MCP server logging level (logging/setLevel)")
                }
            }

            Spacer(minLength: 6)

            Picker("Section", selection: bindable.selectedTab) {
                Text("Tools (\(inspector.tools.count))").tag(InspectorTab.tools)
                Text("Resources (\(inspector.resources.count))").tag(InspectorTab.resources)
                Text("Prompts (\(inspector.prompts.count))").tag(InspectorTab.prompts)
                Text(
                    inspector.stderrCount > 0
                        ? "Console (\(inspector.wireEntries.count) · \(inspector.stderrCount) err)"
                        : "Console (\(inspector.wireEntries.count))"
                ).tag(InspectorTab.console)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()

            Button {
                Task { await inspector.refreshCapabilities() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(inspector.isExecuting)
            .help("Refresh tools, resources, and prompts from server")
            .accessibilityLabel("Refresh MCP Capabilities")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.background)
    }

    @ViewBuilder
    private func serverInfoBadges(info: InspectorServerInfo) -> some View {
        Circle()
            .fill(info.isSimulated ? Color.blue : Color.green)
            .frame(width: 7, height: 7)
        Text(info.name)
            .font(.callout.weight(.semibold))
            .lineLimit(1)
            .fixedSize()
        if let version = info.version, !version.isEmpty {
            Text("v\(version)")
                .font(.caption2.monospaced())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        Text(info.protocolVersion)
            .font(.caption2.monospaced())
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.quaternary, in: Capsule())
        Text("\(Int(info.connectLatencyMs.rounded()))ms")
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    @ViewBuilder
    var auditAndReconnectControls: some View {
        let inspector = appState.inspector
        if let audit = inspector.protocolAudit {
            Button {
                inspector.showingProtocolAuditSheet = true
            } label: {
                Label(
                    audit.issueCount > 0 ? "Audit (\(audit.issueCount))" : "Audit \(audit.grade)",
                    systemImage: audit.issueCount > 0 ? "exclamationmark.shield.fill" : "checkmark.shield"
                )
                .foregroundStyle(
                    audit.criticalCount > 0 ? Color.red
                        : (audit.warningCount > 0 ? Color.orange : Color.green)
                )
            }
            .controlSize(.small)
            .fixedSize()
            .help("Open MCP Protocol & Schema Audit (\(audit.score)/100)")
            .accessibilityIdentifier("inspector.protocolAudit")
        }

        Button {
            Task {
                await inspector.reconnectAndDiff(
                    secretStore: appState.secretStore,
                    simulatedDemo: appState.workspaceMode == .demo
                )
            }
        } label: {
            Label("Reconnect", systemImage: "arrow.trianglehead.2.clockwise")
        }
        .controlSize(.small)
        .fixedSize()
        .disabled(inspector.isConnecting || inspector.isExecuting)
        .help("Reconnect & diff tool schemas and token deltas after rebuilding your server")
        .accessibilityIdentifier("inspector.reconnectDiff")
    }

    func inspectorErrorStrip(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.callout)
                .textSelection(.enabled)
            Spacer()
            Button("Retry") {
                Task { await appState.connectInspector() }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(appState.inspector.isConnecting)
            Button("Dismiss") {
                appState.inspector.connectionError = nil
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12))
    }

    func stdoutPollutionStrip(_ pollutants: [String]) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.octagon.fill")
                .foregroundStyle(.red)
            Text(
                "stdout pollution detected (\(pollutants.count) non-JSON lines, e.g. \"\(pollutants.first?.prefix(70) ?? "")\") — redirect logs to stderr."
            )
            .font(.caption)
            .lineLimit(2)
            Spacer()
            Button("View Audit") {
                appState.inspector.showingProtocolAuditSheet = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.1))
    }

    func reconnectDiffStrip(_ diff: InspectorToolDiff) -> some View {
        let tint: Color = diff.hasChanges ? .blue : .green
        return HStack(spacing: 10) {
            Image(systemName: diff.hasChanges ? "arrow.trianglehead.2.clockwise" : "checkmark.circle.fill")
                .foregroundStyle(tint)
            Text(diff.compactSummary)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Spacer()
            Button("Dismiss") {
                appState.inspector.lastReconnectDiff = nil
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 7)
        .background(tint.opacity(0.1))
    }
}
