import Foundation
import Observation
import SonanceAudio

/// The equalizer's state (slice 5.3b, ADR 0040): on/off, the choice (a preset or the user's own curve), the ten custom
/// gains and the preamp (automatic by default, or manual). Every change is handed to `apply` (also during a drag);
/// `UserDefaults` is written only after a discrete action or at the end of a drag.
@MainActor
@Observable
final class EqualizerModel {
    /// What the sliders show: one of the presets, or the stored custom curve ("Personalizzato").
    enum Choice: Hashable, Sendable {
        case preset(EQPreset)
        case custom

        static let customValue: String = "custom"

        /// Value stored under `sound.eq.preset`.
        var storageValue: String {
            switch self {
            case .preset(let preset): return preset.rawValue
            case .custom: return Choice.customValue
            }
        }

        init?(storageValue: String) {
            if storageValue == Choice.customValue {
                self = .custom
            } else if let preset: EQPreset = EQPreset(rawValue: storageValue) {
                self = .preset(preset)
            } else {
                return nil
            }
        }

        /// Italian name, for Diagnostics (the screen uses localized keys).
        var italianName: String {
            switch self {
            case .preset(let preset):
                switch preset {
                case .flat: return "Piatto"
                case .bassBoost: return "Bassi"
                case .voice: return "Voce"
                case .warmVinyl: return "Vinile caldo"
                case .bright: return "Brillante"
                }
            case .custom:
                return "Personalizzato"
            }
        }
    }

    static let enabledKey: String = "sound.eq.enabled"
    static let presetKey: String = "sound.eq.preset"
    static let customKey: String = "sound.eq.custom"
    static let preampKey: String = "sound.eq.preamp"
    static let customStorageValue: String = Choice.customValue

    static let bandCount: Int = 10
    static let gainRange: ClosedRange<Float> = -12...12
    static let preampRange: ClosedRange<Float> = -12...0
    static let step: Float = 0.5

    /// The six entries of the preset picker, in order.
    static let allChoices: [Choice] = EQPreset.allCases.map { (preset: EQPreset) -> Choice in .preset(preset) }
        + [Choice.custom]

    private(set) var isEnabled: Bool = false
    private(set) var choice: Choice = .preset(.flat)
    /// The user's own curve: kept while a preset is tried, replaced only when a slider moves on a preset.
    private(set) var customGains: [Float] = Array(repeating: 0, count: 10)
    /// nil = automatic.
    private(set) var manualPreamp: Float?

    /// Called with (gains, preamp) at every change, also during a drag. Off or flat: ten zeros and 0 dB.
    @ObservationIgnored var apply: (([Float], Float) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        readStored()
    }

    // MARK: What the screen shows

    /// The ten gains of the current choice, whether the equalizer is on or not.
    var gains: [Float] {
        switch choice {
        case .preset(let preset): return Self.sanitized(preset.gains)
        case .custom: return customGains
        }
    }

    /// The preamp of the current choice: the manual one, or the automatic one for these gains.
    var preamp: Float {
        if let manual: Float = manualPreamp { return manual }
        return Self.clampedPreamp(EQPreset.automaticPreamp(for: gains))
    }

    var isAutomaticPreamp: Bool { manualPreamp == nil }

    /// What the engine gets: zeros when off or flat.
    var effective: (gains: [Float], preamp: Float) {
        let shown: [Float] = gains
        if !isEnabled || shown.allSatisfy({ (gain: Float) -> Bool in gain == 0 }) {
            return (Array(repeating: 0, count: Self.bandCount), 0)
        }
        return (shown, preamp)
    }

    /// One Italian line for Diagnostics, for example "spento" or "Bassi, preamp -6,0 dB".
    var summary: String {
        guard isEnabled else { return "spento" }
        let name: String = choice.italianName
        let shown: [Float] = gains
        if shown.allSatisfy({ (gain: Float) -> Bool in gain == 0 }) { return name + ", nessuna correzione" }
        let kind: String = isAutomaticPreamp ? "" : " (manuale)"
        return name + ", preamp " + Self.decibels(preamp) + " dB" + kind
    }

    // MARK: Actions

