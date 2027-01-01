import Foundation

/// The motor of the deck (ADR 0050 #7 and #8): fixed speed and times, no slip mode. The player hands them to the engine.
enum TurntableSettings {
    /// As recorded. The only one since slice 10.5.
    static let speed: Double = 1
    /// Seconds from still to full speed, and back.
    static let defaultStart: Double = 0.6
    static let defaultBrake: Double = 0.8

    static func start() -> Double { defaultStart }
    static func brake() -> Double { defaultBrake }
    static func slip() -> Bool { false }
}
