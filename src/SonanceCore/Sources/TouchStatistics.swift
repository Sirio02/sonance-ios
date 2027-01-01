// Rolling touch and frame statistics for the S0.3a Diagnostics (ADR 0007: batch size, touch age).
// Pure, fixed-capacity storage, no Foundation. Used on the main thread only.

/// Fixed-capacity window of the latest values; percentiles by nearest rank.
public struct RollingWindow: Sendable, Equatable {
    public let capacity: Int
    private var storage: [Double]
    private var next = 0
    /// Values currently held (at most `capacity`).
    public private(set) var count = 0

    public init(capacity: Int) {
        self.capacity = max(1, capacity)
        storage = Array(repeating: 0, count: self.capacity)
    }

    public mutating func add(_ value: Double) {
        guard value.isFinite else { return }
        storage[next] = value
        next = (next + 1) % capacity
        count = min(count + 1, capacity)
    }

    /// Nearest-rank percentile, `p` in 0...100. `nil` when empty.
    public func percentile(_ p: Double) -> Double? {
        guard count > 0 else { return nil }
        let sorted = storage.prefix(count).sorted()
        let rank = Int((min(max(p, 0), 100) / 100 * Double(count)).rounded(.up))
        return sorted[min(max(rank - 1, 0), count - 1)]
    }

    public var maximum: Double? { count > 0 ? storage.prefix(count).max() : nil }

    public mutating func reset() {
        next = 0
        count = 0
    }
}

/// Summary of `TouchStatistics`, all times in seconds.
public struct TouchStatisticsSummary: Sendable, Equatable {
    public var batches: Int
    public var samples: Int
    public var batchIntervalP50: Double?
    public var batchIntervalP95: Double?
    public var sampleIntervalP50: Double?
    /// `1 / sampleIntervalP50`: the digitizer rate seen through coalesced touches.
    public var sampleRateHz: Double?
    public var batchSizeP50: Double?
    public var batchSizeMax: Double?
    public var ageP50: Double?
    public var ageP95: Double?
    public var ageMax: Double?
}

/// Touch delivery statistics.
///
/// - batch interval: time between two deliveries (handler times) within one gesture;
/// - sample interval: time between consecutive coalesced samples within one gesture;
/// - touch age: handler time - timestamp of the latest sample of the batch (ADR 0007 definition
///   starts from that sample).
/// Gaps longer than `maximumGap` (a resting finger sends nothing) are not intervals.
public struct TouchStatistics: Sendable, Equatable {
    public var maximumGap: Double = 0.1
    public private(set) var batches = 0
    public private(set) var samples = 0
    private var batchIntervals: RollingWindow
    private var sampleIntervals: RollingWindow
    private var batchSizes: RollingWindow
    private var ages: RollingWindow
    private var lastHandlerTime: Double?
    private var lastSampleTime: Double?

    public init(capacity: Int = 600) {
        batchIntervals = RollingWindow(capacity: capacity)
        sampleIntervals = RollingWindow(capacity: capacity)
        batchSizes = RollingWindow(capacity: capacity)
        ages = RollingWindow(capacity: capacity)
    }

    /// A new touch began: intervals do not span gestures.
    public mutating func beginGesture() {
        lastHandlerTime = nil
        lastSampleTime = nil
    }

    /// One delivered batch: the handler's time and the timestamps of its coalesced samples, in order.
    public mutating func recordBatch(handlerTime: Double, sampleTimestamps: [Double]) {
        guard let latest = sampleTimestamps.max() else { return }
        batches += 1
        samples += sampleTimestamps.count
        if let previous = lastHandlerTime {
            let interval = handlerTime - previous
            if interval > 0 && interval <= maximumGap { batchIntervals.add(interval) }
        }
        lastHandlerTime = handlerTime
        for timestamp in sampleTimestamps {
            if let previous = lastSampleTime {
                let interval = timestamp - previous
                if interval > 0 && interval <= maximumGap { sampleIntervals.add(interval) }
            }
            if lastSampleTime.map({ timestamp > $0 }) ?? true { lastSampleTime = timestamp }
        }
        batchSizes.add(Double(sampleTimestamps.count))
        ages.add(handlerTime - latest)
    }

