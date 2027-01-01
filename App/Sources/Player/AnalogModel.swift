import Foundation
import Observation

/// "Analogico" (ADR 0067): the music as a record player gives it. One switch, stored at every change. It and the equalizer are
/// never on together: turning one on turns the other off (`PlayerModel` joins them), and the curve stays stored.
@MainActor
@Observable
final class AnalogModel {
    static let key: String = "sound.analog"

    private(set) var isEnabled: Bool

    /// Hands the switch to the engine.
    @ObservationIgnored var apply: ((Bool) -> Void)?
    /// It has just been turned on.
    @ObservationIgnored var onTurnedOn: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.bool(forKey: Self.key)
    }

    func applyNow() { apply?(isEnabled) }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.key)
        applyNow()
        if enabled { onTurnedOn?() }
    }

    /// The two switches of one sound. Both on can only come from a backup put over other settings: the equalizer stays.
    static func join(_ analog: AnalogModel, _ equalizer: EqualizerModel) {
        analog.onTurnedOn = { [weak equalizer] in equalizer?.setEnabled(false) }
        equalizer.onTurnedOn = { [weak analog] in analog?.setEnabled(false) }
        if equalizer.isEnabled { analog.setEnabled(false) }
    }
}
