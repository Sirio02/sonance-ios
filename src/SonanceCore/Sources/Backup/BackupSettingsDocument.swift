// `settings.json` of a backup (ADR 0033 #1): a whitelist of user preferences (theme, pressing, recognition switches).
// No diagnostics, no signing data, no sentinels. The document holds plain values by preference key; the app decides
// which keys exist (the whitelist) and reads and writes `UserDefaults`.
import Foundation

public struct BackupSettingsDocument: Codable, Sendable, Equatable {
    public static let currentFormat: Int = 1
    public static let fileName: String = "settings.json"
    public static let maximumEncodedBytes: Int = 1024 * 1024
    /// Longest text value kept.
    public static let maximumStringLength: Int = 200
    /// Most numbers kept in one list value.
    public static let maximumListLength: Int = 64

    public var format: Int
    public var bools: [String: Bool]
    public var strings: [String: String]
    public var numberLists: [String: [Double]]

    public init(
        format: Int = BackupSettingsDocument.currentFormat,
        bools: [String: Bool] = [:],
        strings: [String: String] = [:],
        numberLists: [String: [Double]] = [:]
    ) {
        self.format = format
        self.bools = bools
        self.strings = strings
        self.numberLists = numberLists
    }

    /// Only the allowed keys; text longer than `maximumStringLength`, lists longer than `maximumListLength` and
    /// lists with a non-finite number are dropped. Use it before writing a backup and after reading one.
    public func sanitized(
        allowedBools: Set<String>,
        allowedStrings: Set<String>,
        allowedNumberLists: Set<String>
    ) -> BackupSettingsDocument {
        var kept: BackupSettingsDocument = BackupSettingsDocument(format: format)
        for (key, value) in bools where allowedBools.contains(key) {
            kept.bools[key] = value
        }
        for (key, value) in strings where allowedStrings.contains(key) {
            if value.count <= BackupSettingsDocument.maximumStringLength { kept.strings[key] = value }
        }
        for (key, values) in numberLists where allowedNumberLists.contains(key) {
            if values.count > BackupSettingsDocument.maximumListLength { continue }
            var finite: Bool = true
            for number: Double in values where !number.isFinite { finite = false }
            if finite { kept.numberLists[key] = values }
        }
        return kept
    }

    /// True when no value is held.
    public var isEmpty: Bool {
        return bools.isEmpty && strings.isEmpty && numberLists.isEmpty
    }

    public func encoded() -> [UInt8]? {
        let encoder: JSONEncoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data: Data = try? encoder.encode(self) else { return nil }
        return [UInt8](data)
    }

    /// Nil for empty, oversized or malformed JSON, and for a format this build does not know.
    public static func parse(_ bytes: [UInt8]) -> BackupSettingsDocument? {
        if bytes.isEmpty || bytes.count > maximumEncodedBytes { return nil }
        guard let document: BackupSettingsDocument = try? JSONDecoder().decode(BackupSettingsDocument.self, from: Data(bytes))
        else { return nil }
        return document.format == currentFormat ? document : nil
    }
}
