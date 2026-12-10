import Foundation

/// Scans MCP server configurations to detect plaintext secrets vs Keychain references.
public enum SecretDetector {
    private static let sensitiveKeyFragments = [
        "KEY", "TOKEN", "SECRET", "PASSWORD", "PASSWD", "AUTH", "CREDENTIAL", "PRIVATE", "APIKEY", "DSN", "COOKIE",
    ]

    private static let tokenPrefixes: [(prefix: String, label: String)] = [
        ("sk-", "OpenAI / Anthropic-style API key"),
        ("sk_live_", "Stripe Live Secret Key"),
        ("rk_live_", "Stripe Restricted Live Key"),
        ("ghp_", "GitHub Personal Access Token"),
        ("gho_", "GitHub OAuth Token"),
        ("ghu_", "GitHub User Token"),
        ("ghs_", "GitHub Server Token"),
        ("ghr_", "GitHub Refresh Token"),
        ("github_pat_", "GitHub Fine-Grained Token"),
        ("xoxb-", "Slack Bot Token"),
        ("xoxp-", "Slack User Token"),
        ("AKIA", "AWS Access Key ID"),
        ("ASIA", "AWS Temporary Access Key ID"),
        ("AIza", "Google API Key"),
        ("Bearer ", "HTTP Bearer token"),
        ("Basic ", "HTTP Basic auth credential"),
        ("eyJ", "JWT credential"),
    ]

    public static func scan(snapshots: [MCPClientSnapshot]) -> [SecretFinding] {
        snapshots.flatMap { snapshot in
            snapshot.servers.flatMap { scan(server: $0) }
        }
    }

    /// Extracts all raw plaintext secret values across snapshots (for memory-only redaction).
    public static func extractPlaintextSecretValues(from snapshots: [MCPClientSnapshot]) -> [String] {
        var values: [String] = []
        for snapshot in snapshots {
            for server in snapshot.servers {
                let findings = scan(server: server).filter { !$0.isKeychainReference }
                for finding in findings {
                    switch finding.location {
                    case .environmentVariable:
                        if let raw = server.env[finding.key] { values.append(raw) }
                    case .httpHeader:
                        if case let .http(_, headers, _) = server.transport, let raw = headers[finding.key] {
                            values.append(raw)
                        }
                    case .commandArgument:
                        let match = server.effectiveArgs.first {
                            $0.contains(finding.key) || mask($0) == finding.maskedPreview
                        }
                        if let raw = match { values.append(raw) }
                    }
                }
            }
        }
        return values
    }

    public static func scan(server: MCPServerConfig) -> [SecretFinding] {
        var findings: [SecretFinding] = []

        for (key, value) in server.env.sorted(by: { $0.key < $1.key }) {
            if let finding = evaluate(
                client: server.client,
                serverName: server.name,
                key: key,
                value: value,
                location: .environmentVariable
            ) {
                findings.append(finding)
            }
        }

        if case let .http(_, headers, _) = server.transport {
            for (key, value) in headers.sorted(by: { $0.key < $1.key }) {
                if let finding = evaluate(
                    client: server.client,
                    serverName: server.name,
                    key: key,
                    value: value,
                    location: .httpHeader
                ) {
                    findings.append(finding)
                }
            }
        }

        // Also scan stdio CLI arguments for embedded tokens or credentialed connection strings.
        for (idx, arg) in server.effectiveArgs.enumerated() {
            if let finding = evaluateCLIArgument(client: server.client, serverName: server.name, index: idx, arg: arg) {
                findings.append(finding)
            }
        }

        return findings
    }

    /// Returns true if an env key/value pair looks like a sensitive plaintext credential.
    public static func isSensitiveEnvPair(key: String, value: String) -> Bool {
        guard let finding = evaluate(
            client: .claudeCode,
            serverName: "_",
            key: key,
            value: value,
            location: .environmentVariable
        ) else {
            return false
        }
        return !finding.isKeychainReference
    }

