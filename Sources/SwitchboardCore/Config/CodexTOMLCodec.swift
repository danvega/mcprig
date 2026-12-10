import Foundation

/// Lossless TOML reader/writer for OpenAI Codex CLI (`~/.codex/config.toml`) `[mcp_servers.<name>]` sections.
/// Preserves all unrelated top-level keys, comments, and non-MCP TOML tables intact.
public enum CodexTOMLCodec {
    private struct MutableServer {
        var command: String?
        var args: [String] = []
        var url: String?
        var env: [String: String] = [:]
        var headers: [String: String] = [:]
        var enabled: Bool = true
    }

    public static func parseServers(from tomlText: String, client: MCPClientKind = .codex) -> [MCPServerConfig] {
        var map: [String: MutableServer] = [:]
        var currentServer: String?
        var subtable: String?

        for rawLine in tomlText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = stripInlineComment(String(rawLine)).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("[") && line.hasSuffix("]") && !line.hasPrefix("[[") {
                let header = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if header.hasPrefix("mcp_servers.") {
                    let rest = String(header.dropFirst("mcp_servers.".count))
                    let parts = splitTablePath(rest)
                    currentServer = parts.first
                    subtable = parts.count > 1 ? parts[1] : nil
                    if let name = currentServer, map[name] == nil {
                        map[name] = MutableServer()
                    }
                } else {
                    currentServer = nil
                    subtable = nil
                }
                continue
            }

            guard let serverName = currentServer,
                  let eqIdx = line.firstIndex(of: "=") else { continue }
            let key = unquote(String(line[..<eqIdx]).trimmingCharacters(in: .whitespaces))
            let rawVal = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespaces)

