import Foundation
import SonanceCore

/// The user preferences a backup carries (ADR 0033 #1): the sound settings and the last pressing. A whitelist: no
/// diagnostics, no signing data, no sentinels, no window state. Per-device state (`backup.last`, `backup.includeAudio`)
/// is deliberately not in it.
/// A backup of an earlier release (up to IPA #66) also holds the settings removed in slice 10.1 (theme, turntable,
/// metadata sources and so on): keys outside the whitelist are ignored, when it is staged and when it is applied.
enum BackupSettings {
    // The keys are written out here (not read from `ThemeStore`, a main-actor type) and kept in step by
    // `BackupEngineTests`.
    static let themePressingKey: String = "theme.pressing"

    /// `EqualizerModel` (slice 5.3b): on/off, the preset, the custom gains, the manual preamp (empty = automatic).
    static let equalizerEnabledKey: String = "sound.eq.enabled"
    static let equalizerPresetKey: String = "sound.eq.preset"
    static let equalizerCustomKey: String = "sound.eq.custom"
    static let equalizerPreampKey: String = "sound.eq.preamp"
    /// `SoundSection`'s crossfade length: one number, carried as a list of one so that the format stays version 1.
    static let crossfadeKey: String = "sound.crossfadeSeconds"
    /// `LoudnessCoordinator` (ADR 0067).
    static let evenVolumeKey: String = "sound.alignedVolume"
    /// `AnalogModel` (ADR 0067).
    static let analogKey: String = "sound.analog"

    static let boolKeys: Set<String> = [equalizerEnabledKey, evenVolumeKey, analogKey]
    static let stringKeys: Set<String> = [equalizerPresetKey]
    static let numberListKeys: Set<String> = [themePressingKey, equalizerCustomKey, equalizerPreampKey, crossfadeKey]
    /// Keys of `numberListKeys` whose preference is a single number.
    static let singleNumberKeys: Set<String> = [crossfadeKey]

    /// The values set now. A preference never set is left out, so the restored app keeps its own default for it.
    static func currentDocument(_ defaults: UserDefaults = .standard) -> BackupSettingsDocument {
        var document: BackupSettingsDocument = BackupSettingsDocument()
        for key: String in boolKeys {
            if let value: Bool = defaults.object(forKey: key) as? Bool { document.bools[key] = value }
        }
        for key: String in stringKeys {
            if let value: String = defaults.string(forKey: key) { document.strings[key] = value }
        }
        for key: String in numberListKeys {
            if singleNumberKeys.contains(key) {
                if let value: Double = defaults.object(forKey: key) as? Double { document.numberLists[key] = [value] }
            } else if let value: [Double] = defaults.array(forKey: key) as? [Double] {
                document.numberLists[key] = value
            }
        }
        return document.sanitized(allowedBools: boolKeys, allowedStrings: stringKeys, allowedNumberLists: numberListKeys)
    }

    /// Writes the whitelisted values of `document` to `defaults`. Anything outside the whitelist is ignored.
    static func apply(_ document: BackupSettingsDocument, to defaults: UserDefaults = .standard) {
        let clean: BackupSettingsDocument = document.sanitized(
            allowedBools: boolKeys, allowedStrings: stringKeys, allowedNumberLists: numberListKeys)
        for (key, value) in clean.bools { defaults.set(value, forKey: key) }
        for (key, value) in clean.strings { defaults.set(value, forKey: key) }
        for (key, value) in clean.numberLists {
            if !singleNumberKeys.contains(key) {
                defaults.set(value, forKey: key)
            } else if value.count == 1 {
                defaults.set(value[0], forKey: key)
            }
        }
    }

    /// The JSON of `settings.json` for the preferences now.
    static func currentJSON(_ defaults: UserDefaults = .standard) -> [UInt8]? {
        return currentDocument(defaults).encoded()
    }
}
