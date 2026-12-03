// Fixed-bin latency histograms for the S0.3a Diagnostics (ADR 0007): the render thread records,
// the main thread reads percentiles and resets. Atomics only, storage allocated once. No Foundation.

import Synchronization

/// A copy of a histogram, safe to keep on any thread, plus the percentile math (pure, tested on Linux).
public struct LatencyHistogramSnapshot: Sendable, Equatable {
    /// Width of one bin, seconds.
    public var binWidth: Double
    /// `counts[i]` for `i < counts.count - 1`: values in `[i * binWidth, (i + 1) * binWidth)`.
    /// The last element is the overflow bin (everything at or above `(counts.count - 1) * binWidth`).
    public var counts: [UInt64]
    /// Values below zero (not in `counts`).
    public var negativeCount: UInt64
    /// Largest value recorded (0 if none).
    public var maximum: Double

    public init(binWidth: Double, counts: [UInt64], negativeCount: UInt64 = 0, maximum: Double = 0) {
        self.binWidth = binWidth
        self.counts = counts
        self.negativeCount = negativeCount
        self.maximum = maximum
    }

    /// Values in `counts` (negative values excluded).
    public var count: UInt64 {
        var total: UInt64 = 0
        for value in counts { total &+= value }
        return total
    }

    /// Bin of a value `>= 0` among `binCount` regular bins; `binCount` is the overflow bin.
    @inline(__always)
    public static func binIndex(of seconds: Double, binWidth: Double, binCount: Int) -> Int {
        let position = seconds / binWidth
        if !(position < Double(binCount)) { return binCount }  // also catches NaN
        if !(position > 0) { return 0 }
        return Int(position)
    }

    /// Nearest-rank percentile (`fraction` in `[0, 1]`), resolved to the upper edge of its bin and
    /// capped by `maximum`: never below the true value, at most one bin above it. A rank in the
    /// overflow bin returns `maximum`. 0 when nothing was recorded.
    public func percentile(_ fraction: Double) -> Double {
        let total = count
        guard total > 0, !counts.isEmpty else { return 0 }
        let f = fraction.isFinite ? min(max(fraction, 0), 1) : 1
        var rank = UInt64((f * Double(total)).rounded(.up))
        if rank < 1 { rank = 1 }
        if rank > total { rank = total }
        var cumulative: UInt64 = 0
        let overflow = counts.count - 1
        for index in 0..<counts.count {
            cumulative &+= counts[index]
            if cumulative >= rank {
                if index == overflow { return maximum }
                let lower = Double(index) * binWidth
                let upper = Double(index + 1) * binWidth
                // A reset that raced the writer can leave `maximum` behind the counts: then the
                // bin edge is the only honest answer.
                return maximum >= lower ? min(upper, maximum) : upper
            }
        }
        return maximum
    }
}

/// Lock-free fixed-bin histogram. One writer (the render thread) calls `record`; any thread calls
/// `snapshot` and `reset`.
///
/// REAL-TIME NOTE: `record` performs one division, two relaxed atomic increments or one increment
/// plus a relaxed load/store of the maximum; no allocation, no lock. The bins are `Atomic<UInt64>`
/// in memory allocated once in `init` (stable addresses, SE-0410); the render callback reaches
/// this object through an `unowned(unsafe)` reference. A `reset` racing a `record` can keep that
/// one sample: harmless for Diagnostics.
public final class LatencyHistogram: @unchecked Sendable {
    /// Width of one bin, seconds.
    public let binWidth: Double
    /// Regular bins; the overflow bin is one more.
    public let binCount: Int
    private let bins: UnsafeMutablePointer<Atomic<UInt64>>
    private let negative = Atomic<UInt64>(0)
    private let maximumBits = Atomic<UInt64>(0)

    /// - Parameters:
    ///   - binWidth: seconds per bin (default 0.25 ms).
    ///   - binCount: regular bins (default 256: 0-64 ms), between 1 and 65536.
    public init(binWidth: Double = 0.000_25, binCount: Int = 256) {
        let width = binWidth.isFinite && binWidth > 0 ? binWidth : 0.000_25
        let regular = min(max(binCount, 1), 65_536)
        self.binWidth = width
        self.binCount = regular
        let storage = UnsafeMutablePointer<Atomic<UInt64>>.allocate(capacity: regular + 1)
        var index = 0
        while index <= regular {
            (storage + index).initialize(to: Atomic<UInt64>(0))
            index += 1
        }
        bins = storage
    }

    deinit {
        bins.deinitialize(count: binCount + 1)
        bins.deallocate()
    }

    /// Render thread. Non-finite values are ignored; negative ones are only counted.
    public func record(_ seconds: Double) {
        guard seconds.isFinite else { return }
        if seconds < 0 {
            _ = negative.wrappingAdd(1, ordering: .relaxed)
            return
        }
        let index = LatencyHistogramSnapshot.binIndex(of: seconds, binWidth: binWidth, binCount: binCount)
        _ = bins[index].wrappingAdd(1, ordering: .relaxed)
        if seconds > Double(bitPattern: maximumBits.load(ordering: .relaxed)) {
            maximumBits.store(seconds.bitPattern, ordering: .relaxed)
        }
    }

    /// Any thread (allocates the copy: not for the render thread).
    public func snapshot() -> LatencyHistogramSnapshot {
        var counts: [UInt64] = []
        counts.reserveCapacity(binCount + 1)
        var index = 0
        while index <= binCount {
            counts.append(bins[index].load(ordering: .relaxed))
            index += 1
        }
        return LatencyHistogramSnapshot(
            binWidth: binWidth, counts: counts, negativeCount: negative.load(ordering: .relaxed),
            maximum: Double(bitPattern: maximumBits.load(ordering: .relaxed)))
    }

    /// Any thread except the writer: starts a new measurement.
    public func reset() {
        var index = 0
        while index <= binCount {
            bins[index].store(0, ordering: .relaxed)
            index += 1
        }
        negative.store(0, ordering: .relaxed)
        maximumBits.store(0, ordering: .relaxed)
    }
}