    private static func evaluateCLIArgument(
        client: MCPClientKind,
        serverName: String,
        index: Int,
        arg: String
    ) -> SecretFinding? {
        let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !KeychainReference.isReference(trimmed), !isPlaceholder(trimmed) else { return nil }

        // Check `--flag=value` pairs
        if let eqIdx = trimmed.firstIndex(of: "=") {
            let flag = String(trimmed[..<eqIdx])
            let val = String(trimmed[trimmed.index(after: eqIdx)...])
            return evaluate(
                client: client,
                serverName: serverName,
                key: flag,
                value: val,
                location: .commandArgument
            )
        }

        for (prefix, label) in tokenPrefixes where trimmed.hasPrefix(prefix) {
            return SecretFinding(
                client: client,
                serverName: serverName,
                key: "arg[\(index)]",
                location: .commandArgument,
                maskedPreview: mask(trimmed),
                reason: "Plaintext \(label) in CLI argument",
                isKeychainReference: false
            )
        }

        if hasEmbeddedURLPassword(trimmed) {
            return SecretFinding(
                client: client,
                serverName: serverName,
                key: "arg[\(index)]",
                location: .commandArgument,
                maskedPreview: mask(trimmed),
                reason: "CLI argument contains credentialed URL",
                isKeychainReference: false
            )
        }
        return nil
    }

    private static func evaluate(
        client: MCPClientKind,
        serverName: String,
        key: String,
        value: String,
        location: SecretLocation
    ) -> SecretFinding? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if KeychainReference.isReference(trimmed) || isPrefixedKeychainReference(trimmed) {
            return SecretFinding(
                client: client,
                serverName: serverName,
                key: key,
                location: location,
                maskedPreview: trimmed,
                reason: "Secured in macOS Keychain",
                isKeychainReference: true
            )
        }

        if isPlaceholder(trimmed) {
            return nil
        }

        for (prefix, label) in tokenPrefixes where trimmed.hasPrefix(prefix) {
            return SecretFinding(
                client: client,
                serverName: serverName,
                key: key,
                location: location,
                maskedPreview: mask(trimmed),
                reason: "Plaintext \(label)",
                isKeychainReference: false
            )
        }

        let upperKey = key.uppercased()
        if sensitiveKeyFragments.contains(where: { upperKey.contains($0) }) && trimmed.count >= 6 {
            return SecretFinding(
                client: client,
                serverName: serverName,
                key: key,
                location: location,
                maskedPreview: mask(trimmed),
                reason: "Sensitive key '\(key)' stored in plaintext",
                isKeychainReference: false
            )
        }

        if hasEmbeddedURLPassword(trimmed) {
            return SecretFinding(
                client: client,
                serverName: serverName,
                key: key,
                location: location,
                maskedPreview: mask(trimmed),
                reason: "Connection URL contains plaintext password",
                isKeychainReference: false
            )
        }

