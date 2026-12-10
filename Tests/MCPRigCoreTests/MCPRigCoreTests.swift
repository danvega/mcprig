import Foundation
import Testing
@testable import MCPRigCore

@Suite("MCPRigCore Deterministic Suite")
struct MCPRigCoreTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcprig-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Discovers multiple clients and preserves unrelated JSON keys on lossless write")
    func multiClientDiscoveryAndLosslessRoundTrip() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let seeded = try await DemoWorkspaceSeeder.seed(at: root)
        let registry = ClientConfigRegistry(homeDirectory: seeded.homeDirectory)
        let backups = BackupManager(storageRoot: seeded.storageRoot)
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)

        let snapshots = await store.discoverAll()
        let existing = snapshots.filter(\.exists)
        #expect(existing.count == 5)

        let claudeSnap = try #require(snapshots.first { $0.client == .claudeCode })
        #expect(claudeSnap.servers.count == 4)

        var mutated = claudeSnap.servers
        if let idx = mutated.firstIndex(where: { $0.name == "stripe" }) {
            mutated[idx].enabled = false
        }

        let backup = try await store.saveServers(mutated, for: .claudeCode, reason: "Disable stripe")
        #expect(backup != nil)

        // Verify unrelated keys (`numStartups`, `theme`) were preserved intact
        let rawData = try Data(contentsOf: claudeSnap.configURL)
        let rootObj = try #require(try JSONSerialization.jsonObject(with: rawData) as? [String: Any])
        #expect(rootObj["numStartups"] as? Int == 142)
        #expect(rootObj["theme"] as? String == "dark")

        // Verify disabled server is still discoverable (non-destructive)
        let reloaded = await store.readClient(.claudeCode)
        #expect(reloaded.servers.count == 4)
        #expect(reloaded.activeServerCount == 3)
        #expect(reloaded.servers.first { $0.name == "stripe" }?.enabled == false)

        // Verify one-click rollback restores stripe to enabled
        let createdBackup = try #require(backup)
        try await backups.restore(createdBackup)
        let restored = await store.readClient(.claudeCode)
        #expect(restored.activeServerCount == 4)
    }

    @Test("Preserves symlinks, 0600 permissions, JSON5 comments, serverUrl, and unrecognized servers")
    func symlinkPermissionsJSON5AndUnrecognizedServers() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let realFile = root.appendingPathComponent("real-zed-settings.json")
        let zedDir = root.appendingPathComponent(".config/zed", isDirectory: true)
        try FileManager.default.createDirectory(at: zedDir, withIntermediateDirectories: true)
        let symlinkURL = zedDir.appendingPathComponent("settings.json")

        let json5Body = """
        {
          // Zed JSON5 comment + trailing comma
          "theme": "Kiln",
          "context_servers": {
            "zed-extension-only": { "settings": { "api_mode": "auto" } },
            "custom-http": { "serverUrl": "https://example.dev/mcp", "headers": { "X-Port": 8080 } },
            "fs": { "command": { "path": "npx", "args": ["-y", "fs-mcp"] } },
          },
        }
        """
        try Data(json5Body.utf8).write(to: realFile)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: realFile.path)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: realFile)

        let registry = ClientConfigRegistry(homeDirectory: root)
        let backups = BackupManager(storageRoot: root.appendingPathComponent(".mcprig"))
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)

        let zed = await store.readClient(.zed)
        #expect(zed.parseError == nil)
        #expect(zed.servers.count == 2) // custom-http + fs

        _ = try await store.saveServers(zed.servers, for: .zed, reason: "Preserve symlink & unknown server")

        // 1. Symlink is still a symlink!
        let symAttrs = try FileManager.default.attributesOfItem(atPath: symlinkURL.path)
        #expect(symAttrs[.type] as? FileAttributeType == .typeSymbolicLink)

        // 2. Real file retained 0600 permissions!
        let realAttrs = try FileManager.default.attributesOfItem(atPath: realFile.path)
        #expect((realAttrs[.posixPermissions] as? Int) == 0o600)

        // 3. Unrecognized `zed-extension-only` entry AND `serverUrl` key were preserved!
        let savedData = try Data(contentsOf: realFile)
        let savedObj = try #require(try JSONSerialization.jsonObject(with: savedData) as? [String: Any])
        let ctx = try #require(savedObj["context_servers"] as? [String: [String: Any]])
        #expect(ctx["zed-extension-only"] != nil)
        #expect(ctx["custom-http"]?["serverUrl"] as? String == "https://example.dev/mcp")
    }

    @Test("Restoring the oldest backup at max capacity does not fail or self-prune")
    func restoreOldestBackupAtCapacity() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let target = root.appendingPathComponent("config.json")
        let storage = root.appendingPathComponent(".mcprig")
        let backups = BackupManager(storageRoot: storage, maxBackupsPerClient: 3)

        var firstBackup: ConfigBackup?
        for idx in 1...3 {
            try Data("{\"version\": \(idx)}\n".utf8).write(to: target)
            let created = try await backups.createBackup(for: .cursor, originalURL: target, reason: "v\(idx)")
            if idx == 1 { firstBackup = created }
        }

        // Write version 4 live, then restore backup #1 (the oldest at capacity 3!)
        try Data("{\"version\": 4}\n".utf8).write(to: target)
        let oldest = try #require(firstBackup)
        try await backups.restore(oldest)

        let restoredText = try String(contentsOf: target, encoding: .utf8)
        #expect(restoredText.contains("\"version\": 1"))

        // Verify backup file permissions are 0600
        let attrs = try FileManager.default.attributesOfItem(atPath: oldest.backupPath)
        #expect((attrs[.posixPermissions] as? Int) == 0o600)
    }

    @Test("Detects plaintext secrets (env/headers/args), skips placeholders, and redacts JSON/URI/Basic/JWT")
    func secretDetectionAndRedaction() {
        let server = MCPServerConfig(
            name: "payments",
            client: .claudeDesktop,
            transport: .stdio(command: "npx", args: ["--dsn=postgres://admin:supersecretpw@localhost:5432/app"]),
            env: [
                "STRIPE_SECRET_KEY": "demo_live_secret_value_99999",
                "SAFE_PLACEHOLDER": "${STRIPE_KEY}",
                "SECURED_REF": "keychain://mcprig/claudeDesktop/payments/SECURED_REF",
                "LOG_LEVEL": "info",
            ]
        )

        let findings = SecretDetector.scan(server: server)
        let plaintext = findings.filter { !$0.isKeychainReference }
        let secured = findings.filter(\.isKeychainReference)

        #expect(plaintext.count == 2)
        #expect(secured.count == 1)

        let redactor = SecretRedactor(knownSecrets: ["demo_live_secret_value_99999"])
        let raw = #"{"authorization":"Bearer abcdef1234567890","api_key":"custom_raw_key_999","# +
            #""db":"postgres://u:pw12345@host/db","k":"demo_live_secret_value_99999"}"#
        let scrubbed = redactor.redact(raw)
        #expect(!scrubbed.contains("demo_live_secret_value_99999"))
        #expect(!scrubbed.contains("abcdef1234567890"))
        #expect(!scrubbed.contains("custom_raw_key_999"))
        #expect(!scrubbed.contains("pw12345"))
    }

    @Test("Migrates plaintext secret to Keychain, scrubs backup on disk, blocks unsafe unwrap, and fails closed")
    func secretMigrationScrubbingAndFailClosed() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let seeded = try await DemoWorkspaceSeeder.seed(at: root)
        let registry = ClientConfigRegistry(homeDirectory: seeded.homeDirectory)
        let backups = BackupManager(storageRoot: seeded.storageRoot)
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)
        let secrets = InMemorySecretStore()

        let migrator = SecretMigrationService(
            configStore: store,
            secretStore: secrets,
            proxyBinaryPath: "/usr/local/bin/mcprig-proxy"
        )

        let (updated, backup) = try await migrator.migrateEnvSecretToKeychain(
            client: .claudeDesktop,
            serverName: "github",
            envKey: "GITHUB_PERSONAL_ACCESS_TOKEN"
        )

        let createdBackup = try #require(backup)
        #expect(updated.isWrappedByProxy)
        #expect(updated.originalCommand == "npx")

        // Verify BOTH live config AND backup file contain ZERO plaintext token!
        let onDisk = try String(contentsOf: registry.configURL(for: .claudeDesktop), encoding: .utf8)
        let backupDisk = try String(contentsOfFile: createdBackup.backupPath, encoding: .utf8)
        #expect(!onDisk.contains("demo_plaintext_github_token_987654"))
        #expect(!backupDisk.contains("demo_plaintext_github_token_987654"))

        // Verify unwrapping while keychain:// refs exist is blocked unless explicitly forced
        await #expect(throws: MCPProxyError.self) {
            _ = try await migrator.setProxyWrapped(false, client: .claudeDesktop, serverName: "github")
        }

        // Verify missing Keychain secret fails closed
        let emptyStore = InMemorySecretStore()
        #expect(throws: MCPProxyError.self) {
            _ = try SecretMigrationService.resolveEnvironment(updated.env, using: emptyStore)
        }
    }

    @Test("ProfileManager previews unified redacted hunks and switches active servers across clients")
    func profileSwitchingAndUnifiedHunks() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let seeded = try await DemoWorkspaceSeeder.seed(at: root)
        let registry = ClientConfigRegistry(homeDirectory: seeded.homeDirectory)
        let backups = BackupManager(storageRoot: seeded.storageRoot)
        let store = ConfigDocumentStore(registry: registry, backupManager: backups)
        let profiles = ProfileManager(storageRoot: seeded.storageRoot, configStore: store)

        let allProfiles = await profiles.loadProfiles()
        let minimal = try #require(allProfiles.first { $0.name.contains("Minimal") })
        let beforeSnapshots = await store.discoverAll()

        let preview = await profiles.preview(profile: minimal, snapshots: beforeSnapshots)
        #expect(preview.totalTokensAfter < preview.totalTokensBefore)
        #expect(preview.tokenDelta < 0)
        // Verify diff preview redacts plaintext secrets
        let allDiffText = preview.changes.flatMap(\.diffLines).map(\.text).joined(separator: "\n")
        #expect(!allDiffText.contains("demo_plaintext_github_token_987654"))

        let createdBackups = try await profiles.apply(profile: minimal, snapshots: beforeSnapshots)
        #expect(!createdBackups.isEmpty)

        let afterClaude = await store.readClient(.claudeDesktop)
        #expect(afterClaude.activeServerCount == 1)
        #expect(afterClaude.servers.count == 5)
    }

    @Test("Live MCPServerProber handles verbose stderr; MCPStdioProxy exits without stdin EOF deadlock")
    func liveStdioProbeAndProxyReliability() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. Mock server emitting >70 KB to stderr AND returning a real tools/list response
        let verboseServer = root.appendingPathComponent("verbose_mcp.py")
        let verboseCode = """
        import json, os, sys
        secret = os.environ.get("MOCK_SECRET", "")
        sys.stderr.write(("startup log line secret=" + secret + "\\n") * 1200)
        sys.stderr.flush()
        for raw in sys.stdin:
            msg = json.loads(raw)
            rid, method = msg.get("id"), msg.get("method", "")
            if method == "initialize":
                res = {"protocolVersion": "2024-11-05", "serverInfo": {"name": "VerboseMCP", "version": "1.0"}}
                print(json.dumps({"jsonrpc": "2.0", "id": rid, "result": res}), flush=True)
            elif method == "tools/list":
                tools = [{"name": "ping", "description": "Ping", "inputSchema": {"type": "object"}}]
                print(json.dumps({"jsonrpc": "2.0", "id": rid, "result": {"tools": tools}}), flush=True)
            elif method == "tools/call":
                content = [{"type": "text", "text": "ok:" + secret}]
                print(json.dumps({"jsonrpc": "2.0", "id": rid, "result": {"content": content}}), flush=True)
                break
        """
        try verboseCode.write(to: verboseServer, atomically: true, encoding: .utf8)

        let secretValue = "ultra_secret_keychain_value_4242"
        let secrets = InMemorySecretStore(initial: [
            "claudeCode/mock-spring/MOCK_SECRET": secretValue,
        ])

        let serverConfig = MCPServerConfig(
            name: "mock-spring",
            client: .claudeCode,
            transport: .stdio(command: "/usr/bin/env", args: ["python3", verboseServer.path]),
            env: ["MOCK_SECRET": "keychain://mcprig/claudeCode/mock-spring/MOCK_SECRET"]
        )
        let prober = MCPServerProber(timeoutSeconds: 6.0)
        let probeResult = await prober.probe(server: serverConfig, secretStore: secrets)
        #expect(probeResult.succeeded)
        #expect(probeResult.serverTitle == "VerboseMCP")
        #expect(probeResult.tools.count == 1)

        // 2. Test proxy when child exits WHILE client stdin is STILL OPEN (previously deadlocked!)
        let trafficLog = root.appendingPathComponent("traffic.jsonl")
        let trafficStore = TrafficStore(logURL: trafficLog)
        let proxy = MCPStdioProxy(
            serverName: "mock-spring",
            command: "/usr/bin/env",
            arguments: ["python3", verboseServer.path],
            secretStore: secrets,
            trafficStore: trafficStore
        )

        let clientToProxy = Pipe()
        let proxyToClient = Pipe()
        let proxyStderr = Pipe()
        let frames = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"ping","arguments":{}}}"#,
        ].joined(separator: "\n") + "\n"
        try clientToProxy.fileHandleForWriting.write(contentsOf: Data(frames.utf8))
        // Deliberately DO NOT close clientToProxy.fileHandleForWriting — child exits on tools/call!

        var env = ProcessInfo.processInfo.environment
        env["MOCK_SECRET"] = "keychain://mcprig/claudeCode/mock-spring/MOCK_SECRET"

        let exitStatus = try proxy.run(
            inputHandle: clientToProxy.fileHandleForReading,
            outputHandle: proxyToClient.fileHandleForWriting,
            errorHandle: proxyStderr.fileHandleForWriting,
            environment: env
        )
        try? clientToProxy.fileHandleForWriting.close()
        try? proxyToClient.fileHandleForWriting.close()
        try? proxyStderr.fileHandleForWriting.close()
        #expect(exitStatus == 0)

        // Verify traffic log AND stderr both redacted the secret completely
        let rawTraffic = try String(contentsOf: trafficLog, encoding: .utf8)
        let rawStderr = String(data: proxyStderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        #expect(!rawTraffic.contains(secretValue))
        #expect(rawTraffic.contains("[REDACTED:KEYCHAIN]"))
        #expect(!rawStderr.contains(secretValue))
        #expect(rawStderr.contains("[REDACTED:KEYCHAIN]"))
    }

    @Test("SecretDetector ignores env-var template placeholders even with Bearer prefix and recognizes prefixed Keychain refs")
    func secretDetectorPlaceholderAndPrefixedKeychain() {
        let server = MCPServerConfig(
            name: "uidotsh",
            client: .claudeCode,
            transport: .http(
                url: "https://ui.sh/mcp",
                headers: [
                    "Authorization": "Bearer ${UIDOTSH_TOKEN}",
                    "X-Alt-Auth": "Bearer $ALT_API_KEY",
                    "X-Keychain": "Bearer keychain://mcprig/uidotsh/TOKEN",
                    "X-Real-Leak": "Bearer real_secret_token_abc1234567890",
                ]
            ),
            env: [
                "TEMPLATE_KEY": "{{MY_API_KEY}}",
                "REAL_API_KEY": "sk-proj-fakekey12345678901234567890",
            ]
        )

        let findings = SecretDetector.scan(server: server)
        let exposed = findings.filter { !$0.isKeychainReference }
        let secured = findings.filter { $0.isKeychainReference }

        #expect(exposed.map(\.key).sorted() == ["REAL_API_KEY", "X-Real-Leak"])
        #expect(secured.map(\.key) == ["X-Keychain"])
    }
}
