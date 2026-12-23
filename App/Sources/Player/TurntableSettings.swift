import Foundation

/// The deck's own settings (slice 7.4, ADR 0050 #7 and #8), kept in the defaults; the player hands them to the engine.
enum TurntableSettings {
    static let startKey: String = "turntable.startSeconds"
    static let brakeKey: String = "turntable.brakeSeconds"
    static let slipKey: String = "turntable.slip"

    static let defaultStart: Double = 0.6
    static let defaultBrake: Double = 0.8
    static let maximumSeconds: Double = 3

    static func start(_ defaults: UserDefaults = .standard) -> Double {
        seconds(defaults, startKey, fallback: defaultStart)
    }

    static func brake(_ defaults: UserDefaults = .standard) -> Double {
        seconds(defaults, brakeKey, fallback: defaultBrake)
    }

    static func slip(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: slipKey) }

    /// Never set is not the same as 0 (a motor without a ramp).
    private static func seconds(_ defaults: UserDefaults, _ key: String, fallback: Double) -> Double {
        guard let value: Double = defaults.object(forKey: key) as? Double, value.isFinite else { return fallback }
        return min(max(value, 0), maximumSeconds)
    }
}

/// The speeds of the player's menu (ADR 0050 #6). The tone follows, as on a turntable. Not kept over a launch: a record
/// that starts slow the day after would look like a fault.
enum PlaybackSpeed {
    static let choices: [Double] = [0.5, 0.75, 0.9, 1, 1.1, 1.25, 1.5, 2]

    static func usable(_ value: Double) -> Double {
        value.isFinite ? min(max(value, 0.5), 2) : 1
    }
}
