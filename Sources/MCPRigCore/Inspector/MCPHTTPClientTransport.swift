import Foundation

/// Streamable HTTP & SSE JSON-RPC transport for inspecting local or remote HTTP MCP servers
/// (e.g., Spring AI `http://localhost:8080/mcp`, DVaaS `https://danvega.dev/mcp`).
struct MCPHTTPClientTransport: Sendable {
    struct Reply: Sendable {
        let statusCode: Int
        let body: Data
        let contentType: String
        let sessionID: String?
    }

    typealias HTTPExecutor = @Sendable (URLRequest) async throws -> Reply

    let endpointURL: URL
    let headers: [String: String]
    let executor: HTTPExecutor

    init(
        endpointURL: URL,
        headers: [String: String],
        executor: HTTPExecutor? = nil
    ) {
        self.endpointURL = endpointURL
        self.headers = headers
        self.executor = executor ?? Self.defaultExecutor
    }

    func post(
        body: Data,
        method: String,
        targetName: String? = nil,
        protocolVersion: String? = nil,
        sessionID: String?,
        timeoutSeconds: TimeInterval = 15.0
    ) async throws -> (json: Data?, sessionID: String?) {
        var req = URLRequest(url: endpointURL)
        req.httpMethod = "POST"
        req.httpBody = body
        req.timeoutInterval = timeoutSeconds
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue(method, forHTTPHeaderField: "Mcp-Method")
        if let targetName, !targetName.isEmpty {
            req.setValue(targetName, forHTTPHeaderField: "Mcp-Name")
        }
        if let protocolVersion, !protocolVersion.isEmpty {
            req.setValue(protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        }
        if let sessionID, !sessionID.isEmpty {
            req.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }
        for (key, value) in headers {
            req.setValue(value, forHTTPHeaderField: key)
        }

        let reply: Reply
        do {
            reply = try await executor(req)
        } catch let urlError as URLError {
            throw Self.friendlyTransportError(urlError, endpointURL: endpointURL, timeoutSeconds: timeoutSeconds)
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSURLErrorDomain {
                let mapped = URLError(URLError.Code(rawValue: nsError.code))
                throw Self.friendlyTransportError(mapped, endpointURL: endpointURL, timeoutSeconds: timeoutSeconds)
            }
            throw error
        }
        if reply.statusCode == 400, !reply.body.isEmpty {
            let extracted = Self.extractJSONPayload(from: reply.body, contentType: reply.contentType)
            if let obj = try? JSONSerialization.jsonObject(with: extracted) as? [String: Any],
               obj["jsonrpc"] != nil, obj["error"] != nil {
                return (extracted, reply.sessionID ?? sessionID)
            }
        }
        guard (200..<300).contains(reply.statusCode) else {
            // swiftlint:disable:next optional_data_string_conversion
            let preview = String(decoding: reply.body.prefix(400), as: UTF8.self)
            throw MCPInspectorError.protocolError("HTTP \(reply.statusCode): \(preview)")
        }
        if reply.statusCode == 202 || reply.body.isEmpty {
            return (nil, reply.sessionID ?? sessionID)
        }

        let extracted = Self.extractJSONPayload(from: reply.body, contentType: reply.contentType)
        return (extracted, reply.sessionID ?? sessionID)
    }

    /// Extracts the JSON-RPC frame from either `application/json` or `text/event-stream` (`data: {...}`) replies.
    static func extractJSONPayload(from data: Data, contentType: String) -> Data {
        if contentType.lowercased().contains("text/event-stream") {
            // swiftlint:disable:next optional_data_string_conversion
            let text = String(decoding: data, as: UTF8.self)
            var lastJSON: Data?
            for rawLine in text.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                guard line.hasPrefix("data:") else { continue }
                let payload = line.dropFirst("data:".count).trimmingCharacters(in: .whitespaces)
                if payload.hasPrefix("{"), let candidate = payload.data(using: .utf8) {
                    lastJSON = candidate
                }
            }
            if let lastJSON { return lastJSON }
        }
        return data
    }

    static func isLoopbackHost(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }

    static func isSecureOrLoopback(_ url: URL) -> Bool {
        if url.scheme?.lowercased() == "https" { return true }
        return isLoopbackHost(url)
    }

    static func friendlyTransportError(
        _ error: URLError,
        endpointURL: URL,
        timeoutSeconds: TimeInterval
    ) -> MCPInspectorError {
        let endpoint = endpointURL.absoluteString
        let host = endpointURL.host ?? endpoint
        let isLocal = isLoopbackHost(endpointURL)

        switch error.code {
        case .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet:
            if isLocal {
                return .serverUnreachable(
                    "Server doesn't appear to be running at \(endpoint). "
                        + "Start your local MCP server and try connecting again."
                )
            }
            return .serverUnreachable(
                "Could not connect to \(host). Verify the server is running and reachable."
            )
        case .timedOut:
            return .serverUnreachable(
                "Connection to \(endpoint) timed out after \(Int(timeoutSeconds))s. "
                    + "The server may still be starting up or not responding to MCP initialize."
            )
        case .cannotFindHost, .dnsLookupFailed:
            return .serverUnreachable(
                "Could not find host '\(host)'. Check the endpoint URL for typos."
            )
        case .secureConnectionFailed, .serverCertificateUntrusted,
             .serverCertificateHasBadDate, .serverCertificateNotYetValid:
            return .serverUnreachable(
                "TLS/HTTPS handshake failed for \(host). Check the certificate or use http:// for local dev."
            )
        default:
            return .serverUnreachable(
                "Could not reach \(endpoint): \(error.localizedDescription)"
            )
        }
    }

    private static func defaultExecutor(_ request: URLRequest) async throws -> Reply {
        let delegate = MCPHTTPForwarder.SafeRedirectDelegate(
            originalHost: request.url?.host,
            originalScheme: request.url?.scheme
        )
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = request.timeoutInterval
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let http = response as? HTTPURLResponse
        let status = http?.statusCode ?? 200
        let contentType = http?.value(forHTTPHeaderField: "Content-Type") ?? "application/json"
        let sessionHeader = http?.value(forHTTPHeaderField: "Mcp-Session-Id")
        return Reply(statusCode: status, body: data, contentType: contentType, sessionID: sessionHeader)
    }
}
