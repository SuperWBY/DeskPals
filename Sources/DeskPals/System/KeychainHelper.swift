import Foundation
import Security

/// Keychain access for the OpenCode API key.
/// - Loads at most once per launch (in-memory cache).
/// - If the user cancels / denies the Keychain prompt, does not re-prompt that session.
/// - Prefers the data-protection keychain + AfterFirstUnlockThisDeviceOnly; migrates legacy items once.
public enum KeychainHelper {
    private static let service = "com.deskpals.opencode"
    private static let account = "OPENCODE_API_KEY"
    private static let migrationFlagKey = "deskpals.keychain.migrated_dp_v1"
    private static let lock = NSLock()

    private static var cachedKey: String?
    private static var didAttemptLoad = false
    private static var accessDeniedThisSession = false

    /// True when the user canceled/denied Keychain access this launch.
    public static var wasAccessDeniedThisSession: Bool {
        lock.lock()
        defer { lock.unlock() }
        return accessDeniedThisSession
    }

    @discardableResult
    public static func saveAPIKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return deleteAPIKey()
        }
        guard let data = trimmed.data(using: .utf8) else { return false }

        lock.lock()
        defer { lock.unlock() }

        deleteAllMatchingItemsUnlocked()

        if addItemUnlocked(data: data, useDataProtection: true, accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly) {
            cachedKey = trimmed
            didAttemptLoad = true
            accessDeniedThisSession = false
            UserDefaults.standard.set(true, forKey: migrationFlagKey)
            return true
        }

        if addItemUnlocked(data: data, useDataProtection: false, accessible: kSecAttrAccessibleAfterFirstUnlock) {
            cachedKey = trimmed
            didAttemptLoad = true
            accessDeniedThisSession = false
            return true
        }
        return false
    }

    /// Lazy, once-per-launch Keychain read. Subsequent calls return the memory cache
    /// (or nil if access was denied this session) without prompting again.
    public static func loadAPIKey() -> String? {
        lock.lock()
        defer { lock.unlock() }

        if accessDeniedThisSession {
            return nil
        }
        if didAttemptLoad {
            return cachedKey
        }
        didAttemptLoad = true

        switch copyMatchingUnlocked(useDataProtection: true) {
        case .success(let value):
            cachedKey = value
            return value
        case .denied:
            accessDeniedThisSession = true
            cachedKey = nil
            return nil
        case .notFound, .other:
            break
        }

        switch copyMatchingUnlocked(useDataProtection: false) {
        case .success(let value):
            cachedKey = value
            // One-time migrate legacy item into data-protection keychain under current codesign ACL.
            if !UserDefaults.standard.bool(forKey: migrationFlagKey) {
                migrateLegacyItemUnlocked(value)
            }
            return value
        case .denied:
            accessDeniedThisSession = true
            cachedKey = nil
            return nil
        case .notFound, .other:
            cachedKey = nil
            return nil
        }
    }

    /// Clears the deny flag and cache, then tries Keychain again (e.g. Settings 「重试读取」).
    @discardableResult
    public static func retryLoadAPIKey() -> String? {
        lock.lock()
        accessDeniedThisSession = false
        didAttemptLoad = false
        cachedKey = nil
        lock.unlock()
        return loadAPIKey()
    }

    @discardableResult
    public static func deleteAPIKey() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        deleteAllMatchingItemsUnlocked()
        cachedKey = nil
        didAttemptLoad = true
        accessDeniedThisSession = false
        return true
    }

    // MARK: - Internals

    private enum ReadResult {
        case success(String)
        case denied
        case notFound
        case other
    }

    private static func baseQuery(useDataProtection: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if useDataProtection {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    private static func copyMatchingUnlocked(useDataProtection: Bool) -> ReadResult {
        var query = baseQuery(useDataProtection: useDataProtection)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data,
                  let string = String(data: data, encoding: .utf8),
                  !string.isEmpty else {
                return .notFound
            }
            return .success(string)
        case errSecItemNotFound:
            return .notFound
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed:
            return .denied
        default:
            return .other
        }
    }

    private static func addItemUnlocked(
        data: Data,
        useDataProtection: Bool,
        accessible: CFString
    ) -> Bool {
        var attrs = baseQuery(useDataProtection: useDataProtection)
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = accessible
        attrs[kSecAttrLabel as String] = "DeskPals OpenCode API Key"
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    private static func deleteAllMatchingItemsUnlocked() {
        SecItemDelete(baseQuery(useDataProtection: true) as CFDictionary)
        SecItemDelete(baseQuery(useDataProtection: false) as CFDictionary)
    }

    private static func migrateLegacyItemUnlocked(_ value: String) {
        guard let data = value.data(using: .utf8) else { return }
        deleteAllMatchingItemsUnlocked()
        if addItemUnlocked(
            data: data,
            useDataProtection: true,
            accessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ) {
            UserDefaults.standard.set(true, forKey: migrationFlagKey)
            return
        }
        // Keep a working legacy copy if DP write fails.
        _ = addItemUnlocked(
            data: data,
            useDataProtection: false,
            accessible: kSecAttrAccessibleAfterFirstUnlock
        )
    }
}
