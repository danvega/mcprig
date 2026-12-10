import Foundation

public enum DiscoverCategory: String, CaseIterable, Identifiable, Sendable, Codable {
    case all
    case devCode
    case cloudInfra
    case databases
    case designDocs
    case productivity
    case webSearch

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "All"
        case .devCode: "Dev & Code"
        case .cloudInfra: "Cloud & Infra"
        case .databases: "Databases"
        case .designDocs: "Design & Docs"
        case .productivity: "Productivity"
        case .webSearch: "Web & Search"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .devCode: "chevron.left.forwardslash.chevron.right"
        case .cloudInfra: "cloud"
        case .databases: "cylinder.split.1x2"
        case .designDocs: "paintbrush.pointed"
        case .productivity: "checkmark.circle"
        case .webSearch: "globe"
        }
    }
}

public enum DiscoverSource: String, Sendable, Codable, Equatable {
    case curated
    case officialRegistry

    public var badgeTitle: String {
        switch self {
        case .curated: "Verified"
        case .officialRegistry: "Official Registry"
        }
    }
}

public struct DiscoverEnvField: Sendable, Identifiable, Equatable, Codable {
    public var id: String { key }
    public let key: String
    public let label: String
    public let placeholder: String
    public let isSecret: Bool
    public let isRequired: Bool
    public let isHeader: Bool

    public init(
        key: String,
        label: String? = nil,
        placeholder: String = "",
        isSecret: Bool = true,
        isRequired: Bool = true,
        isHeader: Bool = false
    ) {
        self.key = key
        self.label = label ?? key
        self.placeholder = placeholder
        self.isSecret = isSecret
        self.isRequired = isRequired
        self.isHeader = isHeader
    }
}

public enum DiscoverTransport: Sendable, Equatable, Codable {
    case stdio(command: String, arguments: [String])
    case http(url: String)

    public var isHTTP: Bool {
        if case .http = self { return true }
        return false
    }

    public var badgeLabel: String {
        isHTTP ? "HTTP" : "STDIO"
    }

    public var commandPreview: String {
        switch self {
        case let .stdio(command, arguments):
            return ([command] + arguments).joined(separator: " ")
        case let .http(url):
            return url
        }
    }
}

public struct DiscoverServerItem: Sendable, Identifiable, Equatable, Codable {
    public let id: String
    public let serverName: String
    public let displayName: String
    public let publisher: String
    public let summary: String
    public let category: DiscoverCategory
    public let source: DiscoverSource
    public let transport: DiscoverTransport
    public let envFields: [DiscoverEnvField]
    public let estimatedTokens: Int?
    public let docsURL: String?
    public let repoURL: String?
    public let tags: [String]
    public let sfSymbol: String
    public let version: String?

    public init(
        id: String,
        serverName: String,
        displayName: String,
        publisher: String,
        summary: String,
        category: DiscoverCategory,
        source: DiscoverSource = .curated,
        transport: DiscoverTransport,
        envFields: [DiscoverEnvField] = [],
        estimatedTokens: Int? = nil,
        docsURL: String? = nil,
        repoURL: String? = nil,
        tags: [String] = [],
        sfSymbol: String = "puzzlepiece.extension",
        version: String? = nil
    ) {
        self.id = id
        self.serverName = serverName
        self.displayName = displayName
        self.publisher = publisher
        self.summary = summary
        self.category = category
        self.source = source
        self.transport = transport
        self.envFields = envFields
        self.estimatedTokens = estimatedTokens
        self.docsURL = docsURL
        self.repoURL = repoURL
        self.tags = tags
        self.sfSymbol = sfSymbol
        self.version = version
    }

    public var hasSecretFields: Bool {
        envFields.contains { $0.isSecret }
    }

    /// Detects whether an existing configured MCP server corresponds to this catalog/registry item
    /// by server name, HTTP endpoint URL, or primary stdio package identifier.
    public func matchesExistingServer(_ existing: MCPServerConfig) -> Bool {
        let existingName = existing.name.lowercased()
        let catalogName = serverName.lowercased()
        if existingName == catalogName {
            return true
        }

        switch (transport, existing.transport) {
        case let (.http(itemURL), .http(existingURL, _, _)):
            return Self.normalizedURLKey(itemURL) == Self.normalizedURLKey(existingURL)
        case let (.stdio(_, itemArgs), .stdio(_, existingArgs)):
            if let pkg = Self.primaryPackageToken(in: itemArgs) {
                return existingArgs.contains { $0.lowercased().contains(pkg) }
            }
            return false
        case let (.http(itemURL), .stdio(_, existingArgs)):
            let host = Self.normalizedURLKey(itemURL)
            return !host.isEmpty && existingArgs.contains { $0.lowercased().contains(host) }
        default:
            return false
        }
    }

    public func toInspectorTarget() -> InspectorTarget {
        switch transport {
        case let .stdio(command, arguments):
            var env: [String: String] = [:]
            for field in envFields where !field.isHeader && !field.placeholder.isEmpty && !field.isSecret {
                env[field.key] = field.placeholder
            }
            return InspectorTarget(
                name: displayName,
                transport: .stdio,
                command: command,
                args: arguments,
                env: env
            )
        case let .http(url):
            return InspectorTarget(
                name: displayName,
                transport: .http,
                url: url
            )
        }
    }

    public func toServerConfig(
        for client: MCPClientKind,
        customServerName: String,
        plainEnv: [String: String] = [:],
        headers: [String: String] = [:]
    ) -> MCPServerConfig {
        let resolvedName = customServerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = resolvedName.isEmpty ? serverName : resolvedName
        switch transport {
        case let .stdio(command, arguments):
            return MCPServerConfig(
                name: finalName,
                client: client,
                transport: .stdio(command: command, args: arguments),
                env: plainEnv,
                enabled: true,
                estimatedSchemaTokens: estimatedTokens ?? 0
            )
        case let .http(url):
            return MCPServerConfig(
                name: finalName,
                client: client,
                transport: .http(url: url, headers: headers),
                env: [:],
                enabled: true,
                estimatedSchemaTokens: estimatedTokens ?? 0
            )
        }
    }

    private static func normalizedURLKey(_ raw: String) -> String {
        guard let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased() else {
            return raw.lowercased()
        }
        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return path.isEmpty ? host : "\(host)/\(path)"
    }

    private static func primaryPackageToken(in args: [String]) -> String? {
        for arg in args {
            let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count < 5 || trimmed.hasPrefix("-") { continue }
            if trimmed.contains("/") || trimmed.contains("-mcp") || trimmed.contains("mcp-") || trimmed.hasPrefix("@") {
                if trimmed.hasPrefix("@") {
                    let parts = trimmed.dropFirst().split(separator: "@", maxSplits: 1)
                    return "@" + String(parts.first ?? "").lowercased()
                }
                let withoutVersion = trimmed.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
                return String(withoutVersion.first ?? "").lowercased()
            }
        }
        return nil
    }
}
