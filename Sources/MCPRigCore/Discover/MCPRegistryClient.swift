import Foundation

/// Live client for the official Model Context Protocol Registry (`registry.modelcontextprotocol.io`).
/// Zero authentication required; includes deterministic JSON decoding and version deduplication.
public struct MCPRegistryClient: Sendable {
    public static let baseURL = "https://registry.modelcontextprotocol.io/v0.1/servers"

    public enum RegistryError: LocalizedError, Sendable {
        case invalidURL
        case httpStatus(Int)
        case decodingFailed(String)

        public var errorDescription: String? {
            switch self {
            case .invalidURL:
                "Unable to build official MCP Registry search URL."
            case let .httpStatus(code):
                "Official MCP Registry returned HTTP \(code)."
            case let .decodingFailed(reason):
                "Could not parse MCP Registry response: \(reason)"
            }
        }
    }

    public init() {}

    /// Searches the official MCP Registry and returns deduplicated latest servers.
    public func searchServers(query: String, limit: Int = 30) async throws -> [DiscoverServerItem] {
        guard var components = URLComponents(string: Self.baseURL) else {
            throw RegistryError.invalidURL
        }
        var items = [
            URLQueryItem(name: "limit", value: String(min(max(limit, 1), 60))),
            URLQueryItem(name: "version", value: "latest"),
        ]
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            items.append(URLQueryItem(name: "search", value: trimmed))
        }
        components.queryItems = items
        guard let url = components.url else { throw RegistryError.invalidURL }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("MCPRig/1.0 (macOS)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ... 299).contains(http.statusCode) {
            throw RegistryError.httpStatus(http.statusCode)
        }
        return try Self.parseResponse(data)
    }

    /// Deterministically parses an official MCP Registry `/v0.1/servers` JSON payload.
    public static func parseResponse(_ data: Data) throws -> [DiscoverServerItem] {
        let decoded: RegistryListPayload
        do {
            decoded = try JSONDecoder().decode(RegistryListPayload.self, from: data)
        } catch {
            throw RegistryError.decodingFailed(error.localizedDescription)
        }

        var bestByName: [String: RegistryServerEnvelope] = [:]
        var orderedNames: [String] = []
        for envelope in decoded.servers {
            let status = envelope.meta?.official?.status?.lowercased()
            if status == "deleted" || status == "deprecated" { continue }
            let key = envelope.server.name.lowercased()
            if let existing = bestByName[key] {
                let existingLatest = existing.meta?.official?.isLatest ?? false
                let candidateLatest = envelope.meta?.official?.isLatest ?? false
                if candidateLatest && !existingLatest {
                    bestByName[key] = envelope
                }
            } else {
                bestByName[key] = envelope
                orderedNames.append(key)
            }
        }

        return orderedNames.compactMap { key in
            bestByName[key].flatMap(Self.mapEnvelope)
        }
    }

    private static func mapEnvelope(_ envelope: RegistryServerEnvelope) -> DiscoverServerItem? {
        let spec = envelope.server
        guard let resolved = resolveTransportAndFields(from: spec) else { return nil }
        let parts = spec.name.split(separator: "/", maxSplits: 1).map(String.init)
        let publisher = parts.count == 2 ? parts[0] : "MCP Registry"
        let rawSlug = parts.last ?? spec.name
        let cleanSlug = sanitizeServerSlug(rawSlug)
        let displayName = spec.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? (spec.title ?? rawSlug)
            : prettifyDisplayName(rawSlug)
        let summary = spec.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let category = inferCategory(name: spec.name, summary: summary)

        return DiscoverServerItem(
            id: "registry.\(spec.name.lowercased())",
            serverName: cleanSlug,
            displayName: displayName,
            publisher: publisher,
            summary: summary.isEmpty ? "Official MCP Registry server (\(spec.name))." : summary,
            category: category,
            source: .officialRegistry,
            transport: resolved.transport,
            envFields: resolved.fields,
            estimatedTokens: nil,
            docsURL: spec.websiteUrl ?? spec.repository?.url,
            repoURL: spec.repository?.url,
            tags: [publisher.lowercased(), cleanSlug],
            sfSymbol: category.sfSymbol,
            version: spec.version
        )
    }

    private static func resolveTransportAndFields(
        from spec: RegistryServerSpec
    ) -> (transport: DiscoverTransport, fields: [DiscoverEnvField])? {
        if let remote = spec.remotes?.first(where: { !$0.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            let fields = (remote.headers ?? []).map { hdr in
                DiscoverEnvField(
                    key: hdr.name,
                    label: hdr.name,
                    placeholder: hdr.description ?? "",
                    isSecret: hdr.isSecret ?? true,
                    isRequired: hdr.isRequired ?? false,
                    isHeader: true
                )
            }
            return (.http(url: remote.url), fields)
        }

        guard let pkg = spec.packages?.first(where: { !$0.identifier.isEmpty }),
              let (command, args) = buildPackageLaunch(pkg) else {
            return nil
        }

        let fields = (pkg.environmentVariables ?? []).map { env in
            DiscoverEnvField(
                key: env.name,
                label: env.name,
                placeholder: env.defaultValue ?? env.description ?? "",
                isSecret: env.isSecret ?? looksSecretName(env.name),
                isRequired: env.isRequired ?? false,
                isHeader: false
            )
        }
        return (.stdio(command: command, arguments: args), fields)
    }

    private static func buildPackageLaunch(_ pkg: RegistryPackage) -> (String, [String])? {
        let reg = (pkg.registryType ?? "").lowercased()
        let hint = (pkg.runtimeHint ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let extraArgs = (pkg.packageArguments ?? []).compactMap(\.value).filter { !$0.isEmpty }

        switch reg {
        case "npm":
            let cmd = hint.isEmpty ? "npx" : hint
            return (cmd, ["-y", pkg.identifier] + extraArgs)
        case "pypi":
            let cmd = hint.isEmpty ? "uvx" : hint
            return (cmd, [pkg.identifier] + extraArgs)
        case "oci":
            return ("docker", ["run", "-i", "--rm", pkg.identifier] + extraArgs)
        default:
            guard !hint.isEmpty else { return nil }
            return (hint, [pkg.identifier] + extraArgs)
        }
    }

    private static func sanitizeServerSlug(_ raw: String) -> String {
        let lowered = raw.lowercased()
            .replacingOccurrences(of: "mcp-server-", with: "")
            .replacingOccurrences(of: "server-", with: "")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let cleaned = lowered.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return collapsed.isEmpty ? "mcp-server" : String(collapsed.prefix(36))
    }

    private static func prettifyDisplayName(_ raw: String) -> String {
        raw.replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }

    private static func looksSecretName(_ name: String) -> Bool {
        let upper = name.uppercased()
        return upper.contains("KEY") || upper.contains("TOKEN")
            || upper.contains("SECRET") || upper.contains("PASS")
            || upper.contains("AUTH")
    }

    private static func inferCategory(name: String, summary: String) -> DiscoverCategory {
        let hay = "\(name) \(summary)".lowercased()
        let rules: [(DiscoverCategory, [String])] = [
            (.databases, ["postgres", "sqlite", "mysql", "database", "supabase", "mongo", "neon"]),
            (.cloudInfra, ["aws", "cloud", "docker", "kubernetes", "vercel", "terraform", "kube"]),
            (.designDocs, ["figma", "notion", "design", "docs", "markdown", "wiki"]),
            (.webSearch, ["search", "crawl", "scrape", "browser", "fetch", "web"]),
            (.productivity, ["slack", "linear", "jira", "stripe", "calendar", "email", "notes"]),
        ]
        for (category, keywords) in rules where keywords.contains(where: { hay.contains($0) }) {
            return category
        }
        return .devCode
    }
}

// MARK: - Wire Decodable Models

private struct RegistryListPayload: Decodable {
    let servers: [RegistryServerEnvelope]
}

private struct RegistryServerEnvelope: Decodable {
    let server: RegistryServerSpec
    let meta: RegistryMetaContainer?

    enum CodingKeys: String, CodingKey {
        case server
        case meta = "_meta"
    }
}

private struct RegistryMetaContainer: Decodable {
    let official: RegistryOfficialMeta?

    enum CodingKeys: String, CodingKey {
        case official = "io.modelcontextprotocol.registry/official"
    }
}

private struct RegistryOfficialMeta: Decodable {
    let status: String?
    let isLatest: Bool?
}

private struct RegistryServerSpec: Decodable {
    let name: String
    let title: String?
    let description: String?
    let version: String?
    let websiteUrl: String?
    let repository: RegistryRepository?
    let remotes: [RegistryRemote]?
    let packages: [RegistryPackage]?
}

private struct RegistryRepository: Decodable {
    let url: String?
}

private struct RegistryRemote: Decodable {
    let type: String?
    let url: String
    let headers: [RegistryInputField]?
}

private struct RegistryPackage: Decodable {
    let registryType: String?
    let identifier: String
    let runtimeHint: String?
    let packageArguments: [RegistryArgument]?
    let environmentVariables: [RegistryInputField]?
}

private struct RegistryArgument: Decodable {
    let value: String?
}

private struct RegistryInputField: Decodable {
    let name: String
    let description: String?
    let isRequired: Bool?
    let isSecret: Bool?
    let defaultValue: String?

    enum CodingKeys: String, CodingKey {
        case name
        case description
        case isRequired
        case isSecret
        case defaultValue = "default"
    }
}
