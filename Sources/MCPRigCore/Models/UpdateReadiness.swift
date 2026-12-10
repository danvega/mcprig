import Foundation

/// Pure-Swift readiness evaluator for Sparkle 2 automatic updates.
/// Keeps update eligibility logic 100% deterministic and unit-testable inside `MCPRigCore`.
public enum UpdateReadiness: Equatable, Sendable {
    case ready
    case disabledForAudit
    case missingFeedURL
    case insecureFeedURL
    case missingPublicKey
    case invalidPublicKey
    case unsignedDevelopmentBuild

    public var isReady: Bool {
        self == .ready
    }

    public var statusTitle: String {
        switch self {
        case .ready:
            "Automatic updates active"
        case .disabledForAudit:
            "Paused during visual audit"
        case .missingFeedURL, .insecureFeedURL:
            "Update feed not configured"
        case .missingPublicKey, .invalidPublicKey:
            "Signing key pending release setup"
        case .unsignedDevelopmentBuild:
            "Local development build"
        }
    }

    public var explanation: String? {
        switch self {
        case .ready:
            nil
        case .disabledForAudit:
            "Automatic update checks are paused while running automated visual audits."
        case .missingFeedURL:
            "This build does not specify a Sparkle SUFeedURL in Info.plist."
        case .insecureFeedURL:
            "Sparkle update feeds must use HTTPS."
        case .missingPublicKey:
            "Automatic updates activate once a Sparkle Ed25519 public key (SUPublicEDKey) is configured for release."
        case .invalidPublicKey:
            "SUPublicEDKey in Info.plist is not a valid 32-byte base64 Ed25519 public key."
        case .unsignedDevelopmentBuild:
            "Automatic updates only run in Developer ID–signed release builds downloaded from GitHub Releases or getmcprig.com."
        }
    }

    public static func evaluate(
        feedURL: String?,
        publicEDKey: String?,
        isDeveloperIDSigned: Bool,
        launchArguments: [String] = []
    ) -> UpdateReadiness {
        if launchArguments.contains("--visual-audit") {
            return .disabledForAudit
        }
        let cleanFeed = feedURL?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanFeed.isEmpty, let url = URL(string: cleanFeed), url.host != nil else {
            return .missingFeedURL
        }
        guard url.scheme?.lowercased() == "https" else {
            return .insecureFeedURL
        }
        let cleanKey = publicEDKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !cleanKey.isEmpty else {
            return .missingPublicKey
        }
        guard let decoded = Data(base64Encoded: cleanKey), decoded.count == 32 else {
            return .invalidPublicKey
        }
        guard isDeveloperIDSigned else {
            return .unsignedDevelopmentBuild
        }
        return .ready
    }
}
