import Foundation
import Testing
@testable import MCPRigCore

@Suite("SupportLinks")
struct SupportLinksTests {
    @Test("Static documentation and feedback URLs point to official HTTPS hosts")
    func staticURLsAreValidHTTPS() throws {
        let urls = [
            SupportLinks.websiteURL,
            SupportLinks.repositoryURL,
            SupportLinks.documentationURL,
            SupportLinks.troubleshootingURL,
            SupportLinks.discussionsURL,
            SupportLinks.releasesURL,
            SupportLinks.featureRequestURL,
            SupportLinks.securityAdvisoryURL,
        ]
        for candidate in urls {
            let url = try #require(candidate)
            #expect(url.scheme == "https")
            #expect(url.host == "github.com" || url.host == "getmcprig.com")
        }
    }

    @Test("Bug report URL pre-fills app_version and macos_version query items for GitHub Issue Form")
    func bugReportURLPreFillsVersionMetadata() throws {
        let url = try #require(
            SupportLinks.bugReportURL(
                appVersion: "1.0.0",
                buildNumber: "38",
                macOSVersion: "15.4.1",
                architecture: "arm64"
            )
        )
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = Dictionary(
            uniqueKeysWithValues: (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        )

        #expect(components?.host == "github.com")
        #expect(components?.path == "/danvega/mcprig/issues/new")
        #expect(items["template"] == "bug_report.yml")
        #expect(items["app_version"] == "1.0.0 (38)")
        #expect(items["macos_version"] == "macOS 15.4.1 (arm64)")
    }

    @Test("Bug report URL omits parentheses when build number is absent")
    func bugReportURLWithoutBuildNumber() throws {
        let url = try #require(
            SupportLinks.bugReportURL(
                appVersion: "1.1.0",
                buildNumber: nil,
                macOSVersion: "15.5.0",
                architecture: "arm64"
            )
        )
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let items = Dictionary(
            uniqueKeysWithValues: (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        )
        #expect(items["app_version"] == "1.1.0")
    }
}
