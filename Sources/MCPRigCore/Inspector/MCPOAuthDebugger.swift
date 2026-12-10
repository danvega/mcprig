import CryptoKit
import Foundation
import Security

/// Native MCP OAuth 2.1 / PKCE (S256) / RFC 9728 / RFC 8414 / RFC 7591 / RFC 8707 debugger & JWT linter.
public struct MCPOAuthDebugger: Sendable {
    public struct HTTPResponse: Sendable {
        public let statusCode: Int
        public let headers: [String: String]
        public let body: Data

        public init(statusCode: Int, headers: [String: String], body: Data) {
            self.statusCode = statusCode
            self.headers = headers
            self.body = body
        }
    }

    public typealias HTTPFetcher = @Sendable (URLRequest) async throws -> HTTPResponse

    private let fetch: HTTPFetcher

    public init(fetcher: HTTPFetcher? = nil) {
        self.fetch = fetcher ?? Self.defaultFetcher
    }

    /// Generates an RFC 7636 PKCE S256 verifier + challenge pair using `SecRandomCopyBytes`.
    public static func generatePKCE() -> PKCEPair {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = base64URLEncode(Data(bytes))
        let hash = SHA256.hash(data: Data(verifier.utf8))
        let challenge = base64URLEncode(Data(hash))
        return PKCEPair(verifier: verifier, challenge: challenge, method: "S256")
    }

    public static func generateState() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    /// Step 1: Probes the MCP endpoint for `401 WWW-Authenticate` and fetches RFC 9728 Protected Resource Metadata.
    public func discoverProtectedResource(mcpURL: URL) async throws -> (meta: OAuthProtectedResourceMeta, step: OAuthStepLog) {
        var warnings: [String] = []
        if mcpURL.scheme?.lowercased() == "http" && !MCPHTTPClientTransport.isSecureOrLoopback(mcpURL) {
            warnings.append("MCP endpoint uses plaintext HTTP on a non-loopback host; OAuth 2.1 mandates HTTPS.")
        }

        var probeReq = URLRequest(url: mcpURL)
        probeReq.httpMethod = "POST"
        probeReq.httpBody = Data(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#.utf8)
        probeReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        probeReq.setValue("initialize", forHTTPHeaderField: "Mcp-Method")
        let probeResp = try await fetch(probeReq)

        let wwwAuth = probeResp.headers.first { $0.key.lowercased() == "www-authenticate" }?.value ?? ""
        let extractedMetaURL = Self.parseQuotedParam("resource_metadata", from: wwwAuth)
        let challengeScope = Self.parseQuotedParam("scope", from: wwwAuth)

        let metadataURL: URL
        if let extractedMetaURL, let parsed = URL(string: extractedMetaURL) {
            metadataURL = parsed
        } else if let fallback = Self.wellKnownURL(for: mcpURL, suffix: "/.well-known/oauth-protected-resource") {
            metadataURL = fallback
            if probeResp.statusCode == 401 && wwwAuth.isEmpty {
                let warn = "401 response omitted `WWW-Authenticate` header; " +
                    "fell back to /.well-known/oauth-protected-resource."
                warnings.append(warn)
            }
        } else {
            throw MCPInspectorError.invalidTarget("Could not construct Protected Resource Metadata URL.")
        }

        var metaReq = URLRequest(url: metadataURL)
        metaReq.httpMethod = "GET"
        metaReq.setValue("application/json", forHTTPHeaderField: "Accept")
        let metaResp = try await fetch(metaReq)
        guard (200..<300).contains(metaResp.statusCode),
              let dict = try? JSONSerialization.jsonObject(with: metaResp.body) as? [String: Any] else {
            let msg = "RFC 9728 metadata fetch failed (HTTP \(metaResp.statusCode)) at \(metadataURL.absoluteString)."
            throw MCPInspectorError.protocolError(msg)
        }

        let resource = dict["resource"] as? String
        if let resource, resource.hasSuffix("/") != mcpURL.absoluteString.hasSuffix("/") {
            warnings.append("Trailing-slash mismatch between MCP URL and RFC 9728 `resource` (\(resource)) — common cause of RFC 8707 `aud` errors.")
        }
        let servers = (dict["authorization_servers"] as? [String]) ?? []
        var scopes = (dict["scopes_supported"] as? [String]) ?? []
        if scopes.isEmpty, let challengeScope {
            scopes = challengeScope.split(separator: " ").map(String.init)
        }
        let meta = OAuthProtectedResourceMeta(
            resource: resource,
            authorizationServers: servers,
            scopesSupported: scopes,
            rawJSON: InspectorSchemaParser.prettyJSON(from: dict)
        )
        let step = OAuthStepLog(
            stepName: "1. Protected Resource Metadata (RFC 9728)",
            status: warnings.isEmpty ? .passed : .warning,
            summary: "Found \(servers.count) auth server(s) at \(metadataURL.path)",
            detailsJSON: meta.rawJSON,
            warnings: warnings
        )
        return (meta, step)
    }

    /// Step 2: Fetches RFC 8414 Authorization Server Metadata (falling back to OIDC discovery).
    public func discoverAuthorizationServer(issuerURL: URL) async throws -> (meta: OAuthAuthServerMeta, step: OAuthStepLog) {
        let candidates = [
            Self.wellKnownURL(for: issuerURL, suffix: "/.well-known/oauth-authorization-server"),
            Self.wellKnownURL(for: issuerURL, suffix: "/.well-known/openid-configuration"),
        ].compactMap { $0 }

        var lastStatus = 0
        for url in candidates {
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let resp = try await fetch(req)
            lastStatus = resp.statusCode
            if (200..<300).contains(resp.statusCode),
               let dict = try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any] {
                let methods = (dict["code_challenge_methods_supported"] as? [String]) ?? []
                var warnings: [String] = []
                if !methods.isEmpty && !methods.contains("S256") {
                    warnings.append("Authorization server does not advertise PKCE `S256` support (required by OAuth 2.1).")
                }
                let meta = OAuthAuthServerMeta(
                    issuer: dict["issuer"] as? String,
                    authorizationEndpoint: dict["authorization_endpoint"] as? String,
                    tokenEndpoint: dict["token_endpoint"] as? String,
                    registrationEndpoint: dict["registration_endpoint"] as? String,
                    codeChallengeMethodsSupported: methods,
                    rawJSON: InspectorSchemaParser.prettyJSON(from: dict)
                )
                let step = OAuthStepLog(
                    stepName: "2. Auth Server Metadata (RFC 8414)",
                    status: warnings.isEmpty ? .passed : .warning,
                    summary: "Discovered endpoints from \(url.path)",
                    detailsJSON: meta.rawJSON,
                    warnings: warnings
                )
                return (meta, step)
            }
        }
        throw MCPInspectorError.protocolError("Auth server metadata discovery failed (last HTTP \(lastStatus)).")
    }

