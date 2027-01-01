// Shell measurements that survive an app relaunch (spike S0.3b: iOS may kill the app in the
// background before the report is shared). Pure, no Foundation: the record encodes to a flat
// `[Double]` (stored by the app in UserDefaults) and decodes back, rejecting anything malformed.

/// Frame pacing totals (the non-rolling part of `FramePacing`), addable across launches.
public struct PacingTotals: Sendable, Equatable {
    public var frames: Int
    public var droppedFrames: Int
    /// Longest counted interval, seconds.
    public var longestInterval: Double?

    public init(frames: Int = 0, droppedFrames: Int = 0, longestInterval: Double? = nil) {
        self.frames = max(0, frames)
        self.droppedFrames = max(0, droppedFrames)
        self.longestInterval = longestInterval
    }

    public init(_ pacing: FramePacing) {
        self.init(frames: pacing.frames, droppedFrames: pacing.droppedFrames, longestInterval: pacing.longestInterval)
    }

    public func adding(_ other: PacingTotals) -> PacingTotals {
        let longest: Double?
        switch (longestInterval, other.longestInterval) {
        case let (a?, b?): longest = max(a, b)
        case let (a?, nil): longest = a
        case let (nil, b?): longest = b
        case (nil, nil): longest = nil
        }
        return PacingTotals(
            frames: frames + other.frames, droppedFrames: droppedFrames + other.droppedFrames, longestInterval: longest)
    }

    public var expectedFrames: Int { frames + droppedFrames }

    public var droppedFraction: Double {
        expectedFrames > 0 ? Double(droppedFrames) / Double(expectedFrames) : 0
    }
}

/// The shell's persisted measurements: the kept transition samples (durations only, `start` = 0) and the
/// cumulative pacing totals. Pacing windows (slice 5.2): transition, idle, launch (from the first frame until shortly
/// after the splash) and scroll (a list flinging).
public struct ShellMeasurementRecord: Sendable, Equatable {
    /// First element of the encoding. Versions 1 (three pacing windows, no first-open flag) and 2 (the mini-vinyl's
    /// drags too, which are dropped) are still read; any other version is rejected (stale data is dropped).
    public static let version: Double = 3

    public var samples: [TransitionSample]
    public var transitionPacing: PacingTotals
    public var idlePacing: PacingTotals
    public var launchPacing: PacingTotals
    public var scrollPacing: PacingTotals
    public var interrupted: Int

    public init(
        samples: [TransitionSample] = [], transitionPacing: PacingTotals = PacingTotals(),
        idlePacing: PacingTotals = PacingTotals(), launchPacing: PacingTotals = PacingTotals(),
        scrollPacing: PacingTotals = PacingTotals(), interrupted: Int = 0
    ) {
        self.samples = samples.map(Self.normalized)
        self.transitionPacing = transitionPacing
        self.idlePacing = idlePacing
        self.launchPacing = launchPacing
        self.scrollPacing = scrollPacing
        self.interrupted = max(0, interrupted)
    }

    /// Host-clock times mean nothing after a relaunch: only the durations (and the first-open flag) are kept.
    public static func normalized(_ sample: TransitionSample) -> TransitionSample {
        TransitionSample(
            kind: sample.kind, start: 0, firstMovingFrame: sample.startDelay, completion: sample.totalDuration,
            firstAfterLaunch: sample.firstAfterLaunch)
    }

    /// Pacing windows in encoding order (version 3).
    private var pacings: [PacingTotals] { [transitionPacing, idlePacing, launchPacing, scrollPacing] }

    /// `[version, n, (kind, delay | -1, total) x n, 4 x (frames, dropped, longest | -1), interrupted]`; kind 0 = open, 1 = close, 2 = the first open after a launch,
    /// 3 = the first close after a launch. Never writes what `init?(encoded:)` rejects: a negative or non-finite
    /// total is written as 0, a negative or missing delay / longest interval as -1 (= none).
    public func encoded() -> [Double] {
        var values: [Double] = [Self.version, Double(samples.count)]
        for sample in samples {
            let kind: Double = sample.kind == .open ? 0 : 1
            values.append(sample.firstAfterLaunch ? kind + 2 : kind)
            values.append(Self.optional(sample.startDelay))
            values.append(sample.totalDuration.isFinite ? max(0, sample.totalDuration) : 0)
        }
        for pacing in pacings {
            values.append(Double(pacing.frames))
            values.append(Double(pacing.droppedFrames))
            values.append(Self.optional(pacing.longestInterval))
        }
        values.append(Double(interrupted))
        return values
    }

    /// `nil` when the array is not a valid encoding of version 3, 2 or 1. Versions 1 and 2 have the drag window first and
    /// two drag totals before the last element; version 1 has kinds 0-1 only and no launch and scroll windows.
    public init?(encoded values: [Double]) {
        guard values.count >= 2, values.allSatisfy({ $0.isFinite }) else { return nil }
        let pacingCount: Int
        let maximumKind: Double
        let hasDrags: Bool
        switch values[0] {
        case 1:
            pacingCount = 3
            maximumKind = 1
            hasDrags = true
        case 2:
            pacingCount = 5
            maximumKind = 3
            hasDrags = true
        case Self.version:
            pacingCount = 4
            maximumKind = 3
            hasDrags = false
        default:
            return nil
        }
        guard let count = Self.integer(values[1]) else { return nil }
        let tail: Int = hasDrags ? 3 : 1
        guard values.count == 2 + 3 * count + 3 * pacingCount + tail else { return nil }
        var index = 2
        var decoded: [TransitionSample] = []
        decoded.reserveCapacity(count)
        for _ in 0..<count {
            let kindValue = values[index]
            guard let kindCode = Self.integer(kindValue), kindValue <= maximumKind else { return nil }
            let delay = values[index + 1] < 0 ? nil : values[index + 1]
            let total = values[index + 2]
            guard total >= 0 else { return nil }
            decoded.append(TransitionSample(
                kind: kindCode % 2 == 0 ? .open : .close, start: 0, firstMovingFrame: delay, completion: total,
                firstAfterLaunch: kindCode >= 2))
            index += 3
        }
        var pacings: [PacingTotals] = []
        for _ in 0..<pacingCount {
            guard let frames = Self.integer(values[index]), let dropped = Self.integer(values[index + 1]) else {
                return nil
            }
            let longest = values[index + 2] < 0 ? nil : values[index + 2]
            pacings.append(PacingTotals(frames: frames, droppedFrames: dropped, longestInterval: longest))
            index += 3
        }
        if hasDrags { pacings.removeFirst() }
        while pacings.count < 4 { pacings.append(PacingTotals()) }
        guard let interruptedCount = Self.integer(values[values.count - 1]) else { return nil }
        self.init(
            samples: decoded, transitionPacing: pacings[0], idlePacing: pacings[1], launchPacing: pacings[2],
            scrollPacing: pacings[3], interrupted: interruptedCount)
    }

    private static func optional(_ value: Double?) -> Double {
        guard let value, value.isFinite, value >= 0 else { return -1 }
        return value
    }

    /// A non-negative whole number that fits an `Int` comfortably.
    private static func integer(_ value: Double) -> Int? {
        guard value >= 0, value <= 1e12, value == value.rounded() else { return nil }
        return Int(value)
    }
}
