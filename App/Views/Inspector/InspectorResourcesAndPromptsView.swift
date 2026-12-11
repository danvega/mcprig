import MCPRigCore
import SwiftUI

struct InspectorResourcesView: View {
    @Environment(AppState.self) private var appState
    @State private var showRawJSON = false

    private var filteredResources: [InspectorResource] {
        let query = appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return appState.inspector.resources }
        return appState.inspector.resources.filter {
            $0.name.lowercased().contains(query) || $0.uri.lowercased().contains(query)
        }
    }

    var body: some View {
        let inspector = appState.inspector
        HorizontalSplitPane(
            idealLeadingWidth: 270,
            minLeadingWidth: 220,
            minTrailingWidth: 400
        ) {
            Group {
                if filteredResources.isEmpty {
                    ContentUnavailableView(
                        "No Resources",
                        systemImage: "doc.text",
                        description: Text("This server did not advertise any readable MCP resources.")
                    )
                } else {
                    List(filteredResources) { res in
                        Button {
                            inspector.selectedResourceURI = res.uri
                            Task { await inspector.readSelectedResource() }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(res.name)
                                    .font(.callout.weight(.medium))
                                Text(res.uri)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .padding(.vertical, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(
                            inspector.selectedResourceURI == res.uri
                                ? Color.accentColor.opacity(0.16)
                                : Color.clear
                        )
                    }
                    .listStyle(.inset)
                }
            }
        } trailing: {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    customURIReaderBar
                    if !inspector.resourceTemplates.isEmpty {
                        resourceTemplatesSection
                    }
                    if let res = inspector.selectedResource {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(res.name).font(.title3.weight(.semibold))
                                Text(res.uri).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let mime = res.mimeType {
                                Text(mime)
                                    .font(.caption2.monospaced())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.quaternary, in: Capsule())
                            }
                            Button("Read Resource") {
                                Task { await inspector.readSelectedResource() }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(inspector.isExecuting)
                        }

                        if let result = inspector.lastResourceResult {
                            InspectorResultView(title: "Resource Content", result: result, showRawJSON: $showRawJSON)
                        }
                    } else if let result = inspector.lastResourceResult {
                        InspectorResultView(title: "Resource Content", result: result, showRawJSON: $showRawJSON)
                    } else {
                        ContentUnavailableView(
                            "Select a Resource",
                            systemImage: "doc.text",
                            description: Text("Click any resource or enter a URI above to run resources/read.")
                        )
                    }
                }
                .padding(20)
            }
        }
    }

    private var customURIReaderBar: some View {
        @Bindable var bindable = appState.inspector
        return HStack(spacing: 8) {
            TextField("Read any resource URI (e.g., demo://episodes/spring-ai)", text: $bindable.customResourceURI)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
            Button("Read URI") {
                Task { await appState.inspector.readCustomResourceURI() }
            }
            .disabled(
                appState.inspector.isExecuting ||
                appState.inspector.customResourceURI.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
        }
    }

    private var resourceTemplatesSection: some View {
        GroupBox("Resource Templates (\(appState.inspector.resourceTemplates.count))") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(appState.inspector.resourceTemplates) { tmpl in
                    Button {
                        appState.inspector.customResourceURI = tmpl.uriTemplate
                    } label: {
                        HStack {
                            Text(tmpl.name).font(.caption.weight(.medium))
                            Text(tmpl.uriTemplate)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("Fill URI").font(.caption2).foregroundStyle(Color.accentColor)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
        }
    }
}

struct InspectorPromptsView: View {
    @Environment(AppState.self) private var appState
    @State private var showRawJSON = false

    private var filteredPrompts: [InspectorPrompt] {
        let query = appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return appState.inspector.prompts }
        return appState.inspector.prompts.filter {
            $0.name.lowercased().contains(query) || $0.description.lowercased().contains(query)
        }
    }

    var body: some View {
        let inspector = appState.inspector
        HorizontalSplitPane(
            idealLeadingWidth: 270,
            minLeadingWidth: 220,
            minTrailingWidth: 400
        ) {
            Group {
                if filteredPrompts.isEmpty {
                    ContentUnavailableView(
                        "No Prompts",
                        systemImage: "text.bubble",
                        description: Text("This server did not advertise any MCP prompt templates.")
                    )
                } else {
                    List(filteredPrompts) { prompt in
                        Button {
                            inspector.selectPrompt(prompt)
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(prompt.name).font(.callout.monospaced().weight(.medium))
                                if !prompt.description.isEmpty {
                                    Text(prompt.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            .padding(.vertical, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(
                            inspector.selectedPromptName == prompt.name
                                ? Color.accentColor.opacity(0.16)
                                : Color.clear
                        )
                    }
                    .listStyle(.inset)
                }
            }
        } trailing: {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let prompt = inspector.selectedPrompt {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(prompt.name).font(.title3.monospaced().weight(.semibold))
                                if !prompt.description.isEmpty {
                                    Text(prompt.description).font(.callout).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Get Prompt") {
                                Task { await inspector.runSelectedPrompt() }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(inspector.isExecuting)
                        }

                        if !prompt.arguments.isEmpty {
                            GroupBox("Prompt Arguments") {
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(prompt.arguments) { arg in
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack {
                                                Text(arg.name).font(.callout.monospaced().weight(.medium))
                                                if arg.required {
                                                    Text("required")
                                                        .font(.caption2.weight(.semibold))
                                                        .foregroundStyle(.orange)
                                                }
                                            }
                                            TextField(
                                                arg.description.isEmpty ? "Enter \(arg.name)…" : arg.description,
                                                text: Binding(
                                                    get: { inspector.promptArguments[arg.name] ?? "" },
                                                    set: { inspector.promptArguments[arg.name] = $0 }
                                                )
                                            )
                                            .textFieldStyle(.roundedBorder)
                                        }
                                    }
                                }
                                .padding(8)
                            }
                        }

                        if let result = inspector.lastPromptResult {
                            InspectorResultView(title: "Rendered Prompt Messages", result: result, showRawJSON: $showRawJSON)
                        }
                    } else {
                        ContentUnavailableView(
                            "Select a Prompt",
                            systemImage: "text.bubble",
                            description: Text("Choose a prompt template to test prompts/get.")
                        )
                    }
                }
                .padding(20)
            }
        }
    }
}

struct InspectorConsoleView: View {
    @Environment(AppState.self) private var appState
    @State private var stderrOnly = false

    private var entries: [InspectorWireEntry] {
        let query = appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return appState.inspector.wireEntries.reversed().filter { entry in
            if stderrOnly && entry.direction != .stderr { return false }
            guard !query.isEmpty else { return true }
            return entry.summary.lowercased().contains(query) || entry.payload.lowercased().contains(query)
        }
    }

    var body: some View {
        @Bindable var bindable = appState.inspector
        return VStack(spacing: 0) {
            if appState.inspector.isConnected {
                HStack(spacing: 8) {
                    Text("Raw RPC:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("method (e.g., ping, tools/list)", text: $bindable.customRPCMethod)
                        .textFieldStyle(.roundedBorder)
                        .font(appState.codeFontSmall)
                        .frame(width: 190)
                    TextField("params JSON (e.g., {})", text: $bindable.customRPCParamsJSON)
                        .textFieldStyle(.roundedBorder)
                        .font(appState.codeFontSmall)
                    Button("Send") {
                        Task { await appState.inspector.runCustomRPC() }
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .disabled(appState.inspector.isExecuting)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.background)
                Divider()
            }

            HStack(spacing: 10) {
                Text("Protocol Wire Log & Process Stderr (Redacted)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Toggle("Stderr only", isOn: $stderrOnly)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                CodeFontZoomControl()
                Button("Copy All") {
                    let dump = entries.map { "[\($0.direction.rawValue.uppercased())] \($0.summary)\n\($0.payload)" }
                        .joined(separator: "\n\n")
                    appState.copyTransient(dump, label: "redacted inspector console log")
                }
                .controlSize(.small)
                Button("Clear") {
                    Task { await appState.inspector.clearWireLog() }
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.bar)

            Divider()

            if entries.isEmpty {
                ContentUnavailableView(
                    "Console Empty",
                    systemImage: "terminal",
                    description: Text("JSON-RPC frames and stderr logs from your server appear here in real time.")
                )
            } else {
                List(entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            directionPill(entry.direction)
                            Text(entry.summary)
                                .font(appState.codeFontMedium)
                                .lineLimit(2)
                            Spacer()
                            Text(entry.timestamp, style: .time)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if !entry.payload.isEmpty && entry.payload != entry.summary {
                            Text(entry.payload)
                                .font(appState.codeFont)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .lineLimit(16)
                        }
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            }
        }
    }

    private func directionPill(_ direction: InspectorWireEntry.Direction) -> some View {
        let (label, color): (String, Color) = switch direction {
        case .sent: ("REQ", .blue)
        case .received: ("RES", .green)
        case .stderr: ("STDERR", .orange)
        case .system: ("SYS", .secondary)
        }
        return Text(label)
            .font(.caption2.monospaced().weight(.bold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }
}
