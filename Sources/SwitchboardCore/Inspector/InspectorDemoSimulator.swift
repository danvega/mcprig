import Foundation

/// In-memory simulated MCP server for Demo Workspace so developers can try every Inspector feature
/// (tools form, live JSON-RPC execution, resources, prompts, wire log) without spawning host processes.
enum InspectorDemoSimulator {
    static func makeServerInfo(for target: InspectorTarget) -> InspectorServerInfo {
        InspectorServerInfo(
            name: target.name.isEmpty ? "Switchboard Demo MCP" : "\(target.name) (Demo)",
            version: "1.0.0-demo",
            protocolVersion: "2024-11-05",
            capabilities: InspectorCapabilities(tools: true, resources: true, prompts: true, logging: true),
            sessionID: "demo-session-01",
            connectLatencyMs: 14.0,
            isSimulated: true
        )
    }

    static func tools() -> [InspectorTool] {
        let raw: [[String: Any]] = [
            [
                "name": "search_episodes",
                "description": "Search Spring Office Hours or YouTube episodes by topic and maximum result count.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Topic or keyword (e.g., Spring AI, MCP, Boot 4)"],
                        "limit": ["type": "integer", "description": "Maximum episodes to return", "default": 5],
                        "includeTranscripts": ["type": "boolean", "description": "Include transcript snippets"],
                    ],
                    "required": ["query"],
                ],
            ],
            [
                "name": "generate_release_notes",
                "description": "Draft structured release notes from a version tag and tone preset.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "version": ["type": "string", "description": "Semantic version tag (e.g., v1.2.0)"],
                        "tone": [
                            "type": "string",
                            "description": "Writing style",
                            "enum": ["developer", "changelog", "social"],
                            "default": "developer",
                        ],
                    ],
                    "required": ["version"],
                ],
            ],
            [
                "name": "check_context_budget",
                "description": "Estimate token cost of a JSON tool schema payload against a context window target.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "payload": ["type": "object", "description": "Arbitrary JSON object to measure"],
                    ],
                    "required": ["payload"],
                ],
            ],
            [
                "name": "ping_health",
                "description": "Verify server responsiveness and inspect simulated uptime metrics.",
                "inputSchema": [
                    "type": "object",
                    "properties": [String: Any](),
                ],
            ],
        ]
        return InspectorSchemaParser.decodeTools(from: ["tools": raw], redactor: SecretRedactor())
    }

    static func resources() -> [InspectorResource] {
        [
            InspectorResource(
                uri: "demo://docs/mcp-checklist",
                name: "MCP Server Ship Checklist",
                description: "Pre-flight verification notes for local stdio and Streamable HTTP servers.",
                mimeType: "text/markdown"
            ),
            InspectorResource(
                uri: "demo://config/server-manifest.json",
                name: "Server Manifest",
                description: "JSON capability and transport metadata for this demo server.",
                mimeType: "application/json"
            ),
            InspectorResource(
                uri: "demo://metrics/recent.json",
                name: "Recent Tool Latencies",
                description: "Sample latency and token telemetry from simulated calls.",
                mimeType: "application/json"
            ),
        ]
    }

    static func resourceTemplates() -> [InspectorResourceTemplate] {
        [
            InspectorResourceTemplate(
                uriTemplate: "demo://episodes/{slug}",
                name: "Episode Notes by Slug",
                description: "Fetch show notes for a specific episode slug.",
                mimeType: "text/markdown"
            ),
        ]
    }

    static func prompts() -> [InspectorPrompt] {
        [
            InspectorPrompt(
                name: "review_tool_schema",
                description: "Critique an MCP tool's JSON schema for token bloat and ambiguous parameter descriptions.",
                arguments: [
                    InspectorPromptArgument(name: "tool_name", description: "Name of the tool to review", required: true),
                    InspectorPromptArgument(name: "target_model", description: "Target LLM (e.g., Claude 4)", required: false),
                ]
            ),
            InspectorPrompt(
                name: "draft_readme_snippet",
                description: "Generate a clean MCP installation snippet for Claude Desktop and Cursor.",
                arguments: [
                    InspectorPromptArgument(name: "server_name", description: "Server identifier", required: true),
                ]
            ),
        ]
    }

    static func executeTool(name: String, arguments: [String: Any]) -> [String: Any] {
        switch name {
        case "search_episodes":
            let query = (arguments["query"] as? String) ?? "MCP"
            let limit = (arguments["limit"] as? Int) ?? 5
            let payload: [String: Any] = [
                "query": query,
                "limit": limit,
                "matches": [
                    ["title": "Building Native MCP Servers with Spring AI", "duration": "24:18", "score": 0.96],
                    ["title": "Debugging JSON-RPC & Context Budgets Locally", "duration": "18:42", "score": 0.91],
                ],
            ]
            return ["content": [["type": "text", "text": InspectorSchemaParser.prettyJSON(from: payload)]], "isError": false]
        case "generate_release_notes":
            let version = (arguments["version"] as? String) ?? "v1.0.0"
            let tone = (arguments["tone"] as? String) ?? "developer"
            let text = """
                ## Release \(version) (\(tone))
                - Added built-in MCP Inspector for WIP server testing
                - Zero-leak Keychain secret injection across stdio and HTTP transports
                """
            return ["content": [["type": "text", "text": text]], "isError": false]
        case "check_context_budget":
            let pretty = InspectorSchemaParser.prettyJSON(from: arguments["payload"] ?? [:])
            let tokens = TokenEstimator.estimateTokens(for: pretty)
            let summary = "Estimated footprint: \(tokens) tokens (\(pretty.utf8.count) bytes)."
            return ["content": [["type": "text", "text": summary]], "isError": false]
        case "ping_health":
            let ping = #"{"status":"ok","mode":"demo","uptimeSeconds":412}"#
            return ["content": [["type": "text", "text": ping]], "isError": false]
        default:
            return [
                "content": [["type": "text", "text": "Unknown demo tool '\(name)'."]],
                "isError": true,
            ]
        }
    }

    static func readResource(uri: String) -> [String: Any] {
        switch uri {
        case "demo://docs/mcp-checklist":
            let checklist = """
                # MCP Server Ship Checklist
                1. Never print logs to stdout (use stderr).
                2. Validate `inputSchema` required fields.
                3. Keep tool descriptions concise to save context tokens.
                4. Move API keys to macOS Keychain before installing into clients.
                """
            return [
                "contents": [[
                    "uri": uri,
                    "mimeType": "text/markdown",
                    "text": checklist,
                ]],
            ]
        case "demo://config/server-manifest.json":
            let manifest = """
                {
                  "name": "switchboard-demo-mcp",
                  "transport": "stdio",
                  "protocolVersion": "2024-11-05"
                }
                """
            return [
                "contents": [[
                    "uri": uri,
                    "mimeType": "application/json",
                    "text": manifest,
                ]],
            ]
        default:
            return [
                "contents": [[
                    "uri": uri,
                    "mimeType": "application/json",
                    "text": "{\n  \"p50Ms\": 18,\n  \"p95Ms\": 44,\n  \"avgResponseTokens\": 165\n}",
                ]],
            ]
        }
    }

    static func getPrompt(name: String, arguments: [String: String]) -> [String: Any] {
        let primary = arguments["tool_name"] ?? arguments["server_name"] ?? "my_tool"
        return [
            "description": "Simulated prompt output for \(name)",
            "messages": [
                [
                    "role": "user",
                    "content": [
                        "type": "text",
                        "text": "Review '\(primary)' for crisp parameter descriptions, strict JSON Schema typing, and minimal context-window token overhead.",
                    ],
                ],
            ],
        ]
    }
}
