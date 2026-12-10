import Foundation
@testable import MCPRigCore
import Testing

@Suite("Sparkle Update Readiness Suite")
struct UpdateReadinessTests {
    private static let validBase64EDKey = Data(repeating: 0x42, count: 32).base64EncodedString()

    @Test("Developer ID release build with HTTPS feed and valid 32-byte Ed25519 key is ready")
    func readyWhenFullyConfigured() {
        let state = UpdateReadiness.evaluate(
            feedURL: "https://getmcprig.com/appcast.xml",
            publicEDKey: Self.validBase64EDKey,
            isDeveloperIDSigned: true,
            launchArguments: ["/Applications/MCP Rig.app/Contents/MacOS/MCP Rig"]
        )
        #expect(state == .ready)
        #expect(state.isReady)
        #expect(state.explanation == nil)
    }

    @Test("Disables Sparkle during --visual-audit runs")
    func disabledDuringVisualAudit() {
        let state = UpdateReadiness.evaluate(
            feedURL: "https://getmcprig.com/appcast.xml",
            publicEDKey: Self.validBase64EDKey,
            isDeveloperIDSigned: true,
            launchArguments: ["MCP Rig", "--visual-audit", "/tmp/out"]
        )
        #expect(state == .disabledForAudit)
        #expect(!state.isReady)
    }

    @Test("Rejects missing or insecure HTTP feed URLs")
    func validatesFeedURL() {
        let missing = UpdateReadiness.evaluate(
            feedURL: "",
            publicEDKey: Self.validBase64EDKey,
            isDeveloperIDSigned: true
        )
        #expect(missing == .missingFeedURL)
        #expect(
            UpdateReadiness.evaluate(
                feedURL: "http://getmcprig.com/appcast.xml",
                publicEDKey: Self.validBase64EDKey,
                isDeveloperIDSigned: true
            ) == .insecureFeedURL
        )
    }

    @Test("Rejects missing or malformed Ed25519 keys and unsigned dev builds")
    func validatesKeyAndSignature() {
        #expect(
            UpdateReadiness.evaluate(
                feedURL: "https://getmcprig.com/appcast.xml",
                publicEDKey: "",
                isDeveloperIDSigned: true
            ) == .missingPublicKey
        )
        #expect(
            UpdateReadiness.evaluate(
                feedURL: "https://getmcprig.com/appcast.xml",
                publicEDKey: "not-a-32-byte-key",
                isDeveloperIDSigned: true
            ) == .invalidPublicKey
        )
        #expect(
            UpdateReadiness.evaluate(
                feedURL: "https://getmcprig.com/appcast.xml",
                publicEDKey: Self.validBase64EDKey,
                isDeveloperIDSigned: false
            ) == .unsignedDevelopmentBuild
        )
    }
}
