import AppKit
import MCPRigCore
import SwiftUI

struct InspectorToolRunnerView: View {
    @Environment(AppState.self) private var appState
    @State private var showRawResultJSON = false

    private var filteredTools: [InspectorTool] {
        let query = appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return appState.inspector.tools }
        return appState.inspector.tools.filter {
            $0.name.lowercased().contains(query) || $0.description.lowercased().contains(query)
        }
    }

    var body: some View {
        HorizontalSplitPane(
            idealLeadingWidth: 270,
            minLeadingWidth: 220,
            minTrailingWidth: 400
        ) {
            toolListPane
        } trailing: {
            toolDetailPane
        }
    }

    private var toolListPane: some View {
        let inspector = appState.inspector
        return VStack(spacing: 0) {
            if filteredTools.isEmpty {
                ContentUnavailableView(
                    "No Tools Advertised",
                    systemImage: "hammer",
                    description: Text("This server returned no tools matching your filter.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredTools) { tool in
                    Button {
                        inspector.selectTool(tool)
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(tool.name)
                                    .font(.callout.monospaced().weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                if !tool.description.isEmpty {
                                    Text(tool.description)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            .layoutPriority(1)
                            Spacer(minLength: 4)
                            Text("\(tool.estimatedTokens)t")
                                .font(.caption2.monospacedDigit())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())
                                .foregroundStyle(.secondary)
                                .fixedSize()
                                .help("Estimated schema token footprint: \(tool.estimatedTokens) tokens")
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(
                        inspector.selectedToolName == tool.name
                            ? Color.accentColor.opacity(0.16)
                            : Color.clear
                    )
                }
                .listStyle(.inset)
            }

            SavedToolTestsList()
        }
    }

    private var toolDetailPane: some View {
        let inspector = appState.inspector
        @Bindable var bindableInspector = inspector

        return Group {
            if let tool = inspector.selectedTool {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        toolHeader(tool: tool, bindable: $bindableInspector)
                        if !inspector.callHistory.isEmpty {
                            recentCallsBar
                        }
                        argumentsSection(tool: tool, bindable: $bindableInspector)

                        if let prompt = inspector.pendingElicitation {
                            InspectorElicitationCard(prompt: prompt)
                        }

                        if let execError = inspector.executionError {
                            HStack(spacing: 8) {
                                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                                Text(execError).font(.callout).textSelection(.enabled)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
                        }

                        if let result = inspector.lastToolResult {
                            InspectorResultView(
                                title: "Tool Response",
                                result: result,
                                showRawJSON: $showRawResultJSON
                            )
                        }
                    }
                    .padding(20)
                }
            } else {
                ContentUnavailableView(
                    "Select a Tool",
                    systemImage: "hammer",
                    description: Text("Choose a tool from the left list to inspect its schema and run it.")
                )
            }
        }
    }

    private var recentCallsBar: some View {
        let inspector = appState.inspector
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("Re-run:")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(inspector.callHistory.prefix(6)) { item in
                    Button {
                        Task { await inspector.rerunHistoryItem(item) }
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(item.succeeded ? Color.green : Color.red)
                                .frame(width: 6, height: 6)
                            Text(item.toolName)
                                .font(.caption2.monospaced())
                            Text("\(Int(item.latencyMs.rounded()))ms")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.quaternary.opacity(0.6), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(inspector.isExecuting)
                }
            }
        }
    }

    private func toolHeader(tool: InspectorTool, bindable: Bindable<InspectorState>) -> some View {
        let inspector = appState.inspector
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Text(tool.name)
                    .font(.title3.monospaced().weight(.bold))
                Text("~\(tool.estimatedTokens) tokens")
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.teal.opacity(0.14), in: Capsule())
                    .foregroundStyle(.teal)
                Spacer()
                Picker("Input Mode", selection: bindable.inputMode) {
                    ForEach(ToolInputMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .fixedSize()
                .onChange(of: inspector.inputMode) { _, newValue in
                    if newValue == .rawJSON {
                        inspector.syncRawJSONFromForm()
                    }
                }

                Button {
                    inspector.showingSaveToolTestSheet = true
                } label: {
                    Label("Save Test", systemImage: "bookmark")
                }
                .buttonStyle(.bordered)
                .help("Save this tool and arguments to your reusable smoke-test suite")
                .accessibilityIdentifier("inspector.saveToolTest")

                Button {
                    Task { await inspector.runSelectedTool() }
                } label: {
                    if inspector.isExecuting {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Running…")
                        }
                    } else {
                        Label("Run Tool", systemImage: "play.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(inspector.isExecuting)
                .keyboardShortcut(.return, modifiers: .command)
                .accessibilityIdentifier("inspector.runTool")
            }

            if !tool.description.isEmpty {
                Text(tool.description)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func argumentsSection(tool: InspectorTool, bindable: Bindable<InspectorState>) -> some View {
        let inspector = appState.inspector
        GroupBox("Arguments") {
            if inspector.inputMode == .rawJSON {
                TextEditor(text: bindable.rawArgumentsJSON)
                    .font(appState.codeFont)
                    .frame(minHeight: 110, maxHeight: 220)
                    .padding(4)
            } else if tool.fields.isEmpty {
                Text("This tool takes no input parameters.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(tool.fields) { field in
                        schemaFieldControl(field)
                    }
                }
                .padding(8)
            }
        }
    }

    private func schemaFieldControl(_ field: InspectorSchemaField) -> some View {
        let inspector = appState.inspector
        let binding = Binding<String>(
            get: { inspector.toolFormValues[field.name] ?? "" },
            set: { inspector.toolFormValues[field.name] = $0 }
        )

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(field.name)
                    .font(.callout.monospaced().weight(.medium))
                if field.isRequired {
                    Text("required")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.18), in: Capsule())
                        .foregroundStyle(.orange)
                }
                Spacer()
                Text(typeLabel(for: field.type))
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            switch field.type {
            case .boolean:
                Toggle(
                    field.description.isEmpty ? "Enable \(field.name)" : field.description,
                    isOn: Binding(
                        get: { (inspector.toolFormValues[field.name] ?? "false").lowercased() == "true" },
                        set: { inspector.toolFormValues[field.name] = $0 ? "true" : "false" }
                    )
                )
                .toggleStyle(.switch)
                .controlSize(.small)
            case .enumChoice(let choices):
                Picker(field.name, selection: binding) {
                    ForEach(choices, id: \.self) { choice in
                        Text(choice).tag(choice)
                    }
                }
                .labelsHidden()
            case .json:
                TextEditor(text: binding)
                    .font(appState.codeFont)
                    .frame(minHeight: 64, maxHeight: 140)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary, lineWidth: 1))
            case .string, .integer, .number:
                TextField(field.defaultValue ?? "Enter \(field.name)…", text: binding)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
            }

            if !field.description.isEmpty, case .boolean = field.type {
                EmptyView()
            } else if !field.description.isEmpty {
                Text(field.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func typeLabel(for type: InspectorSchemaField.FieldType) -> String {
        switch type {
        case .string: "string"
        case .integer: "integer"
        case .number: "number"
        case .boolean: "boolean"
        case .enumChoice: "enum"
        case .json: "json"
        }
    }
}

struct InspectorResultView: View {
    @Environment(AppState.self) private var appState
    let title: String
    let result: InspectorExecutionResult
    @Binding var showRawJSON: Bool

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label(
                        result.isError ? "Tool Error" : "Success",
                        systemImage: result.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(result.isError ? .red : .green)

                    Text("\(Int(result.latencyMs.rounded())) ms")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Text("~\(result.estimatedTokens) tokens")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    Spacer()

                    Toggle("Raw JSON", isOn: $showRawJSON)
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                    CodeFontZoomControl()

                    Button("Copy") {
                        let text = showRawJSON ? result.rawJSON : combinedText
                        appState.copyTransient(text, label: title.lowercased())
                    }
                    .controlSize(.small)
                }

                Divider()

                if showRawJSON {
                    ScrollView([.vertical, .horizontal]) {
                        Text(result.rawJSON)
                            .font(appState.codeFont)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 340)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(result.blocks) { block in
                            contentBlockView(block)
                        }
                    }
                }
            }
            .padding(6)
        } label: {
            Text(title)
        }
    }

    private var combinedText: String {
        let texts = result.blocks.compactMap(\.text)
        return texts.isEmpty ? result.rawJSON : texts.joined(separator: "\n\n")
    }

    @ViewBuilder
    private func contentBlockView(_ block: InspectorContentBlock) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let role = block.role {
                Text(role.uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            if block.type == "image", let b64 = block.dataBase64,
               let data = Data(base64Encoded: b64), let nsImg = NSImage(data: data) {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 260)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else if let text = block.text {
                Text(text)
                    .font(appState.codeFont)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
            } else if let uri = block.uri {
                Text(uri)
                    .font(appState.codeFontSmall)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
