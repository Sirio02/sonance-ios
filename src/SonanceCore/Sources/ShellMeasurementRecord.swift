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

/// One overlay variant's persisted measurements: the kept transition samples (durations only,
/// `start` = 0) and the cumulative pacing / drag totals.
public struct ShellMeasurementRecord: Sendable, Equatable {
    /// First element of the encoding; a different version is rejected (stale data is dropped).
    public static let version: Double = 1

    public var samples: [TransitionSample]
    public var dragPacing: PacingTotals
    public var transitionPacing: PacingTotals
    public var idlePacing: PacingTotals
    public var dragSessions: Int
    public var dragSeconds: Double
    public var interrupted: Int

    public init(
        samples: [TransitionSample] = [], dragPacing: PacingTotals = PacingTotals(),
        transitionPacing: PacingTotals = PacingTotals(), idlePacing: PacingTotals = PacingTotals(),
        dragSessions: Int = 0, dragSeconds: Double = 0, interrupted: Int = 0
    ) {
        self.samples = samples.map(Self.normalized)
        self.dragPacing = dragPacing
        self.transitionPacing = transitionPacing
        self.idlePacing = idlePacing
        self.dragSessions = max(0, dragSessions)
        self.dragSeconds = max(0, dragSeconds)
        self.interrupted = max(0, interrupted)
    }

    /// Host-clock times mean nothing after a relaunch: only the durations are kept.
    public static func normalized(_ sample: TransitionSample) -> TransitionSample {
        TransitionSample(
            kind: sample.kind, start: 0, firstMovingFrame: sample.startDelay, completion: sample.totalDuration)
    }

    /// `[version, n, (kind, delay | -1, total) x n, 3 x (frames, dropped, longest | -1),
    /// dragSessions, dragSeconds, interrupted]`. Never writes what `init?(encoded:)` rejects:
    /// a negative or non-finite total is written as 0, a negative or missing delay / longest
    /// interval as -1 (= none).
    public func encoded() -> [Double] {
        var values: [Double] = [Self.version, Double(samples.count)]
        for sample in samples {
            values.append(sample.kind == .open ? 0 : 1)
            values.append(Self.optional(sample.startDelay))
            values.append(sample.totalDuration.isFinite ? max(0, sample.totalDuration) : 0)
        }
        for pacing in [dragPacing, transitionPacing, idlePacing] {
            values.append(Double(pacing.frames))
            values.append(Double(pacing.droppedFrames))
            values.append(Self.optional(pacing.longestInterval))
        }
        values.append(Double(dragSessions))
        values.append(dragSeconds.isFinite ? dragSeconds : 0)
        values.append(Double(interrupted))
        return values
    }

    /// `nil` when the array is not a valid encoding of this version.
    public init?(encoded values: [Double]) {
        guard values.count >= 2, values[0] == Self.version, values.allSatisfy({ $0.isFinite }) else { return nil }
        guard let count = Self.integer(values[1]) else { return nil }
        guard values.count == 2 + 3 * count + 9 + 3 else { return nil }
        var index = 2
        var decoded: [TransitionSample] = []
        decoded.reserveCapacity(count)
        for _ in 0..<count {
            let kindValue = values[index]
            guard kindValue == 0 || kindValue == 1 else { return nil }
            let delay = values[index + 1] < 0 ? nil : values[index + 1]
            let total = values[index + 2]
            guard total >= 0 else { return nil }
            decoded.append(TransitionSample(
                kind: kindValue == 0 ? .open : .close, start: 0, firstMovingFrame: delay, completion: total))
            index += 3
        }
        var pacings: [PacingTotals] = []
        for _ in 0..<3 {
            guard let frames = Self.integer(values[index]), let dropped = Self.integer(values[index + 1]) else {
                return nil
            }
            let longest = values[index + 2] < 0 ? nil : values[index + 2]
            pacings.append(PacingTotals(frames: frames, droppedFrames: dropped, longestInterval: longest))
            index += 3
        }
        guard let sessions = Self.integer(values[index]), values[index + 1] >= 0,
              let interruptedCount = Self.integer(values[index + 2])
        else { return nil }
        self.init(
            samples: decoded, dragPacing: pacings[0], transitionPacing: pacings[1], idlePacing: pacings[2],
            dragSessions: sessions, dragSeconds: values[index + 1], interrupted: interruptedCount)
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