    /// Step 3 (optional): Dynamic Client Registration (RFC 7591) when no static/CIMD client_id is set.
    public func registerDynamicClient(
        registrationURL: URL,
        redirectURI: String
    ) async throws -> (clientID: String, step: OAuthStepLog) {
        var req = URLRequest(url: registrationURL)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "client_name": "MCP Rig Playground",
            "redirect_uris": [redirectURI],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none",
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let resp = try await fetch(req)
        guard (200..<300).contains(resp.statusCode),
              let dict = try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any],
              let clientID = dict["client_id"] as? String else {
            throw MCPInspectorError.protocolError("Dynamic Client Registration failed (HTTP \(resp.statusCode)).")
        }
        let step = OAuthStepLog(
            stepName: "3. Dynamic Client Registration (RFC 7591)",
            status: .passed,
            summary: "Registered client_id '\(clientID)'",
            detailsJSON: InspectorSchemaParser.prettyJSON(from: dict)
        )
        return (clientID, step)
    }

    // Step 4: Builds an OAuth 2.1 Authorization Code + PKCE (S256) + RFC 8707 `resource` URL.
    // swiftlint:disable:next function_parameter_count
    public static func buildAuthorizationURL(
        authorizationEndpoint: URL,
        clientID: String,
        redirectURI: String,
        scope: String,
        resource: String,
        pkce: PKCEPair,
        state: String
    ) -> URL? {
        guard var comps = URLComponents(url: authorizationEndpoint, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var items: [URLQueryItem] = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: pkce.method),
            URLQueryItem(name: "state", value: state),
        ]
        if !scope.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "scope", value: scope))
        }
        if !resource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            items.append(URLQueryItem(name: "resource", value: resource))
        }
        comps.queryItems = items
        return comps.url
    }

    // Step 5a: Exchanges an Authorization Code + PKCE verifier for an Access Token.
    // swiftlint:disable:next function_parameter_count
    public func exchangeAuthorizationCode(
        tokenEndpoint: URL,
        code: String,
        redirectURI: String,
        clientID: String,
        clientSecret: String?,
        codeVerifier: String,
        resource: String
    ) async throws -> (tokens: OAuthTokenSet, step: OAuthStepLog) {
        var params = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": redirectURI,
            "client_id": clientID,
            "code_verifier": codeVerifier,
        ]
        if let clientSecret, !clientSecret.isEmpty { params["client_secret"] = clientSecret }
        if !resource.isEmpty { params["resource"] = resource }
        return try await postTokenRequest(tokenEndpoint: tokenEndpoint, params: params, stepTitle: "5. Token Exchange (PKCE)")
    }

    /// Step 5b: Requests a Machine-to-Machine Access Token via `client_credentials` grant (Spring Security M2M).
    public func requestClientCredentialsToken(
        tokenEndpoint: URL,
        clientID: String,
        clientSecret: String,
        scope: String,
        resource: String
    ) async throws -> (tokens: OAuthTokenSet, step: OAuthStepLog) {
        var params = [
            "grant_type": "client_credentials",
            "client_id": clientID,
            "client_secret": clientSecret,
        ]
        if !scope.isEmpty { params["scope"] = scope }
        if !resource.isEmpty { params["resource"] = resource }
        return try await postTokenRequest(tokenEndpoint: tokenEndpoint, params: params, stepTitle: "Client Credentials Token")
    }

    /// Decodes a JWT's claims without verifying signature and checks RFC 8707 audience binding + expiry.
    public static func decodeJWTClaims(token: String, expectedResource: String?) -> DecodedJWTClaims? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2, let payloadData = base64URLDecode(String(parts[1])),
              let dict = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any] else {
            return nil
        }
        let issuer = dict["iss"] as? String
        let subject = dict["sub"] as? String
        let scope = dict["scope"] as? String
        let audList: [String]
        if let single = dict["aud"] as? String {
            audList = [single]
        } else if let arr = dict["aud"] as? [String] {
            audList = arr
        } else {
            audList = []
        }

        let expiresAt: Date? = (dict["exp"] as? TimeInterval).map { Date(timeIntervalSince1970: $0) }
        var warnings: [String] = []
        var audMatches: Bool?
        if let expectedResource, !expectedResource.isEmpty {
            let cleanExpected = expectedResource.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let matched = audList.contains { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) == cleanExpected }
            audMatches = matched
            if !audList.isEmpty && !matched {
                warnings.append("JWT `aud` (\(audList.joined(separator: ", "))) does not match MCP URL (\(expectedResource)).")
            }
        }
        if let exp = expiresAt, exp < Date() {
            warnings.append("Access token is expired.")
        }
        return DecodedJWTClaims(
            issuer: issuer,
            subject: subject,
            audience: audList,
            scope: scope,
            expiresAt: expiresAt,
            audienceMatchesTarget: audMatches,
            lintWarnings: warnings,
            prettyPayloadJSON: InspectorSchemaParser.prettyJSON(from: dict)
        )
    }
}

