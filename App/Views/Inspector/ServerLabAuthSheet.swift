import AppKit
import SwitchboardCore
import SwiftUI

/// Native Auth & Visual OAuth 2.1 / PKCE (S256) / RFC 9728 / RFC 8414 / JWT Claims Debugger for Server Lab.
struct ServerLabAuthSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var authMode: ServerLabAuthMode = .none
    @State private var bearerToken: String = ""
    @State private var apiKeyHeaderName: String = "X-API-Key"
    @State private var apiKeyValue: String = ""
    @State private var basicUser: String = ""
    @State private var basicPass: String = ""

    // OAuth 2.1 Debugger state
    @State private var clientID: String = ""
    @State private var clientSecret: String = ""
    @State private var scope: String = ""
    @State private var tokenEndpointManual: String = ""
    @State private var isRunningOAuth = false
    @State private var oauthError: String?
    @State private var steps: [OAuthStepLog] = []
    @State private var decodedJWT: DecodedJWTClaims?

    private let debugger = MCPOAuthDebugger()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Server Lab Authentication & OAuth 2.1 Debugger")
                        .font(.title3.weight(.semibold))
                    Text("Configure headers, trace RFC 9728 / PKCE handshakes, and inspect JWT audience claims.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            HStack(spacing: 10) {
                Text("Authentication Mode")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("Authentication Mode", selection: $authMode) {
                    ForEach(ServerLabAuthMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 220, alignment: .leading)
                Spacer()
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    authModeForm
                    if let oauthError {
                        Label(oauthError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
                    }
                    if !steps.isEmpty {
                        oauthStepsSection
                    }
                    if let jwt = decodedJWT {
                        jwtClaimsSection(jwt)
                    }
                }
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Apply Auth to Target") {
                    applyAuthToTarget()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 680, height: 560)
        .onAppear(perform: loadExisting)
    }
    @ViewBuilder
    private var authModeForm: some View {
        switch authMode {
        case .none:
            Text("No Authorization header will be sent to the MCP server.")
                .font(.callout)
                .foregroundStyle(.secondary)
        case .bearerToken:
            VStack(alignment: .leading, spacing: 8) {
                Text("Bearer Token (supports keychain://switchboard/...)").font(.caption.weight(.semibold))
                SecureField("Paste JWT / Bearer token or keychain:// reference", text: $bearerToken)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .onChange(of: bearerToken) { _, newVal in
                        decodedJWT = MCPOAuthDebugger.decodeJWTClaims(
                            token: newVal,
                            expectedResource: appState.inspector.activeTarget.url
                        )
                    }
            }
        case .apiKeyHeader:
            HStack(spacing: 8) {
                TextField("Header Name", text: $apiKeyHeaderName)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .frame(width: 170)
                SecureField("API Key or keychain:// reference", text: $apiKeyValue)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
            }
        case .basicAuth:
            HStack(spacing: 8) {
                TextField("Username", text: $basicUser)
                    .textFieldStyle(.roundedBorder)
                SecureField("Password", text: $basicPass)
                    .textFieldStyle(.roundedBorder)
            }
        case .oauth2PKCE:
            oauthPKCEControls
        case .oauth2ClientCredentials:
            oauthClientCredsControls
        }
    }

    private var oauthPKCEControls: some View {
        GroupBox("OAuth 2.1 Authorization Code + PKCE (S256)") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Client ID (leave blank for Dynamic Registration)", text: $clientID).textFieldStyle(.roundedBorder)
                    SecureField("Client Secret (optional)", text: $clientSecret).textFieldStyle(.roundedBorder).frame(width: 180)
                }
                TextField("Scopes (space-separated, optional)", text: $scope).textFieldStyle(.roundedBorder)

                HStack(spacing: 10) {
                    Button {
                        Task { await runGuidedDiscoveryOnly() }
                    } label: {
                        Label("1. Inspect Discovery Metadata", systemImage: "magnifyingglass")
                    }
                    .disabled(isRunningOAuth)

                    Button {
                        Task { await runQuickOAuthPKCE() }
                    } label: {
                        if isRunningOAuth {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("Waiting for Browser…")
                            }
                        } else {
                            Label("Run Full OAuth 2.1 PKCE Login", systemImage: "lock.open.fill")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isRunningOAuth)
                }
            }
            .padding(6)
        }
    }

    private var oauthClientCredsControls: some View {
        GroupBox("OAuth 2.1 Client Credentials (Machine-to-Machine)") {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Token Endpoint URL (or leave blank to auto-discover)", text: $tokenEndpointManual)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                HStack(spacing: 8) {
                    TextField("Client ID", text: $clientID).textFieldStyle(.roundedBorder)
                    SecureField("Client Secret", text: $clientSecret).textFieldStyle(.roundedBorder)
                }
                TextField("Scope (optional)", text: $scope).textFieldStyle(.roundedBorder)
                Button {
                    Task { await runClientCredentialsGrant() }
                } label: {
                    Label("Fetch Access Token", systemImage: "key.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(isRunningOAuth || clientID.isEmpty || clientSecret.isEmpty)
            }
            .padding(6)
        }
    }

    private var oauthStepsSection: some View {
        GroupBox("OAuth Handshake Trace") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(steps) { step in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: stepIcon(step.status))
                                .foregroundStyle(stepColor(step.status))
                            Text(step.stepName).font(.caption.weight(.semibold))
                            Spacer()
                            Text(step.summary).font(.caption2).foregroundStyle(.secondary)
                        }
                        ForEach(step.warnings, id: \.self) { warn in
                            Text("Warning: \(warn)")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        if !step.detailsJSON.isEmpty {
                            Text(step.detailsJSON)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .lineLimit(6)
                                .padding(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    Divider()
                }
            }
            .padding(4)
        }
    }

    private func jwtClaimsSection(_ jwt: DecodedJWTClaims) -> some View {
        GroupBox("Decoded JWT Claims & RFC 8707 Audience Check") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    if let iss = jwt.issuer { Text("iss: \(iss)").font(.caption.monospaced()) }
                    if let sub = jwt.subject { Text("sub: \(sub)").font(.caption.monospaced()) }
                    if let matches = jwt.audienceMatchesTarget {
                        Label(
                            matches ? "aud matches target" : "aud mismatch",
                            systemImage: matches ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(matches ? .green : .orange)
                    }
                }
                ForEach(jwt.lintWarnings, id: \.self) { warn in
                    Text("Lint: \(warn)").font(.caption2).foregroundStyle(.orange)
                }
                Text(jwt.prettyPayloadJSON)
                    .font(.caption2.monospaced())
                    .textSelection(.enabled)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(4)
        }
    }
}