            if subtable == "env" {
                map[serverName]?.env[key] = unquote(rawVal)
            } else if subtable == "http_headers" {
                map[serverName]?.headers[key] = unquote(rawVal)
            } else if subtable == nil {
                applyServerField(key: key, rawVal: rawVal, to: &map[serverName])
            }
        }

        return map.compactMap { name, entry -> MCPServerConfig? in
            let transport: MCPTransport
            if let cmd = entry.command, !cmd.isEmpty {
                transport = .stdio(command: cmd, args: entry.args)
            } else if let url = entry.url, !url.isEmpty {
                transport = .http(url: url, headers: entry.headers, urlFieldName: "url")
            } else {
                return nil
            }
            return MCPServerConfig(
                name: name,
                client: client,
                transport: transport,
                env: entry.env,
                enabled: entry.enabled,
                estimatedSchemaTokens: TokenEstimator.defaultServerEstimate(name: name)
            )
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Rewrites `[mcp_servers.*]` sections in `existingTOML` while keeping all non-MCP lines untouched.
    public static func renderUpdatedTOML(existingTOML: String, servers: [MCPServerConfig]) -> String {
        var keptLines: [String] = []
        var skippingMCP = false

        for rawLine in existingTOML.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && !trimmed.hasPrefix("[[") {
                let header = String(trimmed.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                skippingMCP = header == "mcp_servers" || header.hasPrefix("mcp_servers.")
            }
            if !skippingMCP {
                keptLines.append(line)
            }
        }

        while keptLines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
            keptLines.removeLast()
        }

        var output = keptLines.joined(separator: "\n")
        if !output.isEmpty && !servers.isEmpty {
            output += "\n\n"
        }

        let blocks = servers.sorted { $0.name < $1.name }.map { formatServerBlock($0) }
        output += blocks.joined(separator: "\n\n")
        if !output.isEmpty && !output.hasSuffix("\n") {
            output += "\n"
        }
        return output
    }

    private static func formatServerBlock(_ server: MCPServerConfig) -> String {
        let safeKey = formatTableKey(server.name)
        var lines = ["[mcp_servers.\(safeKey)]"]
        switch server.transport {
        case let .stdio(command, args):
            lines.append("command = \(quote(command))")
            if !args.isEmpty {
                let arr = args.map { quote($0) }.joined(separator: ", ")
                lines.append("args = [\(arr)]")
            }
        case let .http(url, headers, _):
            lines.append("url = \(quote(url))")
            if !headers.isEmpty {
                lines.append("")
                lines.append("[mcp_servers.\(safeKey).http_headers]")
                for key in headers.keys.sorted() {
                    lines.append("\(formatTableKey(key)) = \(quote(headers[key] ?? ""))")
                }
            }
        }
        if !server.enabled {
            lines.append("enabled = false")
        }
        if !server.env.isEmpty {
            lines.append("")
            lines.append("[mcp_servers.\(safeKey).env]")
            for key in server.env.keys.sorted() {
                lines.append("\(formatTableKey(key)) = \(quote(server.env[key] ?? ""))")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func applyServerField(key: String, rawVal: String, to entry: inout MutableServer?) {
        switch key {
        case "command": entry?.command = unquote(rawVal)
        case "url": entry?.url = unquote(rawVal)
        case "enabled": entry?.enabled = rawVal.lowercased() != "false"
        case "args": entry?.args = parseStringArray(rawVal)
        case "env": entry?.env.merge(parseInlineTable(rawVal)) { _, new in new }
        case "http_headers": entry?.headers.merge(parseInlineTable(rawVal)) { _, new in new }
        default: break
        }
    }

    private static func splitTablePath(_ path: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var inQuote = false
        for ch in path {
            if ch == "\"" { inQuote.toggle(); continue }
            if ch == "." && !inQuote {
                parts.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    private static func parseStringArray(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[") && trimmed.hasSuffix("]") else { return [] }
        let inner = String(trimmed.dropFirst().dropLast())
        var items: [String] = []
        var current = ""
        var inQuote = false
        var escaping = false
        for ch in inner {
            if escaping { current.append(ch); escaping = false; continue }
            if ch == "\\" && inQuote { escaping = true; continue }
            if ch == "\"" { inQuote.toggle(); continue }
            if ch == "," && !inQuote {
                let trimmedItem = current.trimmingCharacters(in: .whitespaces)
                if !trimmedItem.isEmpty { items.append(trimmedItem) }
                current = ""
            } else if inQuote {
                current.append(ch)
            }
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { items.append(tail) }
        return items
    }

    private static func parseInlineTable(_ raw: String) -> [String: String] {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("{") && trimmed.hasSuffix("}") else { return [:] }
        var map: [String: String] = [:]
        for pair in trimmed.dropFirst().dropLast().split(separator: ",") {
            if let eq = pair.firstIndex(of: "=") {
                let key = unquote(String(pair[..<eq]).trimmingCharacters(in: .whitespaces))
                let val = unquote(String(pair[pair.index(after: eq)...]).trimmingCharacters(in: .whitespaces))
                if !key.isEmpty { map[key] = val }
            }
        }
        return map
    }

    private static func stripInlineComment(_ line: String) -> String {
        var inQuote = false
        var escaping = false
        var out = ""
        for ch in line {
            if escaping { out.append(ch); escaping = false; continue }
            if ch == "\\" && inQuote { out.append(ch); escaping = true; continue }
            if ch == "\"" { inQuote.toggle(); out.append(ch); continue }
            if ch == "#" && !inQuote { break }
            out.append(ch)
        }
        return out
    }

    private static func formatTableKey(_ key: String) -> String {
        let bareAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        if !key.isEmpty && key.unicodeScalars.allSatisfy({ bareAllowed.contains($0) }) {
            return key
        }
        return quote(key)
    }

    private static func quote(_ str: String) -> String {
        let escaped = str
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func unquote(_ str: String) -> String {
        if (str.hasPrefix("\"") && str.hasSuffix("\"")) || (str.hasPrefix("'") && str.hasSuffix("'")) {
            return String(str.dropFirst().dropLast())
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\\\", with: "\\")
        }
        return str
    }
}