// MARK: - Private Helpers

extension MCPOAuthDebugger {
    private func postTokenRequest(
        tokenEndpoint: URL,
        params: [String: String],
        stepTitle: String
    ) async throws -> (tokens: OAuthTokenSet, step: OAuthStepLog) {
        var req = URLRequest(url: tokenEndpoint)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let encoded = params
            .sorted { $0.key < $1.key }
            .map { key, value in
                "\(Self.formURLEncode(key))=\(Self.formURLEncode(value))"
            }
            .joined(separator: "&")
        req.httpBody = Data(encoded.utf8)

        let resp = try await fetch(req)
        guard (200..<300).contains(resp.statusCode),
              let dict = try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any],
              let accessToken = dict["access_token"] as? String else {
            // swiftlint:disable:next optional_data_string_conversion
            let errBody = String(decoding: resp.body.prefix(300), as: UTF8.self)
            throw MCPInspectorError.protocolError("Token endpoint returned HTTP \(resp.statusCode): \(errBody)")
        }
        let expiresIn = dict["expires_in"] as? TimeInterval
        let tokens = OAuthTokenSet(
            accessToken: accessToken,
            refreshToken: dict["refresh_token"] as? String,
            tokenType: (dict["token_type"] as? String) ?? "Bearer",
            expiresAt: expiresIn.map { Date().addingTimeInterval($0) },
            scope: dict["scope"] as? String
        )
        let step = OAuthStepLog(
            stepName: stepTitle,
            status: .passed,
            summary: "Issued \(tokens.tokenType) token (expires in \(expiresIn.map { "\(Int($0))s" } ?? "unknown"))",
            detailsJSON: #"{"token_type":"\#(tokens.tokenType)","scope":"\#(tokens.scope ?? "")","access_token":"[REDACTED]"}"#
        )
        return (tokens, step)
    }

    private static let formAllowedCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    private static func formURLEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: formAllowedCharacters) ?? value
    }

    private static func wellKnownURL(for baseURL: URL, suffix: String) -> URL? {
        guard var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        comps.path = suffix
        comps.query = nil
        comps.fragment = nil
        return comps.url
    }

    private static func parseQuotedParam(_ name: String, from header: String) -> String? {
        let marker = "\(name)=\""
        guard let range = header.range(of: marker) else { return nil }
        let rest = header[range.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64URLDecode(_ input: String) -> Data? {
        var str = input.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = str.count % 4
        if rem > 0 { str += String(repeating: "=", count: 4 - rem) }
        return Data(base64Encoded: str)
    }

    private static func defaultFetcher(_ request: URLRequest) async throws -> HTTPResponse {
        let delegate = MCPHTTPForwarder.SafeRedirectDelegate(
            originalHost: request.url?.host,
            originalScheme: request.url?.scheme
        )
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        var headers: [String: String] = [:]
        if let all = http?.allHeaderFields {
            for (key, value) in all {
                headers["\(key)"] = "\(value)"
            }
        }
        return HTTPResponse(statusCode: http?.statusCode ?? 200, headers: headers, body: data)
    }
}
