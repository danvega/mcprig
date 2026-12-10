import AppKit
import MCPRigCore
import Observation
import Security
import Sparkle

/// Wraps Sparkle 2 (`SPUStandardUpdaterController`) for native automatic updates.
/// Activates only in Developer ID–signed release builds with a valid HTTPS feed and Ed25519 key.
@MainActor
@Observable
final class AppUpdater {
    let readiness: UpdateReadiness
    private(set) var canCheckForUpdates: Bool = false

    var automaticallyChecksForUpdates: Bool = true {
        didSet {
            guard let updater = controller?.updater,
                  updater.automaticallyChecksForUpdates != automaticallyChecksForUpdates else { return }
            updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }

    var automaticallyDownloadsUpdates: Bool = false {
        didSet {
            guard let updater = controller?.updater,
                  updater.automaticallyDownloadsUpdates != automaticallyDownloadsUpdates else { return }
            updater.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates
        }
    }

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?

    var canTriggerCheck: Bool {
        readiness.isReady ? canCheckForUpdates : true
    }

    var versionSummary: String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info["CFBundleVersion"] as? String ?? "1"
        return "Version \(version) (Build \(build))"
    }

    var feedURLDisplay: String {
        let raw = Bundle.main.infoDictionary?["SUFeedURL"] as? String ?? ""
        return raw.isEmpty ? "Not configured" : raw
    }

    init() {
        let info = Bundle.main.infoDictionary ?? [:]
        readiness = UpdateReadiness.evaluate(
            feedURL: info["SUFeedURL"] as? String,
            publicEDKey: info["SUPublicEDKey"] as? String,
            isDeveloperIDSigned: Self.isCurrentBundleDeveloperIDSigned(),
            launchArguments: ProcessInfo.processInfo.arguments
        )

        guard readiness.isReady else { return }

        let standard = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        self.controller = standard
        self.automaticallyChecksForUpdates = standard.updater.automaticallyChecksForUpdates
        self.automaticallyDownloadsUpdates = standard.updater.automaticallyDownloadsUpdates
        self.canCheckForUpdates = standard.updater.canCheckForUpdates
        self.canCheckObservation = standard.updater.observe(
            \.canCheckForUpdates,
            options: [.initial, .new]
        ) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshFromController()
            }
        }
    }

    func checkForUpdates() {
        if let controller {
            controller.checkForUpdates(nil)
            return
        }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Automatic Updates Unavailable in This Build"
        alert.informativeText = readiness.explanation
            ?? "Download a signed release from GitHub Releases or getmcprig.com for automatic updates."
        alert.addButton(withTitle: "Open GitHub Releases")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "https://github.com/danvega/mcprig/releases") {
            NSWorkspace.shared.open(url)
        }
    }

    private func refreshFromController() {
        guard let updater = controller?.updater else { return }
        canCheckForUpdates = updater.canCheckForUpdates
    }

    private static func isCurrentBundleDeveloperIDSigned() -> Bool {
        var selfCode: SecCode?
        guard SecCodeCopySelf(SecCSFlags(), &selfCode) == errSecSuccess, let code = selfCode else {
            return false
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, SecCSFlags(), &staticCode) == errSecSuccess,
              let resolvedStatic = staticCode else {
            return false
        }
        var infoRef: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(resolvedStatic, flags, &infoRef) == errSecSuccess,
              let info = infoRef as? [String: Any],
              let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certs.first else {
            return false
        }
        var commonName: CFString?
        guard SecCertificateCopyCommonName(leaf, &commonName) == errSecSuccess,
              let name = commonName as String? else {
            return false
        }
        return name.hasPrefix("Developer ID Application:")
    }
}
