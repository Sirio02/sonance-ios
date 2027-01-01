// Sleep timer (SPEC 7.3 / 8, slice 5.3a, ADR 0039): a pure value type, tested on Linux. The app owns the clock, the
// waiting and the engine; this decides what is left and how loud the fade is. Times are seconds of one monotonic
// clock that also runs while the device sleeps.

public struct SleepTimer: Sendable, Equatable {
    public enum Mode: Sendable, Equatable {
        case off
        /// Playback stops at this time, after a fade that ends there.
        case until(Double)
        /// Playback stops at the natural end of the current track (no fade: the track ends whole).
        case endOfTrack
    }

    /// Minutes offered by the sheet.
    public static let minuteChoices: [Int] = [5, 10, 15, 30, 45, 60]
    /// The fade before a timed stop, seconds.
    public static let fadeSeconds: Double = 10

    public private(set) var mode: Mode = .off

    public init() {}

    public var isActive: Bool { mode != .off }
    public var stopsAtTrackEnd: Bool { mode == .endOfTrack }

    /// Starts (or restarts) a timed stop. A non-finite or non-positive duration changes nothing.
    public mutating func start(seconds: Double, now: Double) {
        guard seconds.isFinite, seconds > 0, now.isFinite else { return }
        mode = .until(now + seconds)
    }

    public mutating func startEndOfTrack() { mode = .endOfTrack }

    public mutating func cancel() { mode = .off }

    /// Seconds left before a timed stop (0 when it is past); nil when off or at the end of the track.
    public func remaining(now: Double) -> Double? {
        guard case .until(let deadline) = mode else { return nil }
        return max(0, deadline - now)
    }

    public func isExpired(now: Double) -> Bool { remaining(now: now).map { $0 <= 0 } ?? false }

    /// The fade has started (or the time is past): from here on a command of the user cancels the timer.
    public func isFading(now: Double) -> Bool {
        remaining(now: now).map { $0 < Self.fadeSeconds } ?? false
    }

    /// Output gain: exactly 1 outside the fade, then a squared ramp to 0 (an even fall to the ear).
    public func gain(now: Double) -> Double {
        guard let left = remaining(now: now), left < Self.fadeSeconds else { return 1 }
        let x = left / Self.fadeSeconds
        return x * x
    }

    /// Seconds until the app must look again: the start of the fade, then every `step` during it; nil when there is
    /// nothing to wait for.
    public func nextCheck(now: Double, step: Double = 0.05) -> Double? {
        guard let left = remaining(now: now), left > 0 else { return nil }
        return left > Self.fadeSeconds ? left - Self.fadeSeconds : min(step, left)
    }
}
