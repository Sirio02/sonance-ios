import Foundation

/// How often the render callback runs while the app plays in the background (ADR 0043: about 47 times a second with the
/// system's IO buffer, about 400 with the short one). Pure: the app feeds it the engine's running count at every
/// heartbeat and change of state.
public struct BackgroundLoad: Sendable, Equatable {
    /// Callbacks per second over the latest measured stretch; nil = never measured in this launch.
    public private(set) var callbacksPerSecond: Double?

    private var anchor: (callbacks: UInt64, date: Date)?

    /// Shorter stretches say little (the buffer changes just after the app leaves the screen).
    public static let minimumSeconds: Double = 5

    public init() {}

    /// Returns whether a stretch was measured.
    @discardableResult
    public mutating func update(playing: Bool, inBackground: Bool, callbacks: UInt64, now: Date) -> Bool {
        guard playing && inBackground else {
            anchor = nil
            return false
        }
        // First sample of the stretch, or the counter was reset meanwhile.
        guard let start = anchor, callbacks >= start.callbacks else {
            anchor = (callbacks, now)
            return false
        }
        let seconds: Double = now.timeIntervalSince(start.date)
        guard seconds >= Self.minimumSeconds else { return false }
        callbacksPerSecond = Double(callbacks - start.callbacks) / seconds
        anchor = (callbacks, now)
        return true
    }

    /// Part of a report line.
    public var summary: String {
        guard let rate: Double = callbacksPerSecond else { return "callback in background non misurati" }
        return "callback in background \(Int(rate.rounded())) al secondo"
    }

    public static func == (a: BackgroundLoad, b: BackgroundLoad) -> Bool {
        a.callbacksPerSecond == b.callbacksPerSecond && a.anchor?.callbacks == b.anchor?.callbacks
            && a.anchor?.date == b.anchor?.date
    }
}
