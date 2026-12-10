import Foundation
import OSLog

/// Loopback HTTP/SSE MCP frame processor and Keychain header injector.
/// Resolves `keychain://switchboard/...` references inside HTTP headers strictly in memory,
/// forwards JSON-RPC requests to upstream remote MCP endpoints (like DVaaS),
/// measures latency & token cost, and records redacted telemetry to `TrafficStore`.
public struct MCPHTTPForwarder: Sendable {
    public struct ForwardedResponse: Sendable, Equatable {
        public let statusCode: Int
        public let responseBody: Data
        public let contentType: String
        public let latencyMs: Double

        public init(statusCode: Int, responseBody: Data, contentType: String, latencyMs: Double) {
            self.statusCode = statusCode
            self.responseBody = responseBody
            self.contentType = contentType
            self.latencyMs = latencyMs
        }
    }

    public struct TransportReply: Sendable {
        public let data: Data
        public let statusCode: Int
        public let contentType: String

        public init(data: Data, statusCode: Int, contentType: String) {
            self.data = data
            self.statusCode = statusCode
            self.contentType = contentType
        }
    }

    public typealias TransportHandler = @Sendable (URLRequest) async throws -> TransportReply

    private static let logger = Logger(subsystem: "dev.danvega.switchboard", category: "MCPHTTPForwarder")

    public let serverName: String
    public let upstreamURL: URL
    public let configuredHeaders: [String: String]
    public let secretStore: any SecretStore
    public let trafficStore: TrafficStore
    private let transport: TransportHandler

    public init(
        serverName: String,
        upstreamURL: URL,
        configuredHeaders: [String: String],
        secretStore: any SecretStore,
        trafficStore: TrafficStore,
        transport: TransportHandler? = nil
    ) {
        self.serverName = serverName
        self.upstreamURL = upstreamURL
        self.configuredHeaders = configuredHeaders
        self.secretStore = secretStore
        self.trafficStore = trafficStore
        self.transport = transport ?? Self.defaultURLSessionTransport
    }

    /// Resolves `keychain://` references in HTTP headers strictly in memory (fails closed if missing).
    public static func resolveHeaders(
        _ headers: [String: String],
        using store: any SecretStore
    ) throws -> (resolved: [String: String], secrets: [String]) {
        var resolved = headers
        var secrets: [String] = []

        for (key, value) in headers {
            if let account = KeychainReference.accountName(fromReference: value) {
                guard let secret = try store.getSecret(account: account) else {
                    throw MCPProxyError.missingKeychainSecret(account)
                }
                resolved[key] = secret
                secrets.append(secret)
            } else if value.hasPrefix("Bearer "),
                      let account = KeychainReference.accountName(fromReference: String(value.dropFirst("Bearer ".count))) {
                guard let secret = try store.getSecret(account: account) else {
                    throw MCPProxyError.missingKeychainSecret(account)
                }
                resolved[key] = "Bearer \(secret)"
                secrets.append(secret)
            } else if SecretDetector.isSensitiveEnvPair(key: key, value: value) {
                secrets.append(value)
                if value.hasPrefix("Bearer ") {
                    secrets.append(String(value.dropFirst("Bearer ".count)))
                } else if value.hasPrefix("Basic ") {
                    secrets.append(String(value.dropFirst("Basic ".count)))
                }
            }
        }
        return (resolved, secrets)
    }

