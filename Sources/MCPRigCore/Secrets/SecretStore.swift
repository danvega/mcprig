import Foundation
import OSLog
import Security

/// Abstraction for secure credential storage so tests and Demo Mode never touch the real Keychain.
public protocol SecretStore: Sendable {
    func setSecret(_ value: String, account: String) throws
    func getSecret(account: String) throws -> String?
    func deleteSecret(account: String) throws
    func listAccounts() throws -> [String]
}

public extension SecretStore {
    /// Reads all stored secret values for memory-only redaction (e.g., before exporting traffic traces).
    func allSecretValues() -> [String] {
        guard let accounts = try? listAccounts() else { return [] }
        return accounts.compactMap { try? getSecret(account: $0) }
    }
}

public enum SecretStoreError: Error, LocalizedError, Sendable {
    case encodingFailed
    case keychainStatus(OSStatus, String)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            "Failed to encode or decode secret UTF-8 payload."
        case let .keychainStatus(status, operation):
            "Keychain \(operation) failed with OSStatus \(status)."
        }
    }
}

/// Helper for formatting and parsing Keychain secret references stored inside MCP configs.
/// Example: `keychain://mcprig/claudeDesktop/github/GITHUB_PERSONAL_ACCESS_TOKEN`
public enum KeychainReference {
    public static let prefix = "keychain://mcprig/"
    public static let legacyPrefix = "keychain://switchboard/"

    public static func makeReference(client: MCPClientKind, serverName: String, key: String) -> String {
        "\(prefix)\(encode(client.rawValue))/\(encode(serverName))/\(encode(key))"
    }

    public static func makeReference(serverName: String, key: String) -> String {
        "\(prefix)\(encode(serverName))/\(encode(key))"
    }

    public static func accountName(fromReference value: String) -> String? {
        for candidate in [prefix, legacyPrefix] where value.hasPrefix(candidate) {
            let remainder = String(value.dropFirst(candidate.count))
            return remainder.isEmpty ? nil : remainder
        }
        return nil
    }

    public static func isReference(_ value: String) -> Bool {
        accountName(fromReference: value) != nil
    }

    private static func encode(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._"))
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }
}

/// Resolves the active binary's first `keychain-access-groups` entitlement dynamically
/// so `MCP Rig.app` and `mcprig-proxy` share items seamlessly on Developer ID signed builds,
/// while gracefully returning `nil` on ad-hoc or unsigned local dev builds.
public enum KeychainAccessGroupResolver {
    /// Cached once per process since a running binary's code-signing entitlements are immutable.
    public static let cachedAccessGroup: String? = resolveCurrentSigningAccessGroup()

    public static func currentSigningAccessGroup() -> String? {
        cachedAccessGroup
    }

    private static func resolveCurrentSigningAccessGroup() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let selfCode = code else {
            return nil
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess, let sCode = staticCode else {
            return nil
        }
        var infoCF: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(sCode, flags, &infoCF) == errSecSuccess,
              let info = infoCF as? [String: Any],
              let entitlements = info[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
              let groups = entitlements["keychain-access-groups"] as? [String],
              let first = groups.first,
              !first.isEmpty,
              !first.contains("$(") else {
            return nil
        }
        return first
    }
}

/// Real macOS Keychain implementation using Security.framework with Data Protection Keychain
/// and automatic signing access-group resolution + graceful fallback on unsigned local builds (`-34018`).
public struct KeychainSecretStore: SecretStore, Sendable {
    public let service: String
    public let accessGroup: String?
    public let useDataProtectionKeychain: Bool
    private static let logger = Logger(subsystem: "dev.danvega.mcprig", category: "KeychainSecretStore")

    public init(
        service: String = "dev.danvega.mcprig.secrets",
        accessGroup: String? = KeychainAccessGroupResolver.currentSigningAccessGroup(),
        useDataProtectionKeychain: Bool = true
    ) {
        self.service = service
        self.accessGroup = accessGroup
        self.useDataProtectionKeychain = useDataProtectionKeychain
    }

    private func baseQuery(account: String? = nil, dataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
        if let account {
            query[kSecAttrAccount as String] = account
        }
        if dataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
            if let accessGroup {
                query[kSecAttrAccessGroup as String] = accessGroup
            }
        }
        return query
    }

