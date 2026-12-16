// Timing of the shared transition mini-vinyl <-> player (spike S0.3b, SPEC 19 #15: <= 350 ms).
// Pure, no Foundation. Main thread only. All times are seconds on one clock: the input timestamp
// (`UITouch.timestamp`, or `CACurrentMediaTime()` for a button / VoiceOver action) and the display
// link timestamps are assumed to share it (API_NOTES, checked by the S0.3a report).

/// Direction of a transition.
public enum TransitionKind: String, CaseIterable, Sendable {
    /// Mini-vinyl -> player.
    case open
    /// Player -> mini-vinyl.
    case close
}

/// One completed transition.
public struct TransitionSample: Sendable, Equatable {
    public var kind: TransitionKind
    /// The input that started it (tap / release timestamp).
    public var start: Double
    /// First display-link frame in which the disc had moved; `nil` if never marked.
    public var firstMovingFrame: Double?
    /// The animation reported completion.
    public var completion: Double
    /// The first transition of its kind after the app launched (slice 5.2: the first open is reported apart,
    /// it used to cost more than the later ones).
    public var firstAfterLaunch: Bool

    public init(
        kind: TransitionKind, start: Double, firstMovingFrame: Double?, completion: Double,
        firstAfterLaunch: Bool = false
    ) {
        self.kind = kind
        self.start = start
        self.firstMovingFrame = firstMovingFrame
        self.completion = completion
        self.firstAfterLaunch = firstAfterLaunch
    }

    /// Input -> completion: the number compared with the 350 ms criterion.
    public var totalDuration: Double { completion - start }

    /// Input -> first moving frame (how long the app took to react).
    public var startDelay: Double? { firstMovingFrame.map { $0 - start } }
}

/// Percentiles of the kept samples (seconds; `nil` when there is nothing to measure).
public struct TransitionSummary: Sendable, Equatable {
    public var count: Int
    public var totalP50: Double?
    public var totalP95: Double?
    public var totalMax: Double?
    /// Over the samples that have a first moving frame (`delayCount` of them).
    public var delayCount: Int
    public var delayP50: Double?
    public var delayP95: Double?
    public var delayMax: Double?
}

/// Records transitions (begin -> first moving frame -> complete) and keeps the latest `capacity`
/// samples. A transition begun while another is running interrupts it: the interrupted one is
/// counted in `interrupted` and is not a sample (its duration has no meaning).
public struct TransitionTimer: Sendable, Equatable {
    public let capacity: Int
    /// Kept samples, oldest first (at most `capacity`).
    public private(set) var samples: [TransitionSample] = []
    /// Transitions abandoned by a newer `begin` or by `cancel()`.
    public private(set) var interrupted = 0
    private var running: TransitionSample?

    public init(capacity: Int = 100) {
        self.capacity = max(1, capacity)
    }

    /// A transition is between `begin` and `complete`.
    public var isRunning: Bool { running != nil }

    /// Kind of the running transition.
    public var runningKind: TransitionKind? { running?.kind }

    /// Starts timing at the input's timestamp; `firstAfterLaunch` marks the sample (see `TransitionSample`).
    public mutating func begin(_ kind: TransitionKind, inputTimestamp: Double, firstAfterLaunch: Bool = false) {
        if running != nil { interrupted += 1 }
        running = TransitionSample(
            kind: kind, start: inputTimestamp, firstMovingFrame: nil, completion: inputTimestamp,
            firstAfterLaunch: firstAfterLaunch)
    }

    /// A display-link frame in which the disc has moved: only the first one after `begin` counts.
    /// Returns whether it was recorded.
    @discardableResult
    public mutating func markMovingFrame(timestamp: Double) -> Bool {
        guard var current = running, current.firstMovingFrame == nil, timestamp.isFinite else { return false }
        current.firstMovingFrame = timestamp
        running = current
        return true
    }

    /// Completion of the running transition; returns the recorded sample (`nil` if none was running
    /// or the timestamp is not finite).
    @discardableResult
    public mutating func complete(timestamp: Double) -> TransitionSample? {
        guard var sample = running else { return nil }
        running = nil
        guard timestamp.isFinite, sample.start.isFinite else { return nil }
        sample.completion = timestamp
        record(sample)
        return sample
    }

    /// Abandons the running transition (e.g. the screen went away mid-animation).
    public mutating func cancel() {
        guard running != nil else { return }
        running = nil
        interrupted += 1
    }

    /// Adds a sample measured elsewhere; the oldest is dropped beyond `capacity`.
    public mutating func record(_ sample: TransitionSample) {
        samples.append(sample)
        if samples.count > capacity { samples.removeFirst(samples.count - capacity) }
    }

    /// Statistics of the kept samples of `kind` (`nil` = all kinds); `firstAfterLaunch` keeps only the first
    /// transitions after a launch (`true`), only the later ones (`false`), or both (`nil`).
    public func summary(for kind: TransitionKind? = nil, firstAfterLaunch: Bool? = nil) -> TransitionSummary {
        let selected: [TransitionSample] = samples.filter { (sample: TransitionSample) -> Bool in
            if let kind, sample.kind != kind { return false }
            if let firstAfterLaunch, sample.firstAfterLaunch != firstAfterLaunch { return false }
            return true
        }
        var totals = RollingWindow(capacity: max(1, selected.count))
        var delays = RollingWindow(capacity: max(1, selected.count))
        for sample in selected {
            totals.add(sample.totalDuration)
            if let delay = sample.startDelay { delays.add(delay) }
        }
        return TransitionSummary(
            count: totals.count,
            totalP50: totals.percentile(50),
            totalP95: totals.percentile(95),
            totalMax: totals.maximum,
            delayCount: delays.count,
            delayP50: delays.percentile(50),
            delayP95: delays.percentile(95),
            delayMax: delays.maximum)
    }

    public mutating func reset() {
        samples.removeAll()
        interrupted = 0
        running = nil
    }
}
