import Foundation

/// Calibrated deterministic token estimator for MCP JSON schemas and JSON-RPC payloads.
public enum TokenEstimator {
    /// Context window presets for visualizing MCP schema overhead.
    public enum ContextBudgetPreset: Int, CaseIterable, Sendable, Identifiable {
        case standard128K = 128_000
        case claude200K = 200_000
        case extended1M = 1_000_000

        public var id: Int { rawValue }

        public var label: String {
            switch self {
            case .standard128K: "128K Context"
            case .claude200K: "200K Context (Claude)"
            case .extended1M: "1M Extended Context"
            }
        }
    }

    /// Estimates BPE token count for JSON/code payloads (~3.5 chars/token plus JSON structural overhead).
    public static func estimateTokens(for text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        let utf8Count = text.utf8.count
        var structuralPunctuation = 0
        for byte in text.utf8 {
            switch byte {
            case 0x7B, 0x7D, 0x5B, 0x5D, 0x3A, 0x2C, 0x22: // { } [ ] : , "
                structuralPunctuation += 1
            default:
                break
            }
        }
        // JSON punctuation frequently splits into separate tokens; blend char count with structural density.
        let base = Double(utf8Count) / 3.7
        let punctuationAdjustment = Double(structuralPunctuation) * 0.12
        return max(1, Int((base + punctuationAdjustment).rounded()))
    }

    /// Estimates token cost of a raw JSON object (e.g., an individual MCP tool definition).
    public static func estimateTokens(forJSONObject object: Any) -> Int {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: []),
              let string = String(data: data, encoding: .utf8) else {
            return 0
        }
        return estimateTokens(for: string)
    }

    /// Baseline estimate for well-known MCP servers prior to live `tools/list` probing.
    public static func defaultServerEstimate(name: String) -> Int {
        let lower = name.lowercased()
        if lower.contains("github") { return 14_200 }
        if lower.contains("playwright") || lower.contains("browser") { return 9_800 }
        if lower.contains("stripe") { return 7_400 }
        if lower.contains("linear") || lower.contains("jira") { return 6_500 }
        if lower.contains("postgres") || lower.contains("sql") { return 2_800 }
        if lower.contains("filesystem") || lower.contains("files") { return 3_400 }
        if lower.contains("slack") { return 5_100 }
        if lower.contains("clearing") || lower.contains("wrap") || lower.contains("dvaas") { return 1_900 }
        return 2_200
    }

    public static func formatCompact(_ tokens: Int) -> String {
        if tokens >= 1_000_000 {
            return String(format: "%.1fM", Double(tokens) / 1_000_000.0)
        }
        if tokens >= 1_000 {
            return String(format: "%.1fK", Double(tokens) / 1_000.0)
        }
        return "\(tokens)"
    }
}
