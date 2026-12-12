import Foundation

/// Official documentation, repository, and GitHub feedback links for MCP Rig.
public enum SupportLinks {
    public static let websiteURL = URL(string: "https://getmcprig.com")
    public static let repositoryURL = URL(string: "https://github.com/danvega/mcprig")
    public static let documentationURL = URL(string: "https://github.com/danvega/mcprig/tree/main/docs")
    public static let troubleshootingURL = URL(string: "https://github.com/danvega/mcprig/blob/main/docs/troubleshooting.md")
    public static let discussionsURL = URL(string: "https://github.com/danvega/mcprig/discussions")
    public static let releasesURL = URL(string: "https://github.com/danvega/mcprig/releases")
    public static let featureRequestURL = URL(
        string: "https://github.com/danvega/mcprig/issues/new?template=feature_request.yml"
    )
    public static let securityAdvisoryURL = URL(
        string: "https://github.com/danvega/mcprig/security/advisories/new"
    )

    /// Builds a GitHub Bug Report Issue Form URL pre-populated with safe version metadata (never user configs/secrets).
    public static func bugReportURL(
        appVersion: String,
        buildNumber: String? = nil,
        macOSVersion: String,
        architecture: String = currentArchitecture
    ) -> URL? {
        guard var components = URLComponents(string: "https://github.com/danvega/mcprig/issues/new") else {
            return nil
        }
        let versionValue: String
        if let build = buildNumber?.trimmingCharacters(in: .whitespacesAndNewlines), !build.isEmpty {
            versionValue = "\(appVersion) (\(build))"
        } else {
            versionValue = appVersion
        }
        let osValue = "macOS \(macOSVersion) (\(architecture))"
        components.queryItems = [
            URLQueryItem(name: "template", value: "bug_report.yml"),
            URLQueryItem(name: "app_version", value: versionValue),
            URLQueryItem(name: "macos_version", value: osValue),
        ]
        return components.url
    }

    /// Convenience helper using the running app bundle and host macOS version.
    public static func currentBugReportURL(bundle: Bundle = .main) -> URL? {
        let shortVersion = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let buildNumber = bundle.infoDictionary?["CFBundleVersion"] as? String
        let osVersion = ProcessInfo.processInfo.operatingSystemVersion
        let osString = "\(osVersion.majorVersion).\(osVersion.minorVersion).\(osVersion.patchVersion)"
        return bugReportURL(
            appVersion: shortVersion,
            buildNumber: buildNumber,
            macOSVersion: osString
        )
    }

    public static var currentArchitecture: String {
        #if arch(arm64)
        "arm64"
        #elseif arch(x86_64)
        "x86_64"
        #else
        "unknown"
        #endif
    }
}
