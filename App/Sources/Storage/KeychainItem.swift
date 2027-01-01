import Foundation
import Security

/// One generic password in the app's own keychain, on this device only: never in a backup, never in the preferences, never in
/// a log. The calls block for a few milliseconds: not on the main actor.
struct KeychainItem: Sendable {
    enum Answer: Sendable, Equatable {
        case found(Data)
        case empty
        /// The Keychain did not answer (locked): nothing is known, and nothing is to be replaced.
        case unreadable
    }

    let service: String
    let account: String

    private var base: [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    func read() -> Answer {
        var query: [String: Any] = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status: OSStatus = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return .empty }
        guard status == errSecSuccess else { return .unreadable }
        guard let data: Data = item as? Data else { return .empty }
        return .found(data)
    }

    func write(_ data: Data) -> Bool {
        let update: OSStatus = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return true }
        guard update == errSecItemNotFound else { return false }
        var item: [String: Any] = base
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func clear() -> Bool {
        let status: OSStatus = SecItemDelete(base as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
