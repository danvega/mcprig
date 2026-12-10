import Darwin
import Foundation

/// Minimal single-shot loopback HTTP listener bound strictly to `127.0.0.1:0`
/// to capture OAuth 2.1 Authorization Code + state callbacks locally with zero firewall prompts.
public final class LoopbackOAuthCallbackServer: Sendable {
    public struct CallbackResult: Equatable, Sendable {
        public let code: String
        public let state: String?
    }

    private let listenFD: Int32
    public let port: UInt16
    public var redirectURI: String { "http://127.0.0.1:\(port)/callback" }

    public init() throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw MCPInspectorError.connectionClosed("Unable to allocate loopback OAuth callback socket.")
        }
        var opt: Int32 = 1
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &opt, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0, Darwin.listen(fd, 4) == 0 else {
            Darwin.close(fd)
            throw MCPInspectorError.connectionClosed("Unable to bind loopback OAuth callback listener on 127.0.0.1.")
        }

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.getsockname(fd, sockPtr, &addrLen)
            }
        }

        self.listenFD = fd
        self.port = UInt16(bigEndian: boundAddr.sin_port)
    }

    deinit {
        Darwin.close(listenFD)
    }

    /// Waits for a single `/callback?code=...&state=...` redirect from the browser (bounded by `timeoutSeconds`).
    public func waitForCallback(timeoutSeconds: TimeInterval = 120) async throws -> CallbackResult {
        let fd = listenFD
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let pollRes = Darwin.poll(&pfd, 1, Int32(timeoutSeconds * 1_000))
                guard pollRes > 0 else {
                    continuation.resume(throwing: MCPInspectorError.timedOut("OAuth browser callback"))
                    return
                }
                let clientFD = Darwin.accept(fd, nil, nil)
                guard clientFD >= 0 else {
                    continuation.resume(throwing: MCPInspectorError.connectionClosed("OAuth callback accept failed."))
                    return
                }
                defer { Darwin.close(clientFD) }

                var buf = [UInt8](repeating: 0, count: 4096)
                let readCount = Darwin.read(clientFD, &buf, buf.count)
                // swiftlint:disable:next optional_data_string_conversion
                let requestText = readCount > 0 ? String(decoding: buf.prefix(readCount), as: UTF8.self) : ""
                let parsed = Self.parseCallbackRequest(requestText)

                let okHTML = "<html><body style='font-family:-apple-system;padding:40px'>" +
                    "<h2>Authorized!</h2><p>You can close this tab and return to Switchboard.</p></body></html>"
                let errHTML = "<html><body style='font-family:-apple-system;padding:40px'>" +
                    "<h2>Authorization Error</h2><p>Missing authorization code. Return to Switchboard.</p></body></html>"
                let html = parsed != nil ? okHTML : errHTML
                let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n" +
                    "Connection: close\r\nContent-Length: \(html.utf8.count)\r\n\r\n"
                let response = header + html
                _ = response.withCString { ptr in
                    Darwin.write(clientFD, ptr, strlen(ptr))
                }

                if let parsed {
                    continuation.resume(returning: parsed)
                } else {
                    let err = MCPInspectorError.protocolError("OAuth callback did not contain a `code` parameter.")
                    continuation.resume(throwing: err)
                }
            }
        }
    }

    static func parseCallbackRequest(_ rawHTTP: String) -> CallbackResult? {
        guard let firstLine = rawHTTP.split(whereSeparator: \.isNewline).first else { return nil }
        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let pathAndQuery = String(parts[1])
        guard let comps = URLComponents(string: "http://127.0.0.1\(pathAndQuery)"),
              let code = comps.queryItems?.first(where: { $0.name == "code" })?.value,
              !code.isEmpty else {
            return nil
        }
        let state = comps.queryItems?.first(where: { $0.name == "state" })?.value
        return CallbackResult(code: code, state: state)
    }
}
