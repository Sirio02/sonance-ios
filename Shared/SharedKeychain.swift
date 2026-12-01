import Foundation
import Security

/// Spike S0.1b: free Sideloadly signing gives no App Group, so this checks whether the app and the widget can
/// share small values through a keychain access group instead. The team prefix is resolved at runtime from the
/// default access group and is never logged, shown or written outside the keychain.
enum SharedKeychain {
    static let appWriteKey = "app.lastWrite"
    static let widgetRenderKey = "widget.lastRender"

    private static let groupSuffix = "io.github.sirio02.sonance.shared"
    private static let service = "io.github.sirio02.sonance.spike"
    private static let probeAccount = "teamPrefixProbe"

    /// `<TEAM>.io.github.sirio02.sonance.shared`, or nil plus the status that blocked the lookup.
    static func accessGroup() -> (group: String?, status: OSStatus) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: probeAccount,
            kSecReturnAttributes as String: true,
        ]
        var result: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = Data()
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(add as CFDictionary, &result)
        }
        guard status == errSecSuccess,
              let attributes = result as? [String: Any],
              let defaultGroup = attributes[kSecAttrAccessGroup as String] as? String,
              let prefix = defaultGroup.split(separator: ".").first
        else { return (nil, status == errSecSuccess ? errSecInternalComponent : status) }
        return ("\(prefix).\(groupSuffix)", status)
    }

    /// Stores a timestamp in the shared group. Returns the keychain status (0 = ok).
    @discardableResult
    static func write(_ date: Date, key: String) -> OSStatus {
        let lookup = accessGroup()
        guard let group = lookup.group else { return lookup.status }
        let match = itemQuery(key: key, group: group)
        let data = Data(String(date.timeIntervalSince1970).utf8)
        var status = SecItemUpdate(match as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = match
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(add as CFDictionary, nil)
        }
        return status
    }

    /// Reads a timestamp from the shared group.
    static func read(key: String) -> (date: Date?, status: OSStatus) {
        let lookup = accessGroup()
        guard let group = lookup.group else { return (nil, lookup.status) }
        var query = itemQuery(key: key, group: group)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let seconds = Double(String(decoding: data, as: UTF8.self))
        else { return (nil, status) }
        return (Date(timeIntervalSince1970: seconds), status)
    }

    /// Short label for the report: "ok", "manca entitlement", "assente" or the raw code.
    static func label(_ status: OSStatus) -> String {
        switch status {
        case errSecSuccess: "ok"
        case errSecMissingEntitlement: "NO: manca entitlement (\(status))"
        case errSecItemNotFound: "assente"
        case errSecInteractionNotAllowed: "NO: telefono bloccato (\(status))"
        default: "NO (\(status))"
        }
    }

    private static func itemQuery(key: String, group: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrAccessGroup as String: group,
        ]
    }
}