    /// Forwards a single JSON-RPC HTTP POST payload to `upstreamURL`, injecting Keychain headers
    /// and recording redacted request/response events with exact latency & token counts.
    public func forwardJSONRPC(body: Data, incomingContentType: String = "application/json") async throws -> ForwardedResponse {
        let (headers, knownSecrets) = try Self.resolveHeaders(configuredHeaders, using: secretStore)
        // Refuse injecting credentials over non-loopback plaintext HTTP.
        let hasKeychainAuth = configuredHeaders.values.contains {
            KeychainReference.isReference($0) ||
            ($0.hasPrefix("Bearer ") && KeychainReference.isReference(String($0.dropFirst("Bearer ".count))))
        }
        if hasKeychainAuth && !Self.isSecureOrLoopback(upstreamURL) {
            throw ConfigStoreError.encodingFailed("Refusing to send Keychain headers over non-loopback HTTP: \(upstreamURL)")
        }
        let redactor = SecretRedactor(knownSecrets: knownSecrets)
        let inspector = JSONRPCFrameInspector(serverName: serverName, redactor: redactor)

        // swiftlint:disable:next optional_data_string_conversion
        let reqText = String(decoding: body, as: UTF8.self)
        if let reqEvent = inspector.inspectClientToServer(line: reqText) {
            try? await trafficStore.append(reqEvent)
        }

        var urlRequest = URLRequest(url: upstreamURL)
        urlRequest.httpMethod = "POST"
        urlRequest.httpBody = body
        urlRequest.setValue(incomingContentType, forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        for (key, value) in headers {
            urlRequest.setValue(value, forHTTPHeaderField: key)
        }

        let start = Date()
        let reply = try await transport(urlRequest)
        let responseData = reply.data
        let statusCode = reply.statusCode
        let responseContentType = reply.contentType
        let latencyMs = Date().timeIntervalSince(start) * 1_000.0

        // swiftlint:disable:next optional_data_string_conversion
        let respText = String(decoding: responseData, as: UTF8.self)
        if let respEvent = inspector.inspectServerToClient(line: respText) {
            try? await trafficStore.append(respEvent)
        } else {
            let redacted = redactor.redact(respText)
            let fallback = TrafficEvent(
                serverName: serverName,
                direction: statusCode >= 400 ? .error : .response,
                method: "http/\(statusCode)",
                latencyMs: latencyMs,
                estimatedTokens: TokenEstimator.estimateTokens(for: redacted),
                isError: statusCode >= 400,
                redactedPayload: redacted
            )
            try? await trafficStore.append(fallback)
        }

        Self.logger.info("Forwarded HTTP MCP call to \(serverName, privacy: .public): HTTP \(statusCode)")
        return ForwardedResponse(
            statusCode: statusCode,
            responseBody: responseData,
            contentType: responseContentType,
            latencyMs: latencyMs
        )
    }

    private static func isSecureOrLoopback(_ url: URL) -> Bool {
        if url.scheme?.lowercased() == "https" { return true }
        let host = url.host?.lowercased() ?? ""
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    private static func defaultURLSessionTransport(_ request: URLRequest) async throws -> TransportReply {
        let delegate = SafeRedirectDelegate(originalHost: request.url?.host, originalScheme: request.url?.scheme)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 200
        let contentType = http?.value(forHTTPHeaderField: "Content-Type") ?? "application/json"
        return TransportReply(data: data, statusCode: status, contentType: contentType)
    }

    /// Blocks `https -> http` downgrade redirects and strips sensitive auth headers on cross-host redirects.
    public final class SafeRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        public let originalHost: String?
        public let originalScheme: String?
        private static let sensitiveHeaders = ["Authorization", "X-API-Key", "Cookie", "Proxy-Authorization"]

        public init(originalHost: String?, originalScheme: String?) {
            self.originalHost = originalHost?.lowercased()
            self.originalScheme = originalScheme?.lowercased()
        }

        public func sanitizedRedirectRequest(for proposed: URLRequest) -> URLRequest? {
            guard let nextURL = proposed.url else { return nil }
            let nextScheme = nextURL.scheme?.lowercased()
            // Never allow HTTPS -> HTTP downgrade redirects.
            if originalScheme == "https" && nextScheme != "https" {
                return nil
            }
            var mutable = proposed
            let nextHost = nextURL.host?.lowercased()
            if nextHost != originalHost {
                for header in Self.sensitiveHeaders {
                    mutable.setValue(nil, forHTTPHeaderField: header)
                }
            }
            return mutable
        }

        public func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(sanitizedRedirectRequest(for: request))
        }
    }
}
