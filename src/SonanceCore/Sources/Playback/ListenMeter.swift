// What counts as a listen or a skip (SPEC 10, ADR 0048): a pure value type, tested on Linux. It adds up the time the
// motor is on during one pass of one queue entry, and the music that is at the player's speed; the app owns the clocks,
// the waiting and the storing.

public struct ListenMeter: Sendable, Equatable {
    /// A listen from here on, or from half of a shorter track.
    public static let listenSeconds: Double = 30
    public static let listenFraction: Double = 0.5
    /// Less sound than this is searching for a track, not an opinion about it.
    public static let skipFloorSeconds: Double = 2

    /// One time through a track.
    public struct Pass: Sendable, Equatable {
        public let entryID: UInt64
        public let trackID: Int64
        /// Seconds; nil while unknown.
        public fileprivate(set) var duration: Double?
        /// When its first sound came (milliseconds since 1970); nil: it never sounded.
        public fileprivate(set) var startedAt: Int64?
        /// Time spent on it, seconds of the clock: what the statistics add up.
        public fileprivate(set) var heard: Double = 0
        /// The same in seconds of music: at double speed a track is whole in half its time.
        public fileprivate(set) var music: Double = 0
        /// It was reported as a listen.
        public fileprivate(set) var isListen: Bool = false

        /// Seconds of music that make it a listen.
        public var threshold: Double {
            guard let duration, duration.isFinite, duration > 0 else { return ListenMeter.listenSeconds }
            return min(ListenMeter.listenSeconds, duration * ListenMeter.listenFraction)
        }
    }

    public enum Ending: Sendable, Equatable {
        /// The user chose another track.
        case left
        /// It played to its end, or gave way to the next one by itself.
        case ended
        /// Neither: the self-test takes the engine, the queue is replaced by a restore.
        case interrupted
    }

    public enum Outcome: Sendable, Equatable {
        case nothing
        /// Already reported as a listen: its final time.
        case finalTime(Pass)
        /// A listen nobody reported yet (the check came late).
        case listen(Pass)
        case skip(Pass)
    }

    public private(set) var pass: Pass?
    /// The clock when the motor last went on; nil while it is off.
    private var runningSince: Double?
    /// 1 = as recorded. It outlives the passes.
    public private(set) var speed: Double = 1

    public init() {}

    public mutating func setSpeed(_ newSpeed: Double, now: Double) {
        addTime(now: now)
        if newSpeed.isFinite && newSpeed > 0 { speed = newSpeed }
    }

    /// A new pass, silent until `setPlaying`. End the one before first: this one takes its place.
    public mutating func begin(entryID: UInt64, trackID: Int64, duration: Double?) {
        pass = Pass(entryID: entryID, trackID: trackID, duration: duration)
        runningSince = nil
    }

    public mutating func setDuration(_ duration: Double?) {
        if let duration { pass?.duration = duration }
    }

    /// `now` is monotonic seconds, `date` milliseconds since 1970. Repeating the same state only brings the time up to date.
    public mutating func setPlaying(_ playing: Bool, now: Double, date: Int64) {
        guard pass != nil else { return }
        addTime(now: now)
        runningSince = playing ? now : nil
        if playing && pass?.startedAt == nil { pass?.startedAt = date }
    }

    /// The pass, the first time it is found to be a listen.
    public mutating func becameListen(now: Double) -> Pass? {
        addTime(now: now)
        guard let current: Pass = pass, !current.isListen, current.music >= current.threshold else { return nil }
        pass?.isListen = true
        return pass
    }

    /// Seconds to wait before `becameListen` can say yes; nil when it is one already or nothing plays.
    public func secondsUntilListen(now: Double) -> Double? {
        guard let current: Pass = pass, !current.isListen, let since: Double = runningSince else { return nil }
        return max(0, (current.threshold - current.music) / speed - max(0, now - since))
    }

    public mutating func end(_ ending: Ending, now: Double) -> Outcome {
        addTime(now: now)
        runningSince = nil
        guard var last: Pass = pass else { return .nothing }
        pass = nil
        if last.isListen { return .finalTime(last) }
        if last.music >= last.threshold {
            last.isListen = true
            return .listen(last)
        }
        return ending == .left && last.heard >= ListenMeter.skipFloorSeconds ? .skip(last) : .nothing
    }

    private mutating func addTime(now: Double) {
        guard let since: Double = runningSince, now.isFinite else { return }
        let time: Double = max(0, now - since)
        pass?.heard += time
        pass?.music += time * speed
        runningSince = now
    }
}

/// Tells when a track that repeats itself has started again: the engine loops it without a word, so the position is
/// looked at now and then (about once a second, and around every action).
public struct LoopWatch: Sendable, Equatable {
    /// The position at the last look; nil: nothing to compare with.
    private var last: Double?
    /// Starts crossed backwards by a scratch: crossing them forward again is no new pass.
    private var rewound: Int = 0

    public init() {}

    /// The position was moved on purpose (a seek), or another pass began: the next look compares with nothing.
    public mutating func jumped() {
        last = nil
        rewound = 0
    }

    /// True when the end was passed since the last look. More than half a track in one look is never plain playing.
    public mutating func moved(to position: Double, duration: Double) -> Bool {
        guard position.isFinite, duration.isFinite, duration > 0 else {
            jumped()
            return false
        }
        let before: Double? = last
        last = position
        guard let before else { return false }
        if position - before > duration / 2 { rewound += 1 }
        guard before - position > duration / 2 else { return false }
        if rewound > 0 {
            rewound -= 1
            return false
        }
        return true
    }
}