private extension ServerLabAuthSheet {
    func loadExisting() {
        authMode = appState.inspector.authMode
        let headers = appState.inspector.activeTarget.headers
        if let auth = headers["Authorization"] {
            if auth.hasPrefix("Bearer ") {
                bearerToken = String(auth.dropFirst("Bearer ".count))
                if authMode == .none { authMode = .bearerToken }
                decodedJWT = MCPOAuthDebugger.decodeJWTClaims(
                    token: bearerToken,
                    expectedResource: appState.inspector.activeTarget.url
                )
            }
        }
    }

    func applyAuthToTarget() {
        appState.inspector.authMode = authMode
        appState.inspector.activeTarget.headers.removeValue(forKey: "Authorization")
        switch authMode {
        case .none:
            break
        case .bearerToken, .oauth2PKCE, .oauth2ClientCredentials:
            let clean = bearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty {
                appState.inspector.activeTarget.headers["Authorization"] = "Bearer \(clean)"
            }
        case .apiKeyHeader:
            let key = apiKeyHeaderName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty && !apiKeyValue.isEmpty {
                appState.inspector.activeTarget.headers[key] = apiKeyValue
            }
        case .basicAuth:
            let encoded = Data("\(basicUser):\(basicPass)".utf8).base64EncodedString()
            appState.inspector.activeTarget.headers["Authorization"] = "Basic \(encoded)"
        }
    }

    func runGuidedDiscoveryOnly() async {
        guard let mcpURL = URL(string: appState.inspector.activeTarget.url) else {
            oauthError = "Enter a valid HTTP/HTTPS MCP URL in Server Lab first."
            return
        }
        isRunningOAuth = true
        oauthError = nil
        steps = []
        defer { isRunningOAuth = false }

        do {
            let (prm, step1) = try await debugger.discoverProtectedResource(mcpURL: mcpURL)
            steps.append(step1)
            if let issuerStr = prm.authorizationServers.first, let issuerURL = URL(string: issuerStr) {
                let (asMeta, step2) = try await debugger.discoverAuthorizationServer(issuerURL: issuerURL)
                steps.append(step2)
                if let tokenEP = asMeta.tokenEndpoint { tokenEndpointManual = tokenEP }
            }
        } catch {
            oauthError = error.localizedDescription
        }
    }