        return nil
    }

    private static func hasEmbeddedURLPassword(_ value: String) -> Bool {
        guard value.contains("://"), value.contains("@"), value.contains(":") else { return false }
        return URLComponents(string: value)?.password != nil
    }

    /// Masks sensitive values conservatively: only reveals 4+4 characters when length >= 20.
    public static func mask(_ value: String) -> String {
        guard value.count >= 20 else {
            return String(repeating: "•", count: 8)
        }
        return "\(value.prefix(4))••••\(value.suffix(4))"
    }

    private static func isPrefixedKeychainReference(_ value: String) -> Bool {
        let stripped = stripAuthScheme(value)
        return KeychainReference.isReference(stripped)
    }

    private static func stripAuthScheme(_ value: String) -> String {
        let lower = value.lowercased()
        if lower.hasPrefix("bearer ") {
            return String(value.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if lower.hasPrefix("basic ") {
            return String(value.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return value
    }

    private static func isPlaceholder(_ value: String) -> Bool {
        let candidate = stripAuthScheme(value)
        let upper = candidate.uppercased()
        if (candidate.hasPrefix("${") && candidate.hasSuffix("}"))
            || (candidate.hasPrefix("{{") && candidate.hasSuffix("}}"))
            || (candidate.hasPrefix("<") && candidate.hasSuffix(">"))
            || upper.hasPrefix("YOUR_")
            || upper.hasPrefix("REPLACE_")
            || upper == "CHANGEME" {
            return true
        }
        // Shell-style `$ENV_VAR` reference (e.g. `$UIDOTSH_TOKEN` or `Bearer $API_TOKEN`)
        if candidate.hasPrefix("$"), candidate.count >= 3 {
            let body = candidate.dropFirst()
            if body.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) {
                return true
            }
        }
        return false
    }
}

/// Redacts known secret values (including JSON-escaped forms), credentialed URLs,
/// sensitive JSON key/header values, and known token formats from logs, UI, and exports.
public struct SecretRedactor: Sendable {
    private let knownSecrets: [String]

    private static let tokenRegexes: [NSRegularExpression] = {
        let patterns = [
            "sk-[A-Za-z0-9_-]{16,}",
            "(?:sk|rk)_live_[A-Za-z0-9]{16,}",
            "gh[pousr]_[A-Za-z0-9]{20,}",
            "github_pat_[A-Za-z0-9_]{20,}",
            "xox[baprs]-[A-Za-z0-9-]{16,}",
            "A[KS]IA[0-9A-Z]{16}",
            "AIza[0-9A-Za-z_-]{30,}",
            "eyJ[A-Za-z0-9_-]{10,}\\.eyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}",
            "(?:Bearer|Basic)\\s+[A-Za-z0-9._~+/=-]{10,}",
            "-----BEGIN [A-Z ]+ PRIVATE KEY-----[\\s\\S]*?-----END [A-Z ]+ PRIVATE KEY-----",
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0) }
    }()

    // Credentialed URI: scheme://[user]:password@host -> scheme://[user]:[REDACTED:TOKEN]@host
    private static let uriPasswordRegex = try? NSRegularExpression(
        pattern: "([a-zA-Z][a-zA-Z0-9+.-]*://[^\\s:/\"']*:)([^\\s@\"']+)@"
    )

    // JSON fields/headers like "authorization", "STRIPE_API_KEY", "api_key", "password"
    private static let jsonSensitiveFieldRegex: NSRegularExpression? = {
        let keys = "authorization|x-api-key|api[_-]?key|access[_-]?token|refresh[_-]?token|" +
            "password|passwd|secret|client[_-]?secret|token|cookie"
        return try? NSRegularExpression(
            pattern: #"("[A-Za-z0-9_.-]*(?:"# + keys + #")[A-Za-z0-9_.-]*"\s*:\s*")([^"]{6,})(")"#,
            options: [.caseInsensitive]
        )
    }()

    public init(knownSecrets: [String] = []) {
        var expanded = Set<String>()
        for secret in knownSecrets where secret.count >= 4 {
            expanded.insert(secret)
            // Also redact JSON-escaped variants (e.g., quotes/backslashes/slashes inside JSON payloads)
            if let encoded = try? JSONSerialization.data(withJSONObject: [secret]),
               let jsonStr = String(data: encoded, encoding: .utf8),
               jsonStr.count > 4 {
                let inner = String(jsonStr.dropFirst(2).dropLast(2))
                if inner.count >= 4 { expanded.insert(inner) }
            }
        }
        self.knownSecrets = expanded.sorted { $0.count > $1.count }
    }

    public func redact(_ input: String) -> String {
        var result = input
        for secret in knownSecrets {
            result = result.replacingOccurrences(of: secret, with: "[REDACTED:KEYCHAIN]")
        }
        if let uriRegex = Self.uriPasswordRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = uriRegex.stringByReplacingMatches(
                in: result,
                range: range,
                withTemplate: "$1[REDACTED:TOKEN]@"
            )
        }
        if let jsonRegex = Self.jsonSensitiveFieldRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = jsonRegex.stringByReplacingMatches(
                in: result,
                range: range,
                withTemplate: "$1[REDACTED:TOKEN]$3"
            )
        }
        for regex in Self.tokenRegexes {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(
                in: result,
                range: range,
                withTemplate: "[REDACTED:TOKEN]"
            )
        }
        return result
    }
}