    func applyNow() {
        let current: (gains: [Float], preamp: Float) = effective
        apply?(current.gains, current.preamp)
    }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        persist()
        applyNow()
    }

    /// Picks a preset or "Personalizzato" (the stored custom curve, untouched by the presets tried before).
    func select(_ newChoice: Choice) {
        choice = newChoice
        persist()
        applyNow()
    }

    /// One slider moved (during a drag). On a preset this first turns it into "Personalizzato", starting from that
    /// preset's gains. Not stored: `commitEdit()` does that when the drag ends.
    func setGain(band: Int, to value: Float) {
        guard band >= 0, band < Self.bandCount else { return }
        if case .preset = choice {
            customGains = gains
            choice = .custom
        }
        var next: [Float] = customGains
        next[band] = Self.clampedGain(value)
        guard next != customGains else { return }
        customGains = next
        applyNow()
    }

    /// Automatic or manual preamp; manual starts from the automatic value of this moment.
    func setManualPreamp(_ manual: Bool) {
        if manual {
            if manualPreamp == nil { manualPreamp = Self.clampedPreamp(preamp) }
        } else {
            manualPreamp = nil
        }
        persist()
        applyNow()
    }

    /// The manual preamp slider moved (during a drag). Not stored until `commitEdit()`.
    func setPreampLevel(_ value: Float) {
        let next: Float = Self.clampedPreamp(value)
        guard next != manualPreamp else { return }
        manualPreamp = next
        applyNow()
    }

    /// The end of a drag (or of a VoiceOver adjustment): stores what changed.
    func commitEdit() {
        persist()
    }

    /// "Ripristina": flat, custom curve cleared, automatic preamp. The on/off switch stays.
    func reset() {
        choice = .preset(.flat)
        customGains = Array(repeating: 0, count: Self.bandCount)
        manualPreamp = nil
        persist()
        applyNow()
    }

    /// Reads the stored values again and applies them (after a backup restore).
    func reload() {
        readStored()
        applyNow()
    }

    // MARK: Storage

    private func persist() {
        defaults.set(isEnabled, forKey: Self.enabledKey)
        defaults.set(choice.storageValue, forKey: Self.presetKey)
        defaults.set(customGains.map { (gain: Float) -> Double in Double(gain) }, forKey: Self.customKey)
        let preampValues: [Double] = manualPreamp.map { (value: Float) -> [Double] in [Double(value)] } ?? []
        defaults.set(preampValues, forKey: Self.preampKey)
    }

    private func readStored() {
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        let stored: String = defaults.string(forKey: Self.presetKey) ?? ""
        choice = Choice(storageValue: stored) ?? .preset(.flat)
        customGains = Self.sanitized(defaults.array(forKey: Self.customKey) as? [Double])
        manualPreamp = Self.sanitizedPreamp(defaults.array(forKey: Self.preampKey) as? [Double])
    }

    // MARK: Sanitizing and formatting

    /// A step of 0.5 dB inside the range.
    static func clampedGain(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        let snapped: Float = (value / step).rounded() * step
        return min(max(snapped, gainRange.lowerBound), gainRange.upperBound)
    }

    static func clampedPreamp(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        let snapped: Float = (value / step).rounded() * step
        return min(max(snapped, preampRange.lowerBound), preampRange.upperBound)
    }

    /// Ten gains from stored values: the wrong count or a non-finite value gives zeros, out of range is clamped.
    static func sanitized(_ raw: [Double]?) -> [Float] {
        let zeros: [Float] = Array(repeating: 0, count: bandCount)
        guard let raw, raw.count == bandCount else { return zeros }
        guard raw.allSatisfy({ (value: Double) -> Bool in value.isFinite }) else { return zeros }
        return raw.map { (value: Double) -> Float in clampedGain(Float(max(min(value, 100), -100))) }
    }

    static func sanitized(_ raw: [Float]) -> [Float] {
        sanitized(raw.map { (value: Float) -> Double in Double(value) })
    }

    /// nil (automatic) unless exactly one finite value is stored.
    static func sanitizedPreamp(_ raw: [Double]?) -> Float? {
        guard let raw, raw.count == 1, raw[0].isFinite else { return nil }
        return clampedPreamp(Float(max(min(raw[0], 100), -100)))
    }

    /// "-6,0" (Italian decimal comma, one decimal), no "-0,0".
    static func decibels(_ value: Float) -> String {
        let shown: Double = value == 0 ? 0 : Double(value)
        return String(format: "%.1f", shown).replacingOccurrences(of: ".", with: ",")
    }
}
