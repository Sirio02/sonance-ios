// Tap vs hand on the record (SPEC 7.3 "Altri gesti", spike S0.3a). Pure, no Foundation.

/// Decides when a touch on the disc becomes the hand on the record and when it was a tap.
///
/// Tap = duration < `maximumTapDuration` and movement < `maximumTapMovement` (largest distance from
/// the first contact). Two strategies, chosen by ear in S0.3a:
/// - `.deferred` (SPEC 7.3 proposal): nothing is engaged until a threshold is crossed: moving
///   `maximumTapMovement` engages at that sample; holding still past `maximumTapDuration` engages
///   on the next `tick` (the record stops under the finger). A lift before either is a tap.
/// - `.immediate`: the hand engages at touch-down; a lift that still qualifies as a tap is reported
///   as a tap as well (after the release).
public struct TapClassifier: Sendable, Equatable {
    public enum Strategy: String, Sendable, CaseIterable {
        case deferred
        case immediate
    }

    public enum Phase: Sendable, Equatable {
        case idle
        case pending
        case engaged
    }

    /// Outcome of a lift.
    public struct Release: Sendable, Equatable {
        /// The hand was on the record: the caller sends `end`.
        public var wasEngaged: Bool
        /// The touch qualifies as a tap: the caller toggles play/pause.
        public var isTap: Bool

        public init(wasEngaged: Bool, isTap: Bool) {
            self.wasEngaged = wasEngaged
            self.isTap = isTap
        }
    }

    public var strategy: Strategy
    public var maximumTapDuration: Double = 0.150
    public var maximumTapMovement: Double = 8

    public private(set) var phase: Phase = .idle
    private var origin = DiscPoint(x: 0, y: 0)
    private var startTime: Double = 0
    private var largestDistance: Double = 0

    public init(strategy: Strategy = .deferred) {
        self.strategy = strategy
    }

    /// Touch-down. Returns the engage timestamp if the hand engages now (`.immediate`).
    public mutating func down(at point: DiscPoint, timestamp: Double) -> Double? {
        origin = point
        startTime = timestamp
        largestDistance = 0
        switch strategy {
        case .immediate:
            phase = .engaged
            return timestamp
        case .deferred:
            phase = .pending
            return nil
        }
    }

    /// A real sample. Returns the engage timestamp if a threshold is crossed now. Call it for every
    /// real sample, engaged or not: the tap test of `up` uses the largest distance seen.
    public mutating func moved(to point: DiscPoint, timestamp: Double) -> Double? {
        guard phase != .idle else { return nil }
        largestDistance = max(largestDistance, origin.distance(to: point))
        guard phase == .pending else { return nil }
        if largestDistance >= maximumTapMovement || timestamp - startTime >= maximumTapDuration {
            phase = .engaged
            return timestamp
        }
        return nil
    }

    /// Periodic check (display link). `now` is in the touch clock. Returns the engage timestamp
    /// (`now`) if the finger has been held still past `maximumTapDuration`.
    public mutating func tick(now: Double) -> Double? {
        guard phase == .pending, now - startTime >= maximumTapDuration else { return nil }
        phase = .engaged
        return now
    }

    /// Lift.
    public mutating func up(at point: DiscPoint, timestamp: Double) -> Release {
        guard phase != .idle else { return Release(wasEngaged: false, isTap: false) }
        largestDistance = max(largestDistance, origin.distance(to: point))
        let short = timestamp - startTime < maximumTapDuration
        let still = largestDistance < maximumTapMovement
        let wasEngaged = phase == .engaged
        phase = .idle
        switch strategy {
        case .immediate:
            return Release(wasEngaged: wasEngaged, isTap: short && still)
        case .deferred:
            return Release(wasEngaged: wasEngaged, isTap: !wasEngaged && short && still)
        }
    }

    /// The system cancelled the touch. Returns whether the hand was on the record.
    public mutating func cancel() -> Bool {
        let wasEngaged = phase == .engaged
        phase = .idle
        return wasEngaged
    }
}
