import CryptoKit
import Foundation

/// Represents the current commercial Indie License / Trial state of Switchboard.
public enum LicenseStatus: Sendable, Equatable {
    case trial(daysRemaining: Int)
    case trialExpired
    case licensed(maskedKey: String, email: String, activatedAt: Date)

    public var badgeTitle: String {
        switch self {
        case let .trial(days): "Trial (\(days)d left)"
        case .trialExpired: "Trial Ended"
        case .licensed: "Pro License Active"
        }
    }

    public var isLicensed: Bool {
        if case .licensed = self { return true }
        return false
    }
}

public enum LicenseError: Error, LocalizedError, Sendable {
    case invalidKeyFormat
    case invalidEmail

    public var errorDescription: String? {
        switch self {
        case .invalidKeyFormat:
            "License key must match format SB1-XXXX-XXXX-XXXX-XXXX."
        case .invalidEmail:
            "Please enter the email address associated with your Switchboard license."
        }
    }
}

/// Offline-first, privacy-respecting Indie License manager (stores only masked key + SHA-256 digest
/// in `0600` JSON — ready to plug into Lemon Squeezy / Gumroad / Paddle activation endpoints).
public actor LicenseManager {
    private struct StoredLicense: Codable, Sendable {
        let maskedKey: String
        let keySHA256: String
        let email: String
        let activatedAt: Date
    }

    private struct TrialRecord: Codable, Sendable {
        let startedAt: Date
    }

    public typealias RemoteVerifier = @Sendable (_ key: String, _ email: String) async throws -> Bool

    private let licenseURL: URL
    private let trialURL: URL
    private let trialDurationDays: Int
    private let remoteVerifier: RemoteVerifier?

    public init(
        storageRoot: URL,
        trialDurationDays: Int = 14,
        remoteVerifier: RemoteVerifier? = nil
    ) {
        self.licenseURL = storageRoot.appendingPathComponent("license.json")
        self.trialURL = storageRoot.appendingPathComponent("trial.json")
        self.trialDurationDays = trialDurationDays
        self.remoteVerifier = remoteVerifier
    }

    /// Validates Indie License key format (`SB1-XXXX-XXXX-XXXX-XXXX`, uppercase alphanumeric segments).
    public static func isValidKeyFormat(_ rawKey: String) -> Bool {
        let cleaned = rawKey.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let parts = cleaned.split(separator: "-")
        guard parts.count == 5, parts[0] == "SB1" else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return parts.dropFirst().allSatisfy { segment in
            segment.count == 4 && segment.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
    }

    public func currentStatus(now: Date = Date()) -> LicenseStatus {
        if let data = try? Data(contentsOf: licenseURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let stored = try? decoder.decode(StoredLicense.self, from: data) {
                return .licensed(
                    maskedKey: stored.maskedKey,
                    email: stored.email,
                    activatedAt: stored.activatedAt
                )
            }
        }

        let startDate = loadOrStartTrial(now: now)
        let elapsedDays = max(0, Calendar.current.dateComponents([.day], from: startDate, to: now).day ?? 0)
        let remaining = trialDurationDays - elapsedDays
        return remaining > 0 ? .trial(daysRemaining: remaining) : .trialExpired
    }

    @discardableResult
    public func activate(key: String, email: String, now: Date = Date()) async throws -> LicenseStatus {
        let normalizedKey = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalizedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard Self.isValidKeyFormat(normalizedKey) else {
            throw LicenseError.invalidKeyFormat
        }
        guard normalizedEmail.contains("@"), normalizedEmail.contains(".") else {
            throw LicenseError.invalidEmail
        }

        if let remoteVerifier {
            let ok = try await remoteVerifier(normalizedKey, normalizedEmail)
            guard ok else { throw LicenseError.invalidKeyFormat }
        }

        let digest = SHA256.hash(data: Data(normalizedKey.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        let suffix = String(normalizedKey.suffix(4))
        let masked = "SB1-••••-••••-••••-\(suffix)"

        let record = StoredLicense(
            maskedKey: masked,
            keySHA256: digest,
            email: normalizedEmail,
            activatedAt: now
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(record)
        try SecureFileIO.writePrivateFile(data, to: licenseURL)

        return .licensed(maskedKey: masked, email: normalizedEmail, activatedAt: now)
    }

    public func deactivate() throws {
        if FileManager.default.fileExists(atPath: licenseURL.path) {
            try FileManager.default.removeItem(at: licenseURL)
        }
    }

    private func loadOrStartTrial(now: Date) -> Date {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: trialURL),
           let record = try? decoder.decode(TrialRecord.self, from: data) {
            return record.startedAt
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(TrialRecord(startedAt: now)) {
            try? SecureFileIO.writePrivateFile(data, to: trialURL)
        }
        return now
    }
}
