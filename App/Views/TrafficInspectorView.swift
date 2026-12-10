import SwitchboardCore
import SwiftUI

struct TrafficDirectionBadge: View {
    let direction: TrafficDirection

    var body: some View {
        Text(label)
            .font(.caption2.monospaced().weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(color)
            .frame(width: 40)
            .help(accessibleTitle)
            .accessibilityLabel(accessibleTitle)
    }

    private var label: String {
        switch direction {
        case .request: "REQ"
        case .response: "RES"
        case .notification: "NTF"
        case .error: "ERR"
        }
    }

    private var accessibleTitle: String {
        switch direction {
        case .request: "JSON-RPC Request"
        case .response: "JSON-RPC Response"
        case .notification: "JSON-RPC Notification"
        case .error: "JSON-RPC Error"
        }
    }

    private var color: Color {
        switch direction {
        case .request: .blue
        case .response: .green
        case .notification: .purple
        case .error: .red
        }
    }
}

struct TrafficInspectorView: View {
    @Environment(AppState.self) private var appState
    @State private var confirmingClear = false

    var body: some View {
        VStack(spacing: 0) {
            filterToolbar
            Divider()
            summaryStrip
            Divider()
            VSplitView {
                trafficList
                    .frame(minHeight: 240)
                payloadInspector
                    .frame(minHeight: 200)
            }
        }
        .navigationTitle("Live Traffic Inspector")
        .confirmationDialog("Clear All Captured Traffic?", isPresented: $confirmingClear) {
            Button("Clear Traffic Log", role: .destructive) {
                Task { await appState.clearTraffic() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all \(appState.trafficEvents.count) captured JSON-RPC frames from the local traffic log.")
        }
    }

    private var filterToolbar: some View {
        @Bindable var bindableState = appState
        let serverNames = ["All"] + Array(Set(appState.trafficEvents.map(\.serverName))).sorted()

        return HStack(spacing: 12) {
            Picker("Server", selection: $bindableState.trafficServerFilter) {
                ForEach(serverNames, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            .frame(width: 170)
            .accessibilityIdentifier("traffic.serverFilter")

            Toggle("Errors Only", isOn: $bindableState.trafficErrorsOnly)
                .toggleStyle(.checkbox)
                .accessibilityIdentifier("traffic.errorsOnly")

            Spacer()

            Button {
                Task { await appState.exportRedactedTrace() }
            } label: {
                Label("Export Redacted", systemImage: "square.and.arrow.up")
            }
            .controlSize(.small)
            .disabled(appState.filteredTraffic.isEmpty)
            .help("Export filtered JSON-RPC frames with all secrets redacted")
            .accessibilityIdentifier("traffic.export")

            Button(role: .destructive) {
                confirmingClear = true
            } label: {
                Label("Clear", systemImage: "trash")
            }
            .controlSize(.small)
            .disabled(appState.trafficEvents.isEmpty)
            .help("Clear local traffic log")
            .accessibilityIdentifier("traffic.clear")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var summaryStrip: some View {
        let filtered = appState.filteredTraffic
        let summary = appState.filteredTrafficSummary
        let total = appState.trafficEvents.count
        let countLabel = filtered.count == total
            ? "\(total) frames"
            : "\(filtered.count) of \(total) frames"
        let topServers = summary.tokensByServer
            .sorted { $0.value > $1.value }
            .prefix(4)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                Text(countLabel)
                Text("•")
                Text("\(TokenEstimator.formatCompact(summary.totalEstimatedTokens)) tok")
                Text("•")
                Text("avg \(String(format: "%.0f ms", summary.averageLatencyMs))")
                if summary.errorCount > 0 {
                    Text("•")
                    Text("\(summary.errorCount) errors")
                        .foregroundStyle(.red)
                }
                Spacer()
            }
            if !topServers.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Text("Top token traffic:")
                            .foregroundStyle(.tertiary)
                        ForEach(Array(topServers), id: \.key) { item in
                            Button {
                                appState.trafficServerFilter = item.key
                            } label: {
                                Text("\(item.key) \(TokenEstimator.formatCompact(item.value))")
                                    .font(.caption2.monospaced())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("Filter traffic to \(item.key)")
                        }
                    }
                }
            }
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.25))
    }

    @ViewBuilder
    private var trafficList: some View {
        let hasFilters = appState.trafficErrorsOnly || appState.trafficServerFilter != "All" || !appState.searchText.isEmpty
        if appState.filteredTraffic.isEmpty {
            ContentUnavailableView {
                Label(
                    hasFilters && !appState.trafficEvents.isEmpty ? "No Matching Frames" : "No MCP Traffic Captured",
                    systemImage: "waveform.path.ecg"
                )
            } description: {
                Text(
                    hasFilters && !appState.trafficEvents.isEmpty
                        ? "No captured JSON-RPC frames matched your current filter."
                        : "Wrap any stdio MCP server with Switchboard Proxy to see live JSON-RPC calls, latency, and token cost."
                )
            } actions: {
                if hasFilters && !appState.trafficEvents.isEmpty {
                    Button("Clear Filters") {
                        appState.trafficErrorsOnly = false
                        appState.trafficServerFilter = "All"
                        appState.searchText = ""
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button("Go to Clients & Servers") {
                        appState.selectedSection = .servers
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        } else {
            List(appState.filteredTraffic, selection: Binding(
                get: { appState.selectedTrafficID },
                set: { appState.selectedTrafficID = $0 }
            )) { event in
                trafficRow(event)
                    .tag(event.id)
                    .contextMenu {
                        Button("Copy Redacted JSON") {
                            appState.copyTransient(prettyJSON(event.redactedPayload), label: "redacted payload")
                        }
                        Button("Filter by Server '\(event.serverName)'") {
                            appState.trafficServerFilter = event.serverName
                        }
                        Button("Copy Method Name") {
                            appState.copyTransient(event.method, label: "method name")
                        }
                    }
            }
            .listStyle(.inset)
        }
    }

    private func trafficRow(_ event: TrafficEvent) -> some View {
        HStack(spacing: 10) {
            Text(event.timestamp, format: .dateTime.hour().minute().second())
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 68, alignment: .leading)

            TrafficDirectionBadge(direction: event.direction)

            Text(event.serverName)
                .font(.callout.monospaced().weight(.medium))
                .lineLimit(1)
                .frame(width: 120, alignment: .leading)

            Text(event.method)
                .font(.callout.monospaced())
                .lineLimit(1)

            if let rpcID = event.jsonRPCID {
                Text("#\(rpcID)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if let latency = event.latencyMs {
                Text(String(format: "%.1f ms", latency))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(latency > 400 ? Color.orange : Color.secondary)
                    .frame(width: 68, alignment: .trailing)
            } else {
                Text("—")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 68, alignment: .trailing)
            }

            Text("\(TokenEstimator.formatCompact(event.estimatedTokens)) tok")
                .font(.caption.monospacedDigit())
                .foregroundStyle(event.estimatedTokens > 5_000 ? Color.orange : Color.secondary)
                .frame(width: 72, alignment: .trailing)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var payloadInspector: some View {
        if let event = appState.selectedTrafficEvent {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    TrafficDirectionBadge(direction: event.direction)
                    Text("\(event.serverName) — \(event.method)")
                        .font(.callout.monospaced().weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Label("Secrets Redacted", systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(.green)
                    if event.direction == .request && event.method == "tools/call" {
                        Button("Replay in Server Lab") {
                            appState.replayTrafficEventInServerLab(event)
                        }
                        .controlSize(.small)
                        .help("Load this captured tool call directly into Server Lab to tweak and re-run")
                    }
                    Button("Copy JSON") {
                        appState.copyTransient(prettyJSON(event.redactedPayload), label: "redacted JSON")
                    }
                    .controlSize(.small)
                    .help("Copies redacted payload with transient clipboard flag")
                    .accessibilityIdentifier("traffic.copyPayload")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.bar)

                Divider()

                ScrollView {
                    Text(prettyJSON(event.redactedPayload))
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
            }
        } else {
            ContentUnavailableView(
                "Select a JSON-RPC Frame",
                systemImage: "doc.text.magnifyingglass",
                description: Text("Inspect pretty-printed, automatically redacted MCP requests and responses here.")
            )
        }
    }

    private func prettyJSON(_ raw: String) -> String {
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let formatted = String(data: pretty, encoding: .utf8) else {
            return raw
        }
        return formatted
    }
}
