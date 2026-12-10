import Foundation
@testable import MCPRigCore
import Testing

private final class LiveAuthSandbox: @unchecked Sendable {
    // SAFETY: Process lifecycle is strictly scoped to test start() -> stop() with immutable baseURL after start().
    let process: Process
    let baseURL: String
    let sampleBearerJWT: String
    let readyFile: URL

    init() async throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let scriptURL = repoRoot.appendingPathComponent("scripts/auth-sandbox-server.py")
        guard FileManager.default.fileExists(atPath: scriptURL.path) else {
            throw MCPInspectorError.invalidTarget("Missing auth sandbox script at \(scriptURL.path)")
        }

        let tmpReady = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcprig-auth-sandbox-\(UUID().uuidString).json")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        proc.arguments = [
            scriptURL.path,
            "--host", "127.0.0.1",
            "--port", "0",
            "--quiet",
            "--ready-file", tmpReady.path,
        ]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()

        self.process = proc
        self.readyFile = tmpReady

        var parsed: [String: String]?
        for _ in 0..<80 {
            if let data = try? Data(contentsOf: tmpReady),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: String],
               json["base_url"] != nil {
                parsed = json
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard let info = parsed,
              let url = info["base_url"],
              let jwt = info["sample_bearer_jwt"] else {
            proc.terminate()
            try? FileManager.default.removeItem(at: tmpReady)
            throw MCPInspectorError.timedOut("Local auth sandbox server startup")
        }
        self.baseURL = url
        self.sampleBearerJWT = jwt
    }

    func stop() {
        if process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
        try? FileManager.default.removeItem(at: readyFile)
    }
}

@Suite("Playground Live Auth Integration Suite")
struct PlaygroundAuthIntegrationTests {
    private struct PKCERequest {
        let authEP: URL
        let tokenEP: URL
        let clientID: String
        var registrationURL: URL?
        let resource: String
        var autoApproveMode: String = "1"
    }

    private func runLoopbackPKCE(
        debugger: MCPOAuthDebugger,
        request: PKCERequest
    ) async throws -> (tokens: OAuthTokenSet, step: OAuthStepLog) {
        let callbackServer = try LoopbackOAuthCallbackServer()
        var resolvedClientID = request.clientID
        if let registrationURL = request.registrationURL {
            let (dcrID, step3) = try await debugger.registerDynamicClient(
                registrationURL: registrationURL,
                redirectURI: callbackServer.redirectURI
            )
            #expect(step3.status == .passed)
            #expect(dcrID.hasPrefix("dcr-"))
            resolvedClientID = dcrID
        }
        let pkce = MCPOAuthDebugger.generatePKCE()
        let state = MCPOAuthDebugger.generateState()
        let authURL = try #require(
            MCPOAuthDebugger.buildAuthorizationURL(
                authorizationEndpoint: request.authEP,
                clientID: resolvedClientID,
                redirectURI: callbackServer.redirectURI,
                scope: "mcp:tools mcp:read",
                resource: request.resource,
                pkce: pkce,
                state: state
            )
        )
        let autoURL = try #require(URL(string: "\(authURL.absoluteString)&auto_approve=\(request.autoApproveMode)"))
        async let callbackWait = callbackServer.waitForCallback(timeoutSeconds: 10)
        let (_, resp) = try await URLSession.shared.data(from: autoURL)
        #expect((resp as? HTTPURLResponse)?.statusCode == 200)
        let callback = try await callbackWait
        #expect(callback.state == state)

