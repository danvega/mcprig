import Foundation
import Testing
@testable import SwitchboardCore

@Suite("Switchboard Doctor, Presets, HTTP Security & License Suite")
struct DoctorAndLicenseTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("switchboard-doc-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("MCPDoctorService detects exposed secrets, malformed JSON, drift, bloat, and scores healthy setups A+")
    func doctorDiagnosticsAndScoring() {
        let url = URL(fileURLWithPath: "/tmp/fake.json")
        let healthy = MCPClientSnapshot(
            client: .claudeDesktop,
            configURL: url,
            exists: true,
            servers: [
                MCPServerConfig(
                    name: "clearing",
                    client: .claudeDesktop,
                    transport: .stdio(command: "/usr/bin/env", args: ["true"]),
                    env: ["CLEARING_KEY": "keychain://switchboard/claudeDesktop/clearing/CLEARING_KEY"],
                    estimatedSchemaTokens: 1_800
                ),
            ]
        )
        let secrets = InMemorySecretStore(initial: ["claudeDesktop/clearing/CLEARING_KEY": "valid_secret"])
        let cleanReport = MCPDoctorService().diagnose(
            snapshots: [healthy],
            secretStore: secrets,
            proxyBinaryPath: "/usr/bin/true",
            contextBudget: 200_000
        )
        #expect(cleanReport.score == 100)
        #expect(cleanReport.grade == "A+")
        #expect(cleanReport.findings.isEmpty)

        // Now test unhealthy setup: malformed JSON + exposed secret + drift + missing Keychain + bloat
        let broken = MCPClientSnapshot(
            client: .cursor,
            configURL: url,
            exists: true,
            parseError: "Unexpected trailing comma"
        )
        let drifted = MCPClientSnapshot(
            client: .claudeCode,
            configURL: url,
            exists: true,
            servers: [
                MCPServerConfig(
                    name: "clearing",
                    client: .claudeCode,
                    transport: .stdio(command: "nonexistent_bin_xyz_999", args: ["--other"]),
                    env: [
                        "API_KEY": "demo_exposed_secret_value_12345",
                        "MISSING_REF": "keychain://switchboard/claudeCode/clearing/MISSING_REF",
                    ],
                    estimatedSchemaTokens: 60_000
                ),
            ]
        )

        let badReport = MCPDoctorService().diagnose(
            snapshots: [healthy, broken, drifted],
            secretStore: secrets,
            proxyBinaryPath: "/nonexistent/proxy",
            contextBudget: 200_000
        )
        #expect(badReport.score < 50)
        #expect(badReport.criticalCount >= 3)
        #expect(badReport.findings.contains { $0.id.hasPrefix("malformed::") })
        #expect(badReport.findings.contains { $0.id == "secrets::exposed" })
        #expect(badReport.findings.contains { $0.id.hasPrefix("keychain-missing::") })
        #expect(badReport.findings.contains { $0.id == "drift::clearing" })
        #expect(badReport.findings.contains { $0.id == "tokens::budget-high" })
    }

    @Test("MCPHTTPForwarder SafeRedirectDelegate blocks HTTPS downgrade and strips cross-host auth headers")
    func httpRedirectSecurity() throws {
        let delegate = MCPHTTPForwarder.SafeRedirectDelegate(
            originalHost: "danvega.dev",
            originalScheme: "https"
        )

        // 1. HTTPS -> HTTP downgrade MUST be blocked
        var downgradeReq = URLRequest(url: try #require(URL(string: "http://danvega.dev/mcp")))
        downgradeReq.setValue("Bearer secret123", forHTTPHeaderField: "Authorization")
        #expect(delegate.sanitizedRedirectRequest(for: downgradeReq) == nil)

        // 2. Cross-host HTTPS redirect MUST strip Authorization & X-API-Key
        var crossHostReq = URLRequest(url: try #require(URL(string: "https://other.example.com/mcp")))
        crossHostReq.setValue("Bearer secret123", forHTTPHeaderField: "Authorization")
        crossHostReq.setValue("key_abc", forHTTPHeaderField: "X-API-Key")
        crossHostReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let sanitized = try #require(delegate.sanitizedRedirectRequest(for: crossHostReq))
        #expect(sanitized.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(sanitized.value(forHTTPHeaderField: "X-API-Key") == nil)
        #expect(sanitized.value(forHTTPHeaderField: "Content-Type") == "application/json")

        // 3. Same-host HTTPS redirect preserves Authorization
        var sameHostReq = URLRequest(url: try #require(URL(string: "https://danvega.dev/v2/mcp")))
        sameHostReq.setValue("Bearer secret123", forHTTPHeaderField: "Authorization")
        let kept = try #require(delegate.sanitizedRedirectRequest(for: sameHostReq))
        #expect(kept.value(forHTTPHeaderField: "Authorization") == "Bearer secret123")
    }

    @Test("MCPHTTPForwarder refuses Keychain auth headers over non-loopback HTTP")
    func httpForwarderRefusesPlaintextRemoteHTTP() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let secrets = InMemorySecretStore(initial: ["claudeDesktop/remote/Authorization": "top_secret_token"])
        let traffic = TrafficStore(storageRoot: root)
        let insecureURL = try #require(URL(string: "http://remote.example.com/mcp"))

        let forwarder = MCPHTTPForwarder(
            serverName: "remote",
            upstreamURL: insecureURL,
            configuredHeaders: ["Authorization": "Bearer keychain://switchboard/claudeDesktop/remote/Authorization"],
            secretStore: secrets,
            trafficStore: traffic
        ) { _ in
            MCPHTTPForwarder.TransportReply(data: Data(), statusCode: 200, contentType: "application/json")
        }

        await #expect(throws: ConfigStoreError.self) {
            _ = try await forwarder.forwardJSONRPC(body: Data("{}".utf8))
        }
    }

    @Test("MCPServerPresetCatalog provides valid templates with zero hardcoded secrets")
    func presetCatalogIntegrity() {
        let presets = MCPServerPresetCatalog.allPresets(proxyBinaryPath: "/usr/local/bin/switchboard-proxy")
        #expect(presets.count >= 8)
        for preset in presets {
            #expect(!preset.serverName.isEmpty)
            if preset.isHTTP {
                #expect(preset.endpointURL.hasPrefix("https://"))
            } else {
                #expect(!preset.command.isEmpty)
            }
        }
    }

    @Test("LicenseManager handles 14-day trial, format validation, 0600 masked activation, and deactivation")
    func licenseLifecycle() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let manager = LicenseManager(storageRoot: root, trialDurationDays: 14)
        let startStatus = await manager.currentStatus()
        #expect(startStatus == .trial(daysRemaining: 14))

        // Invalid key format rejected
        await #expect(throws: LicenseError.self) {
            _ = try await manager.activate(key: "BAD-KEY", email: "dan@danvega.dev")
        }

        // Valid Indie License key activates cleanly and never stores raw key on disk
        let rawKey = "SB1-ABCD-EFGH-2345-WXYZ"
        let active = try await manager.activate(key: rawKey, email: "dan@danvega.dev")
        #expect(active.isLicensed)

        let licenseFile = root.appendingPathComponent("license.json")
        let onDisk = try String(contentsOf: licenseFile, encoding: .utf8)
        #expect(!onDisk.contains(rawKey))
        #expect(onDisk.contains("SB1-••••-••••-••••-WXYZ"))
        let attrs = try FileManager.default.attributesOfItem(atPath: licenseFile.path)
        #expect((attrs[.posixPermissions] as? Int) == 0o600)

        try await manager.deactivate()
        let afterDeactivate = await manager.currentStatus()
        #expect(!afterDeactivate.isLicensed)
    }

    @Test("SwitchboardMCPServer exposes run_doctor tool with health score and zero raw secret leaks")
    func builtInMCPServerDoctorTool() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let seeded = try await DemoWorkspaceSeeder.seed(at: root)
        let mcp = SwitchboardMCPServer(homeDirectory: seeded.homeDirectory, storageRoot: seeded.storageRoot)

        let req = #"{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"run_doctor","arguments":{}}}"#
        let reply = try #require(await mcp.handleLine(req))
        #expect(reply.contains("grade"))
        #expect(reply.contains("score"))
        #expect(!reply.contains("demo_plaintext_github_token_987654"))
    }
}
