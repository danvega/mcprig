import Foundation
import Testing
@testable import SwitchboardCore

@Suite("Switchboard Release Candidate Suite")
struct ReleaseCandidateTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("switchboard-rc-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("ServerManagementService adds with direct Keychain secrets, copies across schemas, and deletes cleanly")
    func serverCRUDAndCrossClientSync() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let registry = ClientConfigRegistry(homeDirectory: root)
        let storage = root.appendingPathComponent(".switchboard")
        let backups = BackupManager(storageRoot: storage)
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)
        let secrets = InMemorySecretStore()
        let manager = ServerManagementService(
            configStore: store,
            secretStore: secrets,
            proxyBinaryPath: "/usr/local/bin/switchboard-proxy"
        )

        let draft = MCPServerConfig(
            name: "linear",
            client: .claudeDesktop,
            transport: .stdio(command: "npx", args: ["-y", "linear-mcp"])
        )
        let rawToken = "direct_keychain_linear_secret_998877"
        let (saved, _) = try await manager.upsertServer(
            draft,
            directKeychainEnvSecrets: ["LINEAR_API_KEY": rawToken]
        )

        let claudeText = try String(contentsOf: registry.configURL(for: .claudeDesktop), encoding: .utf8)
        #expect(!claudeText.contains(rawToken))
        #expect(saved.isWrappedByProxy)

        let summary = try await manager.copyServer(saved, to: [.vsCode, .zed], overwriteExisting: false)
        #expect(summary.copiedToClients.count == 2)

        let zedSnap = await store.readClient(.zed)
        let zedLinear = try #require(zedSnap.servers.first { $0.name == "linear" })
        let zedRef = try #require(zedLinear.env["LINEAR_API_KEY"])
        let zedAccount = try #require(KeychainReference.accountName(fromReference: zedRef))
        #expect(try secrets.getSecret(account: zedAccount) == rawToken)

        _ = try await manager.deleteServer(named: "linear", from: .vsCode)
        let vsSnap = await store.readClient(.vsCode)
        #expect(vsSnap.servers.isEmpty)
    }

    @Test("SwitchboardMCPServer serves read-only diagnostic tools without leaking raw secrets")
    func builtInMCPServerDiagnostics() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let seeded = try await DemoWorkspaceSeeder.seed(at: root)
        let mcp = SwitchboardMCPServer(homeDirectory: seeded.homeDirectory, storageRoot: seeded.storageRoot)

        let initReply = try #require(await mcp.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#))
        #expect(initReply.contains("Switchboard"))

        let listReply = try #require(await mcp.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#))
        #expect(listReply.contains("audit_secrets"))
        #expect(listReply.contains("estimate_context_budget"))

        let auditCall = #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"audit_secrets","arguments":{}}}"#
        let auditReply = try #require(await mcp.handleLine(auditCall))
        #expect(auditReply.contains("exposedPlaintextCount"))
        #expect(!auditReply.contains("demo_plaintext_github_token_987654"))

        let budgetCall = #"{"jsonrpc":"2.0","id":4,"method":"tools/call",""# +
            #"params":{"name":"estimate_context_budget","arguments":{"contextWindow":200000}}}"#
        let budgetReply = try #require(await mcp.handleLine(budgetCall))
        #expect(budgetReply.contains("totalEstimatedTokens"))
    }

    @Test("MCPHTTPForwarder injects Keychain Bearer header and redacts telemetry")
    func httpForwarderKeychainAndRedaction() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let secret = "dvaas_super_secret_bearer_token_7711"
        let secrets = InMemorySecretStore(initial: ["claudeDesktop/dvaas/Authorization": secret])
        let traffic = TrafficStore(storageRoot: root)
        let url = try #require(URL(string: "https://danvega.dev/mcp"))

        let forwarder = MCPHTTPForwarder(
            serverName: "dvaas",
            upstreamURL: url,
            configuredHeaders: ["Authorization": "Bearer keychain://switchboard/claudeDesktop/dvaas/Authorization"],
            secretStore: secrets,
            trafficStore: traffic
        ) { req in
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer \(secret)")
            let resp = #"{"jsonrpc":"2.0","id":7,"result":{"echo":"\#(secret)"}}"#
            return MCPHTTPForwarder.TransportReply(data: Data(resp.utf8), statusCode: 200, contentType: "application/json")
        }

        let body = Data(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"search_blog"}}"#.utf8)
        let forwarded = try await forwarder.forwardJSONRPC(body: body)
        #expect(forwarded.statusCode == 200)

        let rawLog = try String(contentsOf: traffic.logURL, encoding: .utf8)
        #expect(!rawLog.contains(secret))
        #expect(rawLog.contains("[REDACTED:KEYCHAIN]"))
    }

    @Test("TrafficStore compacts oversized logs in place and detectJSONComments spots JSONC comments")
    func trafficCompactionAndJSONCDetection() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let logURL = root.appendingPathComponent("traffic.jsonl")
        for idx in 1...15 {
            let evt = TrafficEvent(
                serverName: "github",
                direction: .response,
                method: "tools/call",
                estimatedTokens: 100,
                redactedPayload: String(repeating: "x", count: 250) + "-\(idx)"
            )
            try TrafficStore.appendSynchronously(evt, to: logURL, maxBytes: 1_500, retainLines: 3)
        }

        let lines = try String(contentsOf: logURL, encoding: .utf8)
            .split(separator: "\n")
        #expect(lines.count <= 5)

        let withComment = Data("{ // hello\n \"url\": \"https://example.com\" }".utf8)
        let urlOnly = Data("{ \"url\": \"https://example.com\" }".utf8)
        #expect(ConfigDocumentStore.detectJSONComments(in: withComment))
        #expect(!ConfigDocumentStore.detectJSONComments(in: urlOnly))
    }

    @Test("Wrapped edit preserves proxy; transport switch clears keys; copy pre-flight aborts on error")
    func wrappedEditTransportSwitchAndCopyPreflight() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let registry = ClientConfigRegistry(homeDirectory: root)
        let storage = root.appendingPathComponent(".switchboard")
        let backups = BackupManager(storageRoot: storage)
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)
        let secrets = InMemorySecretStore()
        let manager = ServerManagementService(
            configStore: store,
            secretStore: secrets,
            proxyBinaryPath: "/usr/local/bin/switchboard-proxy"
        )

        let initial = MCPServerConfig(
            name: "clearing",
            client: .claudeDesktop,
            transport: .stdio(command: "/usr/bin/clearing-mcp", args: ["--v1"])
        )
        let (wrapped, _) = try await manager.upsertServer(
            initial,
            directKeychainEnvSecrets: ["CLEARING_KEY": "clearing_secret_12345"]
        )
        #expect(wrapped.isWrappedByProxy)

        let edited = MCPServerConfig(
            name: "clearing",
            client: .claudeDesktop,
            transport: .stdio(command: "/usr/bin/clearing-mcp", args: ["--v2"]),
            env: wrapped.env,
            enabled: true,
            isWrappedByProxy: false
        )
        let (afterEdit, _) = try await manager.upsertServer(edited, preserveProxyWrap: true)
        #expect(afterEdit.isWrappedByProxy)
        #expect(afterEdit.effectiveArgs == ["--v2"])

        let reloaded = await store.readClient(.claudeDesktop)
        let reloadedClearing = try #require(reloaded.servers.first { $0.name == "clearing" })
        #expect(reloadedClearing.isWrappedByProxy)
        #expect(reloadedClearing.effectiveArgs == ["--v2"])

        let httpSrv = MCPServerConfig(
            name: "switcher",
            client: .cursor,
            transport: .http(url: "https://example.dev/mcp", headers: ["X-Test": "1"], urlFieldName: "serverUrl")
        )
        _ = try await manager.upsertServer(httpSrv)
        let switchedToStdio = MCPServerConfig(
            name: "switcher",
            client: .cursor,
            transport: .stdio(command: "npx", args: ["-y", "local-mcp"])
        )
        _ = try await manager.upsertServer(switchedToStdio)
        let cursorReloaded = await store.readClient(.cursor)
        let reloadedSwitcher = try #require(cursorReloaded.servers.first { $0.name == "switcher" })
        #expect(reloadedSwitcher.transport.displayKind == "stdio")

        let badVSCode = registry.configURL(for: .vsCode)
        try FileManager.default.createDirectory(at: badVSCode.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ broken json".utf8).write(to: badVSCode)

        await #expect(throws: ConfigStoreError.self) {
            _ = try await manager.copyServer(reloadedClearing, to: [.windsurf, .vsCode], overwriteExisting: false)
        }
        let windsurfSnap = await store.readClient(.windsurf)
        #expect(!windsurfSnap.exists)
    }

    @Test("Zero-byte VS Code mcp.json parses cleanly as empty; invalid JSON reports detailed syntax location")
    func emptyConfigAndDetailedParseError() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sb-empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let registry = ClientConfigRegistry(homeDirectory: dir)
        let backups = BackupManager(storageRoot: dir.appendingPathComponent(".switchboard"))
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)

        let vscodeURL = registry.configURL(for: .vsCode)
        try FileManager.default.createDirectory(at: vscodeURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: vscodeURL)

        let emptySnap = await store.readClient(.vsCode)
        #expect(emptySnap.exists == true)
        #expect(emptySnap.parseError == nil)
        #expect(emptySnap.servers.isEmpty)

        // Adding a server into a previously 0-byte file works cleanly.
        let added = MCPServerConfig(
            name: "demo",
            client: .vsCode,
            transport: .stdio(command: "npx", args: ["-y", "demo-mcp"])
        )
        _ = try await store.saveServers([added], for: .vsCode, reason: "Test empty file write")
        let afterWrite = await store.readClient(.vsCode)
        #expect(afterWrite.parseError == nil)
        #expect(afterWrite.servers.map(\.name) == ["demo"])

        // Genuinely malformed JSON surfaces line/column debug description.
        let cursorURL = registry.configURL(for: .cursor)
        try FileManager.default.createDirectory(at: cursorURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{\n  \"mcpServers\": {\n    broken\n  }\n}".utf8).write(to: cursorURL)
        let badSnap = await store.readClient(.cursor)
        let err = try #require(badSnap.parseError)
        #expect(err.lowercased().contains("line") || err.lowercased().contains("around"))
    }
}