    public func setSecret(_ value: String, account: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw SecretStoreError.encodingFailed
        }
        do {
            try performSetSecret(data: data, account: account, dataProtection: useDataProtectionKeychain)
        } catch let SecretStoreError.keychainStatus(status, _)
            where status == errSecMissingEntitlement && useDataProtectionKeychain {
            Self.logger.warning("Data Protection Keychain entitlement unavailable; falling back to login Keychain.")
            try performSetSecret(data: data, account: account, dataProtection: false)
        }
    }

    private func performSetSecret(data: Data, account: String, dataProtection: Bool) throws {
        let query = baseQuery(account: account, dataProtection: dataProtection)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            Self.logger.info("Updated Keychain secret for account \(account, privacy: .private)")
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw SecretStoreError.keychainStatus(addStatus, "add")
            }
            Self.logger.info("Stored Keychain secret for account \(account, privacy: .private)")
            return
        }

        throw SecretStoreError.keychainStatus(updateStatus, "update")
    }

    public func getSecret(account: String) throws -> String? {
        do {
            if let value = try performGetSecret(account: account, service: service, dataProtection: useDataProtectionKeychain) {
                return value
            }
            if service == "dev.danvega.mcprig.secrets" {
                return try performGetSecret(
                    account: account,
                    service: "dev.danvega.switchboard.secrets",
                    dataProtection: useDataProtectionKeychain
                )
            }
            return nil
        } catch let SecretStoreError.keychainStatus(status, _)
            where status == errSecMissingEntitlement && useDataProtectionKeychain {
            if let value = try performGetSecret(account: account, service: service, dataProtection: false) {
                return value
            }
            if service == "dev.danvega.mcprig.secrets" {
                return try performGetSecret(
                    account: account,
                    service: "dev.danvega.switchboard.secrets",
                    dataProtection: false
                )
            }
            return nil
        }
    }

    private func performGetSecret(account: String, service svc: String, dataProtection: Bool) throws -> String? {
        var query = baseQuery(account: account, dataProtection: dataProtection)
        query[kSecAttrService as String] = svc
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw SecretStoreError.keychainStatus(status, "read")
        }
        guard let data = result as? Data, let decoded = String(data: data, encoding: .utf8) else {
            throw SecretStoreError.encodingFailed
        }
        return decoded
    }

    public func deleteSecret(account: String) throws {
        do {
            try performDeleteSecret(account: account, dataProtection: useDataProtectionKeychain)
        } catch let SecretStoreError.keychainStatus(status, _)
            where status == errSecMissingEntitlement && useDataProtectionKeychain {
            try performDeleteSecret(account: account, dataProtection: false)
        }
    }

    private func performDeleteSecret(account: String, dataProtection: Bool) throws {
        let query = baseQuery(account: account, dataProtection: dataProtection)
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecItemNotFound || status == errSecSuccess { return }
        throw SecretStoreError.keychainStatus(status, "delete")
    }

    public func listAccounts() throws -> [String] {
        do {
            return try performListAccounts(dataProtection: useDataProtectionKeychain)
        } catch let SecretStoreError.keychainStatus(status, _)
            where status == errSecMissingEntitlement && useDataProtectionKeychain {
            return try performListAccounts(dataProtection: false)
        }
    }

    private func performListAccounts(dataProtection: Bool) throws -> [String] {
        var query = baseQuery(dataProtection: dataProtection)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else {
            throw SecretStoreError.keychainStatus(status, "list")
        }
        guard let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }
}

/// Thread-safe in-memory SecretStore backed by OSAllocatedUnfairLock for tests, evals, and Demo Mode.
public final class InMemorySecretStore: SecretStore, Sendable {
    private let storage: OSAllocatedUnfairLock<[String: String]>

    public init(initial: [String: String] = [:]) {
        self.storage = OSAllocatedUnfairLock(initialState: initial)
    }

    public func setSecret(_ value: String, account: String) throws {
        storage.withLock { $0[account] = value }
    }

    public func getSecret(account: String) throws -> String? {
        storage.withLock { $0[account] }
    }

    public func deleteSecret(account: String) throws {
        storage.withLock { _ = $0.removeValue(forKey: account) }
    }

    public func listAccounts() throws -> [String] {
        storage.withLock { Array($0.keys).sorted() }
    }
}