    public var summary: TouchStatisticsSummary {
        let sampleP50 = sampleIntervals.percentile(50)
        return TouchStatisticsSummary(
            batches: batches,
            samples: samples,
            batchIntervalP50: batchIntervals.percentile(50),
            batchIntervalP95: batchIntervals.percentile(95),
            sampleIntervalP50: sampleP50,
            sampleRateHz: sampleP50.flatMap { $0 > 0 ? 1 / $0 : nil },
            batchSizeP50: batchSizes.percentile(50),
            batchSizeMax: batchSizes.maximum,
            ageP50: ages.percentile(50),
            ageP95: ages.percentile(95),
            ageMax: ages.maximum)
    }

    public mutating func reset() {
        batches = 0
        samples = 0
        batchIntervals.reset()
        sampleIntervals.reset()
        batchSizes.reset()
        ages.reset()
        lastHandlerTime = nil
        lastSampleTime = nil
    }
}

/// Display-link pacing: frame intervals and dropped frames (an interval of n expected intervals
/// means n - 1 frames were dropped). Pauses longer than `maximumGap` are ignored.
///
/// `frames`, `droppedFrames` and `longestInterval` cover everything since the last reset (a whole
/// session or a whole test window); `framesPerSecond` and `maximumInterval` only the latest 240
/// intervals.
public struct FramePacing: Sendable, Equatable {
    /// `.infinity` where every pause of the link breaks the sequence: there a longer interval is a freeze.
    public var maximumGap: Double
    public private(set) var frames = 0
    public private(set) var droppedFrames = 0
    /// Longest counted interval since the last reset (not rolling).
    public private(set) var longestInterval: Double?
    private var intervals = RollingWindow(capacity: 240)
    private var lastTimestamp: Double?

    public init(maximumGap: Double = 0.5) {
        self.maximumGap = maximumGap
    }

    /// `CADisplayLink.timestamp` and `targetTimestamp`. The expected interval is
    /// `targetTimestamp - timestamp` (the frame the link is actually paced at), not `duration`
    /// (the display's maximum refresh period, wrong at 120 Hz or with a frame rate range).
    public mutating func record(timestamp: Double, targetTimestamp: Double) {
        defer { lastTimestamp = timestamp }
        let expectedDuration = targetTimestamp - timestamp
        guard let previous = lastTimestamp, expectedDuration > 0 else { return }
        let interval = timestamp - previous
        guard interval > 0, interval <= maximumGap else { return }
        frames += 1
        intervals.add(interval)
        longestInterval = max(longestInterval ?? interval, interval)
        let periods = Int((interval / expectedDuration).rounded())
        if periods > 1 { droppedFrames += periods - 1 }
    }

    /// Frames per second from the median interval.
    public var framesPerSecond: Double? { intervals.percentile(50).flatMap { $0 > 0 ? 1 / $0 : nil } }

    /// Longest of the latest 240 intervals.
    public var maximumInterval: Double? { intervals.maximum }

    /// Dropped frames over expected frames since the last reset.
    public var droppedFraction: Double {
        let expected = frames + droppedFrames
        return expected > 0 ? Double(droppedFrames) / Double(expected) : 0
    }

    /// The next frame starts a new sequence (its interval to the previous frame is not counted):
    /// for a window that records only during some activity (drag, transition), so the time spent
    /// outside it is not read as dropped frames. Counters are kept.
    public mutating func breakSequence() {
        lastTimestamp = nil
    }

    public mutating func reset() {
        frames = 0
        droppedFrames = 0
        longestInterval = nil
        intervals.reset()
        lastTimestamp = nil
    }
}
