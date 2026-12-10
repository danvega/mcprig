import Foundation
import OSLog
@testable import MCPRigCore
import Testing

@Suite("MCP Inspector Engine Suite")
struct MCPInspectorTests {
    @Test("InspectorSchemaParser parses JSON Schema fields, coerces values, and validates required args")
    func schemaParsingAndCoercion() throws {
        let schema: [String: Any] = [
            "type": "object",
            "properties": [
                "query": ["type": "string", "description": "Search query"],
                "limit": ["type": "integer", "default": 10],
                "dryRun": ["type": "boolean"],
                "mode": ["type": "string", "enum": ["fast", "deep"]],
                "filters": ["type": "object"],
                "optionalTag": ["type": ["string", "null"]],
            ],
            "required": ["query"],
        ]

        let fields = InspectorSchemaParser.parseFields(from: schema)
        #expect(fields.first?.name == "query")
        #expect(fields.first?.isRequired == true)
        #expect(fields.first { $0.name == "limit" }?.type == .integer)
        #expect(fields.first { $0.name == "dryRun" }?.type == .boolean)
        #expect(fields.first { $0.name == "mode" }?.type == .enumChoice(["fast", "deep"]))
        #expect(fields.first { $0.name == "filters" }?.type == .json)
        #expect(fields.first { $0.name == "optionalTag" }?.type == .string)

        let jsonStr = try InspectorSchemaParser.buildArgumentsJSON(
            fields: fields,
            values: [
                "query": "spring ai",
                "limit": "5",
                "dryRun": "true",
                "mode": "deep",
                "filters": #"{"year":2026}"#,
                "optionalTag": "",
            ]
        )
        let parsed = try #require(
            JSONSerialization.jsonObject(with: Data(jsonStr.utf8)) as? [String: Any]
        )
        #expect(parsed["query"] as? String == "spring ai")
        #expect(parsed["limit"] as? Int == 5)
        #expect(parsed["dryRun"] as? Bool == true)
        #expect(parsed["mode"] as? String == "deep")
        #expect((parsed["filters"] as? [String: Any])?["year"] as? Int == 2026)
        #expect(parsed["optionalTag"] == nil)

