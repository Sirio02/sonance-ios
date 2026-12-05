import Foundation

/// Reads the provisioning profile that Sideloadly embeds, to show the signing expiry.
/// Only dates and entitlement *keys* are reported: values (team, app ID) stay on the device.
struct SigningInfo: Sendable {
    let creation: Date?
    let expiration: Date?
    let entitlementKeys: [String]
    let profileAppGroupCount: Int
    let profileHasExpectedGroup: Bool
    let keychainGroupCount: Int
    let keychainGroupHasWildcard: Bool

    static func load() -> SigningInfo? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
        else { return nil }
        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any]
        else { return nil }
        let entitlements = plist["Entitlements"] as? [String: Any] ?? [:]
        let groups = entitlements["com.apple.security.application-groups"] as? [String] ?? []
        let keychainGroups = entitlements["keychain-access-groups"] as? [String] ?? []
        return SigningInfo(
            creation: plist["CreationDate"] as? Date,
            expiration: plist["ExpirationDate"] as? Date,
            entitlementKeys: entitlements.keys.sorted(),
            profileAppGroupCount: groups.count,
            profileHasExpectedGroup: groups.contains(SpikeShared.appGroupID),
            keychainGroupCount: keychainGroups.count,
            keychainGroupHasWildcard: keychainGroups.contains { $0.hasSuffix("*") }
        )
    }
}