        return try await debugger.exchangeAuthorizationCode(
            tokenEndpoint: request.tokenEP,
            code: callback.code,
            redirectURI: callbackServer.redirectURI,
            clientID: resolvedClientID,
            clientSecret: nil,
            codeVerifier: pkce.verifier,
            resource: request.resource
        )
    }

    @Test("Bearer Token auth works with Keychain injection, opaque token, JWT audience check, and rejects unauthenticated calls")
    func bearerTokenLiveFlow() async throws {
        let sandbox = try await LiveAuthSandbox()
        defer { sandbox.stop() }
        let endpoint = "\(sandbox.baseURL)/mcp/bearer"

        await #expect(throws: MCPInspectorError.self) {
            _ = try await MCPInspectorSession().connect(
                target: InspectorTarget(name: "Bearer Unauth", transport: .http, url: endpoint),
                secretStore: InMemorySecretStore()
            )
        }

        let store = InMemorySecretStore(initial: ["sandbox/BEARER": "mcprig-bearer-token"])
        let opaqueTarget = InspectorTarget(
            name: "Bearer Opaque",
            transport: .http,
            url: endpoint,
            headers: ["Authorization": "Bearer keychain://mcprig/sandbox/BEARER"]
        )
        let session = MCPInspectorSession()
        let outcome = try await session.connect(target: opaqueTarget, secretStore: store)
        #expect(outcome.tools.contains { $0.name == "whoami" })

        let whoami = try await session.callTool(name: "whoami", argumentsJSON: "{}")
        #expect(whoami.succeeded == true)
        #expect(whoami.blocks.first?.text?.contains("\"auth_mode\": \"bearerToken\"") == true)
        #expect(whoami.blocks.first?.text?.contains("\"credential_format\": \"opaque\"") == true)
        for entry in await session.currentWireEntries() {
            #expect(!entry.payload.contains("mcprig-bearer-token"))
        }

        let claims = try #require(
            MCPOAuthDebugger.decodeJWTClaims(token: sandbox.sampleBearerJWT, expectedResource: endpoint)
        )
        #expect(claims.audienceMatchesTarget == true)
        #expect(claims.lintWarnings.isEmpty)

        let jwtSession = MCPInspectorSession()
        let jwtTarget = InspectorTarget(
            name: "Bearer JWT",
            transport: .http,
            url: endpoint,
            headers: ["Authorization": "Bearer \(sandbox.sampleBearerJWT)"]
        )
        _ = try await jwtSession.connect(target: jwtTarget, secretStore: InMemorySecretStore())
        let jwtWhoami = try await jwtSession.callTool(name: "whoami", argumentsJSON: "{}")
        #expect(jwtWhoami.blocks.first?.text?.contains("\"credential_format\": \"jwt\"") == true)
    }

    @Test("API Key Header and HTTP Basic Auth authenticate live and reject invalid credentials")
    func apiKeyAndBasicAuthLiveFlow() async throws {
        let sandbox = try await LiveAuthSandbox()
        defer { sandbox.stop() }

        let apiKeyURL = "\(sandbox.baseURL)/mcp/apikey"
        await #expect(throws: MCPInspectorError.self) {
            _ = try await MCPInspectorSession().connect(
                target: InspectorTarget(name: "Bad Key", transport: .http, url: apiKeyURL, headers: ["X-API-Key": "wrong"]),
                secretStore: InMemorySecretStore()
            )
        }
        let apiSession = MCPInspectorSession()
        _ = try await apiSession.connect(
            target: InspectorTarget(
                name: "Sandbox API Key",
                transport: .http,
                url: apiKeyURL,
                headers: ["X-API-Key": "mcprig-test-key"]
            ),
            secretStore: InMemorySecretStore()
        )
        let apiWhoami = try await apiSession.callTool(name: "whoami", argumentsJSON: "{}")
        #expect(apiWhoami.blocks.first?.text?.contains("\"auth_mode\": \"apiKeyHeader\"") == true)

        let basicURL = "\(sandbox.baseURL)/mcp/basic"
        let badCreds = Data("admin:wrong".utf8).base64EncodedString()
        await #expect(throws: MCPInspectorError.self) {
            _ = try await MCPInspectorSession().connect(
                target: InspectorTarget(
                    name: "Bad Basic",
                    transport: .http,
                    url: basicURL,
                    headers: ["Authorization": "Basic \(badCreds)"]
                ),
                secretStore: InMemorySecretStore()
            )
        }
        let goodCreds = Data("admin:secret".utf8).base64EncodedString()
        let basicSession = MCPInspectorSession()
        _ = try await basicSession.connect(
            target: InspectorTarget(
                name: "Sandbox Basic",
                transport: .http,
                url: basicURL,
                headers: ["Authorization": "Basic \(goodCreds)"]
            ),
            secretStore: InMemorySecretStore()
        )
        let basicWhoami = try await basicSession.callTool(name: "whoami", argumentsJSON: "{}")
        #expect(basicWhoami.blocks.first?.text?.contains("\"auth_mode\": \"basicAuth\"") == true)
        #expect(basicWhoami.blocks.first?.text?.contains("\"subject\": \"admin\"") == true)
    }

    @Test("Full OAuth 2.1 Authorization Code + PKCE (S256) flow with RFC 9728, 8414, 7591 DCR, and LoopbackOAuthCallbackServer")
    func oauth2PKCELiveFlow() async throws {
        let sandbox = try await LiveAuthSandbox()
        defer { sandbox.stop() }

        let debugger = MCPOAuthDebugger()
        let mcpURL = try #require(URL(string: "\(sandbox.baseURL)/mcp/oauth-pkce"))
        let (prm, step1) = try await debugger.discoverProtectedResource(mcpURL: mcpURL)
        #expect(step1.status == .passed)
        #expect(prm.resource == mcpURL.absoluteString)

        let issuerURL = try #require(prm.authorizationServers.first.flatMap(URL.init(string:)))
        let (asMeta, step2) = try await debugger.discoverAuthorizationServer(issuerURL: issuerURL)
        #expect(step2.status == .passed)
        #expect(asMeta.codeChallengeMethodsSupported.contains("S256"))

        let authEP = try #require(asMeta.authorizationEndpoint.flatMap(URL.init(string:)))
        let tokenEP = try #require(asMeta.tokenEndpoint.flatMap(URL.init(string:)))
        let regEP = try #require(asMeta.registrationEndpoint.flatMap(URL.init(string:)))

        let (tokens, step5) = try await runLoopbackPKCE(
            debugger: debugger,
            request: PKCERequest(
                authEP: authEP,
                tokenEP: tokenEP,
                clientID: "",
                registrationURL: regEP,
                resource: prm.resource ?? mcpURL.absoluteString
            )
        )
        #expect(step5.status == .passed)

        let claims = try #require(
            MCPOAuthDebugger.decodeJWTClaims(token: tokens.accessToken, expectedResource: mcpURL.absoluteString)
        )
        #expect(claims.audienceMatchesTarget == true)
        #expect(claims.lintWarnings.isEmpty)

        let session = MCPInspectorSession()
        _ = try await session.connect(
            target: InspectorTarget(
                name: "Sandbox PKCE",
                transport: .http,
                url: mcpURL.absoluteString,
                headers: ["Authorization": "Bearer \(tokens.accessToken)"]
            ),
            secretStore: InMemorySecretStore()
        )
        let whoami = try await session.callTool(name: "whoami", argumentsJSON: "{}")
        #expect(whoami.blocks.first?.text?.contains("\"auth_mode\": \"oauth2PKCE\"") == true)
        let scopeCheck = try await session.callTool(name: "check_scope", argumentsJSON: #"{"required_scope":"mcp:tools"}"#)
        #expect(scopeCheck.blocks.first?.text?.contains("\"authorized\": true") == true)
    }

    @Test("OAuth 2.1 Client Credentials (M2M) handles special-character secrets and connects live")
    func oauth2ClientCredentialsLiveFlow() async throws {
        let sandbox = try await LiveAuthSandbox()
        defer { sandbox.stop() }

        let debugger = MCPOAuthDebugger()
        let mcpURL = try #require(URL(string: "\(sandbox.baseURL)/mcp/oauth-m2m"))
        let (prm, _) = try await debugger.discoverProtectedResource(mcpURL: mcpURL)
        let issuerURL = try #require(prm.authorizationServers.first.flatMap(URL.init(string:)))
        let (asMeta, _) = try await debugger.discoverAuthorizationServer(issuerURL: issuerURL)
        let tokenEP = try #require(asMeta.tokenEndpoint.flatMap(URL.init(string:)))

        let (tokens, step) = try await debugger.requestClientCredentialsToken(
            tokenEndpoint: tokenEP,
            clientID: "mcprig-special-client",
            clientSecret: "sec+ret&with=chars",
            scope: "mcp:tools",
            resource: mcpURL.absoluteString
        )
        #expect(step.status == .passed)

        let claims = try #require(
            MCPOAuthDebugger.decodeJWTClaims(token: tokens.accessToken, expectedResource: mcpURL.absoluteString)
        )
        #expect(claims.audienceMatchesTarget == true)
        #expect(claims.subject == "svc:mcprig-special-client")

        let session = MCPInspectorSession()
        _ = try await session.connect(
            target: InspectorTarget(
                name: "Sandbox M2M",
                transport: .http,
                url: mcpURL.absoluteString,
                headers: ["Authorization": "Bearer \(tokens.accessToken)"]
            ),
            secretStore: InMemorySecretStore()
        )
        let whoami = try await session.callTool(name: "whoami", argumentsJSON: "{}")
        #expect(whoami.blocks.first?.text?.contains("\"auth_mode\": \"oauth2ClientCredentials\"") == true)
    }

    @Test("OAuth misconfiguration diagnostics catch trailing-slash resource mismatch, wrong JWT aud, and expired tokens")
    func oauthFailureAndWarningDiagnostics() async throws {
        let sandbox = try await LiveAuthSandbox()
        defer { sandbox.stop() }

        let debugger = MCPOAuthDebugger()
        let badAudURL = try #require(URL(string: "\(sandbox.baseURL)/mcp/oauth-bad-aud"))
        let (prm, step1) = try await debugger.discoverProtectedResource(mcpURL: badAudURL)
        #expect(step1.status == .warning)
        #expect(step1.warnings.contains { $0.contains("Trailing-slash mismatch") })

        let issuerURL = try #require(prm.authorizationServers.first.flatMap(URL.init(string:)))
        let (asMeta, _) = try await debugger.discoverAuthorizationServer(issuerURL: issuerURL)
        let authEP = try #require(asMeta.authorizationEndpoint.flatMap(URL.init(string:)))
        let tokenEP = try #require(asMeta.tokenEndpoint.flatMap(URL.init(string:)))

        let (badAudTokens, _) = try await runLoopbackPKCE(
            debugger: debugger,
            request: PKCERequest(
                authEP: authEP,
                tokenEP: tokenEP,
                clientID: "mcprig-pkce-client",
                resource: badAudURL.absoluteString
            )
        )
        let badClaims = try #require(
            MCPOAuthDebugger.decodeJWTClaims(token: badAudTokens.accessToken, expectedResource: badAudURL.absoluteString)
        )
        #expect(badClaims.audienceMatchesTarget == false)
        #expect(badClaims.lintWarnings.contains { $0.contains("does not match MCP URL") })

        let pkceURL = "\(sandbox.baseURL)/mcp/oauth-pkce"
        let (expiredTokens, _) = try await runLoopbackPKCE(
            debugger: debugger,
            request: PKCERequest(
                authEP: authEP,
                tokenEP: tokenEP,
                clientID: "mcprig-pkce-client",
                resource: pkceURL,
                autoApproveMode: "expired"
            )
        )
        let expClaims = try #require(
            MCPOAuthDebugger.decodeJWTClaims(token: expiredTokens.accessToken, expectedResource: pkceURL)
        )
        #expect(expClaims.lintWarnings.contains { $0.contains("expired") })

        await #expect(throws: MCPInspectorError.self) {
            _ = try await MCPInspectorSession().connect(
                target: InspectorTarget(
                    name: "Expired Token",
                    transport: .http,
                    url: pkceURL,
                    headers: ["Authorization": "Bearer \(expiredTokens.accessToken)"]
                ),
                secretStore: InMemorySecretStore()
            )
        }
    }
}