    func runQuickOAuthPKCE() async {
        guard let mcpURL = URL(string: appState.inspector.activeTarget.url) else {
            oauthError = "Enter a valid HTTP/HTTPS MCP URL in Server Lab first."
            return
        }
        isRunningOAuth = true
        oauthError = nil
        steps = []
        defer { isRunningOAuth = false }

        do {
            let (prm, step1) = try await debugger.discoverProtectedResource(mcpURL: mcpURL)
            steps.append(step1)
            guard let issuerStr = prm.authorizationServers.first, let issuerURL = URL(string: issuerStr) else {
                throw MCPInspectorError.protocolError("No authorization_servers found in RFC 9728 metadata.")
            }
            let (asMeta, step2) = try await debugger.discoverAuthorizationServer(issuerURL: issuerURL)
            steps.append(step2)
            guard let authEP = asMeta.authorizationEndpoint.flatMap(URL.init(string:)),
                  let tokenEP = asMeta.tokenEndpoint.flatMap(URL.init(string:)) else {
                let msg = "Authorization server metadata missing authorization_endpoint or token_endpoint."
                throw MCPInspectorError.protocolError(msg)
            }

            let callbackServer = try LoopbackOAuthCallbackServer()
            var resolvedClientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
            if resolvedClientID.isEmpty, let regEP = asMeta.registrationEndpoint.flatMap(URL.init(string:)) {
                let (regID, step3) = try await debugger.registerDynamicClient(
                    registrationURL: regEP,
                    redirectURI: callbackServer.redirectURI
                )
                resolvedClientID = regID
                clientID = regID
                steps.append(step3)
            }
            guard !resolvedClientID.isEmpty else {
                let msg = "Enter a Client ID or enable Dynamic Client Registration on the Auth Server."
                throw MCPInspectorError.protocolError(msg)
            }

            let pkce = MCPOAuthDebugger.generatePKCE()
            let state = MCPOAuthDebugger.generateState()
            let resource = prm.resource ?? mcpURL.absoluteString
            guard let authorizeURL = MCPOAuthDebugger.buildAuthorizationURL(
                authorizationEndpoint: authEP,
                clientID: resolvedClientID,
                redirectURI: callbackServer.redirectURI,
                scope: scope.isEmpty ? prm.scopesSupported.joined(separator: " ") : scope,
                resource: resource,
                pkce: pkce,
                state: state
            ) else {
                throw MCPInspectorError.protocolError("Failed to construct PKCE authorization URL.")
            }

            NSWorkspace.shared.open(authorizeURL)
            let callback = try await callbackServer.waitForCallback(timeoutSeconds: 120)
            guard callback.state == state else {
                throw MCPInspectorError.protocolError("OAuth state mismatch — possible CSRF attempt.")
            }

            let (tokens, step5) = try await debugger.exchangeAuthorizationCode(
                tokenEndpoint: tokenEP,
                code: callback.code,
                redirectURI: callbackServer.redirectURI,
                clientID: resolvedClientID,
                clientSecret: clientSecret.isEmpty ? nil : clientSecret,
                codeVerifier: pkce.verifier,
                resource: resource
            )
            steps.append(step5)
            bearerToken = tokens.accessToken
            decodedJWT = MCPOAuthDebugger.decodeJWTClaims(token: tokens.accessToken, expectedResource: mcpURL.absoluteString)
        } catch {
            oauthError = error.localizedDescription
        }
    }

    func runClientCredentialsGrant() async {
        isRunningOAuth = true
        oauthError = nil
        steps = []
        defer { isRunningOAuth = false }

        do {
            var tokenEP = URL(string: tokenEndpointManual.trimmingCharacters(in: .whitespacesAndNewlines))
            let mcpURLStr = appState.inspector.activeTarget.url
            if tokenEP == nil, let mcpURL = URL(string: mcpURLStr) {
                let (prm, s1) = try await debugger.discoverProtectedResource(mcpURL: mcpURL)
                steps.append(s1)
                if let iss = prm.authorizationServers.first.flatMap(URL.init(string:)) {
                    let (asMeta, s2) = try await debugger.discoverAuthorizationServer(issuerURL: iss)
                    steps.append(s2)
                    tokenEP = asMeta.tokenEndpoint.flatMap(URL.init(string:))
                }
            }
            guard let endpoint = tokenEP else {
                throw MCPInspectorError.protocolError("Enter a Token Endpoint URL or ensure RFC 9728/8414 discovery is enabled.")
            }
            let (tokens, step) = try await debugger.requestClientCredentialsToken(
                tokenEndpoint: endpoint,
                clientID: clientID,
                clientSecret: clientSecret,
                scope: scope,
                resource: mcpURLStr
            )
            steps.append(step)
            bearerToken = tokens.accessToken
            decodedJWT = MCPOAuthDebugger.decodeJWTClaims(token: tokens.accessToken, expectedResource: mcpURLStr)
        } catch {
            oauthError = error.localizedDescription
        }
    }

    func stepIcon(_ status: OAuthStepLog.Status) -> String {
        if status == .passed { return "checkmark.circle.fill" }
        return status == .warning ? "exclamationmark.triangle.fill" : "xmark.octagon.fill"
    }

    func stepColor(_ status: OAuthStepLog.Status) -> Color {
        status == .passed ? .green : (status == .warning ? .orange : .red)
    }
}