        #expect(throws: MCPInspectorError.self) {
            _ = try InspectorSchemaParser.buildArgumentsJSON(fields: fields, values: ["query": ""])
        }

        let parsedArgs = InspectorTarget.parseArgumentLine(#"-jar "My App/mcp.jar" --port=8080"#)
        #expect(parsedArgs == ["-jar", "My App/mcp.jar", "--port=8080"])
        #expect(InspectorTarget.formatArgumentLine(parsedArgs) == #"-jar "My App/mcp.jar" --port=8080"#)
    }

    private static let mockStdioScript = """
        import json, os, sys
        secret = os.environ.get("WIP_SECRET", "")
        sys.stderr.write(f"booting dev server with token={secret}\\n")
        sys.stderr.flush()
        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            msg = json.loads(raw)
            mid = msg.get("id")
            method = msg.get("method")
            if mid is None:
                continue
            if method == "initialize":
                res = {
                    "protocolVersion": "2024-11-05",
                    "serverInfo": {"name": "WIP Test MCP", "version": "0.1.0"},
                    "capabilities": {"tools": {}, "resources": {}, "prompts": {}}
                }
            elif method == "tools/list":
                res = {"tools": [{
                    "name": "echo_upper",
                    "description": "Uppercases input text",
                    "inputSchema": {
                        "type": "object",
                        "properties": {"text": {"type": "string"}},
                        "required": ["text"]
                    }
                }]}
            elif method == "tools/call":
                args = msg.get("params", {}).get("arguments", {})
                text = str(args.get("text", "")).upper()
                has_secret = "yes" if secret == "super_wip_token_999" else "no"
                res = {"content": [{"type": "text", "text": f"{text}|secret={has_secret}"}], "isError": False}
            elif method == "resources/list":
                res = {"resources": [{"uri": "wip://info", "name": "Info", "mimeType": "text/plain"}]}
            elif method == "resources/read":
                res = {"contents": [{"uri": "wip://info", "mimeType": "text/plain", "text": "hello resource"}]}
            elif method == "prompts/list":
                arg_def = [{"name": "who", "required": True}]
                res = {"prompts": [{"name": "greet", "description": "Greeting", "arguments": arg_def}]}
            elif method == "prompts/get":
                who = msg.get("params", {}).get("arguments", {}).get("who", "world")
                res = {"messages": [{"role": "user", "content": {"type": "text", "text": f"Hi {who}"}}]}
            else:
                res = {}
            sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": mid, "result": res}) + "\\n")
            sys.stdout.flush()
        """

    @Test("Live stdio MCPInspectorSession connects, runs tools/resources/prompts, injects Keychain env, and redacts stderr")
    func liveStdioInspectorSession() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sb-insp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let scriptURL = dir.appendingPathComponent("mock_mcp.py")
        try Self.mockStdioScript.write(to: scriptURL, atomically: true, encoding: .utf8)

        let secretStore = InMemorySecretStore(initial: ["wip/WIP_SECRET": "super_wip_token_999"])
        let target = InspectorTarget(
            name: "WIP Python MCP",
            transport: .stdio,
            command: "/usr/bin/python3",
            args: [scriptURL.path],
            env: ["WIP_SECRET": "keychain://mcprig/wip/WIP_SECRET"]
        )

        let session = MCPInspectorSession()
        let outcome = try await session.connect(target: target, secretStore: secretStore)
        #expect(outcome.serverInfo.name == "WIP Test MCP")
        #expect(outcome.tools.map(\.name) == ["echo_upper"])
        #expect(outcome.resources.map(\.uri) == ["wip://info"])
        #expect(outcome.prompts.map(\.name) == ["greet"])

        let toolResult = try await session.callTool(name: "echo_upper", argumentsJSON: #"{"text":"hello"}"#)
        #expect(toolResult.succeeded == true)
        #expect(toolResult.blocks.first?.text == "HELLO|secret=yes")

        let resResult = try await session.readResource(uri: "wip://info")
        #expect(resResult.blocks.first?.text == "hello resource")

        let promptResult = try await session.getPrompt(name: "greet", arguments: ["who": "Dan"])
        #expect(promptResult.blocks.first?.text == "Hi Dan")

        try? await Task.sleep(for: .milliseconds(80))
        let wire = await session.currentWireEntries()
        #expect(!wire.isEmpty)
        for entry in wire {
            #expect(!entry.summary.contains("super_wip_token_999"))
            #expect(!entry.payload.contains("super_wip_token_999"))
        }

        await session.disconnect()
        #expect(await session.isConnected == false)
    }

    @Test("Streamable HTTP MCPInspectorSession preserves Mcp-Session-Id, parses SSE frames, and blocks insecure Keychain HTTP")
    func streamableHTTPAndSecurity() async throws {
        let store = InMemorySecretStore(initial: ["api/TOKEN": "http_secret_token_abc"])

        let insecureTarget = InspectorTarget(
            name: "Insecure Remote",
            transport: .http,
            url: "http://example.com/mcp",
            headers: ["Authorization": "Bearer keychain://mcprig/api/TOKEN"]
        )
        let guardSession = MCPInspectorSession()
        await #expect(throws: MCPInspectorError.self) {
            _ = try await guardSession.connect(target: insecureTarget, secretStore: store)
        }

        let capturedSessionHeader = OSAllocatedUnfairLock(initialState: "")
        let session = MCPInspectorSession(httpExecutor: { request in
            if let sid = request.value(forHTTPHeaderField: "Mcp-Session-Id") {
                capturedSessionHeader.withLock { $0 = sid }
            }
            let body = request.httpBody ?? Data()
            let obj = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
            let method = (obj["method"] as? String) ?? ""
            let idVal = obj["id"] ?? 1

            if method == "notifications/initialized" {
                return MCPHTTPClientTransport.Reply(
                    statusCode: 202,
                    body: Data(),
                    contentType: "application/json",
                    sessionID: "sess-42"
                )
            }
            if method == "initialize" {
                let payload = #"{"jsonrpc":"2.0","id":\#(idVal),"result":{"protocolVersion":"2024-11-05","# +
                    #""serverInfo":{"name":"Spring AI Local","version":"1.0"},"capabilities":{"tools":{}}}}"#
                let sse = "event: message\ndata: \(payload)\n\n"
                return MCPHTTPClientTransport.Reply(
                    statusCode: 200,
                    body: Data(sse.utf8),
                    contentType: "text/event-stream",
                    sessionID: "sess-42"
                )
            }
            if method == "tools/list" {
                let json = #"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"spring_ping","# +
                    #""description":"Ping Spring AI","inputSchema":{"type":"object","properties":{}}}]}}"#
                return MCPHTTPClientTransport.Reply(
                    statusCode: 200,
                    body: Data(json.utf8),
                    contentType: "application/json",
                    sessionID: "sess-42"
                )
            }
            let callResp = #"{"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"pong"}]}}"#
            return MCPHTTPClientTransport.Reply(
                statusCode: 200,
                body: Data(callResp.utf8),
                contentType: "application/json",
                sessionID: "sess-42"
            )
        })

        let httpTarget = InspectorTarget(
            name: "Spring AI Local",
            transport: .http,
            url: "http://localhost:8080/mcp",
            headers: ["Authorization": "Bearer keychain://mcprig/api/TOKEN"]
        )
        let outcome = try await session.connect(target: httpTarget, secretStore: store)
        #expect(outcome.serverInfo.name == "Spring AI Local")
        #expect(outcome.serverInfo.sessionID == "sess-42")
        #expect(outcome.tools.map(\.name) == ["spring_ping"])

        let callResult = try await session.callTool(name: "spring_ping", argumentsJSON: "{}")
        #expect(callResult.blocks.first?.text == "pong")
        #expect(capturedSessionHeader.withLock { $0 } == "sess-42")
    }

    @Test("Demo simulation and InspectorTargetStore persistence work end-to-end with 0600 permissions")
    func demoSimulationAndTargetStore() async throws {
        let session = MCPInspectorSession()
        let demoOutcome = try await session.connect(
            target: InspectorTarget(name: "Demo WIP"),
            secretStore: InMemorySecretStore(),
            simulatedDemo: true
        )
        #expect(demoOutcome.serverInfo.isSimulated == true)
        #expect(demoOutcome.tools.count >= 4)
        #expect(demoOutcome.resourceTemplates.count == 1)
        let pingMs = try await session.ping()
        #expect(pingMs >= 0)
        try await session.setLoggingLevel("debug")
        let customResp = try await session.sendCustomRPC(method: "custom/echo", paramsJSON: #"{"hello":"world"}"#)
        #expect(customResp.succeeded == true)
        #expect(customResp.rawJSON.contains("custom/echo"))
        let run = try await session.callTool(name: "search_episodes", argumentsJSON: #"{"query":"Spring AI","limit":2}"#)
        #expect(run.succeeded == true)
        #expect(run.blocks.first?.text?.contains("Spring AI") == true)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sb-targets-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let targetStore = InspectorTargetStore(storageRoot: dir)
        let saved = InspectorTarget(
            name: "Local HTTP MCP",
            transport: .http,
            url: "http://localhost:8080/mcp",
            lastConnectedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let afterSave = try await targetStore.saveTarget(saved)
        #expect(afterSave.count == 1)

        // Saving the same endpoint with a new UUID deduplicates instead of creating a duplicate entry
        let updatedSameEndpoint = InspectorTarget(
            name: "coffee-orders",
            transport: .http,
            url: "http://localhost:8080/mcp",
            lastConnectedAt: Date(timeIntervalSince1970: 1_700_000_500)
        )
        let afterDedup = try await targetStore.saveTarget(updatedSameEndpoint)
        #expect(afterDedup.count == 1)
        #expect(afterDedup.first?.id == saved.id)
        #expect(afterDedup.first?.name == "coffee-orders")

        let afterRename = try await targetStore.renameTarget(id: saved.id, newName: "Coffee Orders (Spring AI)")
        #expect(afterRename.first?.name == "Coffee Orders (Spring AI)")

        let loaded = await targetStore.loadTargets()
        #expect(loaded.first?.url == "http://localhost:8080/mcp")
        #expect(loaded.first?.name == "Coffee Orders (Spring AI)")
        #expect(loaded.first?.lastConnectedAt != nil)

        let filePath = dir.appendingPathComponent("inspector-targets.json").path
        let attrs = try FileManager.default.attributesOfItem(atPath: filePath)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect((perms & 0o777) == 0o600)

        let afterDelete = try await targetStore.deleteTarget(id: saved.id)
        #expect(afterDelete.isEmpty)
    }

    @Test("MCP 2026-07-28 stateless HTTP auto-negotiates after -32022 and sends Mcp-Method, Mcp-Name, and _meta")
    func statelessMCP2026Negotiation() async throws {
        let sawToolCallName = OSAllocatedUnfairLock(initialState: "")
        let session = MCPInspectorSession(httpExecutor: { request in
            let mcpMethod = request.value(forHTTPHeaderField: "Mcp-Method") ?? ""
            let body = request.httpBody ?? Data()
            let obj = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
            let params = (obj["params"] as? [String: Any]) ?? [:]
            let meta = (params["_meta"] as? [String: Any]) ?? [:]

            if mcpMethod == "initialize" {
                let err = #"{"jsonrpc":"2.0","id":1,"error":{"code":-32022,"# +
                    #""message":"does not support the initialize handshake","data":{"supported":["2026-07-28"]}}}"#
                return MCPHTTPClientTransport.Reply(
                    statusCode: 400, body: Data(err.utf8), contentType: "application/json", sessionID: nil
                )
            }
            guard meta["io.modelcontextprotocol/protocolVersion"] as? String == "2026-07-28",
                  meta["io.modelcontextprotocol/clientCapabilities"] != nil else {
                let err = #"{"jsonrpc":"2.0","id":2,"error":{"code":-32602,"message":"missing _meta"}}"#
                return MCPHTTPClientTransport.Reply(
                    statusCode: 400, body: Data(err.utf8), contentType: "application/json", sessionID: nil
                )
            }
            if mcpMethod == "tools/list" {
                let res = #"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"get-menu","description":"Menu","# +
                    #""inputSchema":{"type":"object","properties":{}}}],"# +
                    #""_meta":{"io.modelcontextprotocol/serverInfo":{"name":"coffee-orders","version":"1.0.0"}}}}"#
                return MCPHTTPClientTransport.Reply(
                    statusCode: 200, body: Data(res.utf8), contentType: "application/json", sessionID: nil
                )
            }
            if mcpMethod == "tools/call" {
                let nameHeader = request.value(forHTTPHeaderField: "Mcp-Name") ?? ""
                sawToolCallName.withLock { $0 = nameHeader }
                let res = #"{"jsonrpc":"2.0","id":3,"result":{"content":[{"type":"text","text":"Latte $4.50"}]}}"#
                return MCPHTTPClientTransport.Reply(
                    statusCode: 200, body: Data(res.utf8), contentType: "application/json", sessionID: nil
                )
            }
            let empty = #"{"jsonrpc":"2.0","id":9,"result":{}}"#
            return MCPHTTPClientTransport.Reply(
                statusCode: 200, body: Data(empty.utf8), contentType: "application/json", sessionID: nil
            )
        })

        let target = InspectorTarget(name: "Coffee Orders", transport: .http, url: "http://localhost:8080/mcp")
        let outcome = try await session.connect(target: target, secretStore: InMemorySecretStore())
        #expect(outcome.serverInfo.name == "coffee-orders")
        #expect(outcome.serverInfo.version == "1.0.0")
        #expect(outcome.serverInfo.protocolVersion.contains("2026-07-28"))
        #expect(outcome.tools.map(\.name) == ["get-menu"])

        let call = try await session.callTool(name: "get-menu", argumentsJSON: "{}")
        #expect(call.succeeded == true)
        #expect(call.blocks.first?.text == "Latte $4.50")
        #expect(sawToolCallName.withLock { $0 } == "get-menu")
    }
}

extension MCPInspectorTests {
    @Test("Stopped local HTTP server reports friendly 'doesn't appear to be running' error")
    func unreachableLocalHTTPServerProducesFriendlyError() async {
        let session = MCPInspectorSession(httpExecutor: { _ in
            throw URLError(.cannotConnectToHost)
        })
        let target = InspectorTarget(
            name: "Coffee Orders",
            transport: .http,
            url: "http://localhost:8080/mcp"
        )

        do {
            _ = try await session.connect(target: target, secretStore: InMemorySecretStore())
            Issue.record("Expected serverUnreachable error")
        } catch let error as MCPInspectorError {
            let desc = error.localizedDescription
            #expect(desc.contains("doesn't appear to be running"))
            #expect(desc.contains("http://localhost:8080/mcp"))
        } catch {
            Issue.record("Expected MCPInspectorError, got \(error)")
        }

        #expect(await session.isConnected == false)
        let entries = await session.currentWireEntries()
        #expect(entries.contains { $0.summary == "Connect failed" })
    }
}
