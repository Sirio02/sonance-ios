// Main thread <-> render thread state of the engine that is not a platter command: the output
// gate, the Diagnostics counters of the S0.2 device criterion and the S0.3a latency histograms.
// Atomics only (ADR 0016).

import SonanceDSP
import Synchronization

/// Diagnostics of the render callback, read on the main thread.
public struct RenderStatistics: Sendable, Equatable {
    /// Render callbacks since the last reset.
    public var callbacks: UInt64
    /// Longest time spent inside the render callback, seconds.
    public var maximumCallbackSeconds: Double
    /// Duration of the buffer that callback had to fill, seconds (the real-time budget).
    public var bufferSecondsAtMaximum: Double
    /// Callbacks that took longer than their buffer lasts (a sure underrun downstream).
    public var lateCallbacks: UInt64
    /// Frames requested by the latest callback.
    public var lastBufferFrames: Int
    /// Frames rendered below full gain because decoded PCM was missing (window misses).
    public var starvedFrames: UInt64
    /// Frames the limiter played at least 0.1 dB below their own level (ADR 0040).
    public var limitedFrames: UInt64
    /// Largest gain reduction of the limiter, dB (positive; 0 = it never worked).
    public var maximumReductionDB: Double
    /// Crossfades the platter left on the far side (ADR 0040).
    public var fadesCompleted: UInt64
    /// Track changes that stayed gapless because the decoder was not ready when the fade should have started.
    public var fadesSkipped: UInt64
    /// Crossfades whose other track left the queue while they sounded (faded out in a few milliseconds). A seek or a
    /// skip out of a fade is not counted.
    public var fadesAbandoned: UInt64

    public init(
        callbacks: UInt64 = 0, maximumCallbackSeconds: Double = 0, bufferSecondsAtMaximum: Double = 0,
        lateCallbacks: UInt64 = 0, lastBufferFrames: Int = 0, starvedFrames: UInt64 = 0,
        limitedFrames: UInt64 = 0, maximumReductionDB: Double = 0,
        fadesCompleted: UInt64 = 0, fadesSkipped: UInt64 = 0, fadesAbandoned: UInt64 = 0
    ) {
        self.callbacks = callbacks
        self.maximumCallbackSeconds = maximumCallbackSeconds
        self.bufferSecondsAtMaximum = bufferSecondsAtMaximum
        self.lateCallbacks = lateCallbacks
        self.lastBufferFrames = lastBufferFrames
        self.starvedFrames = starvedFrames
        self.limitedFrames = limitedFrames
        self.maximumReductionDB = maximumReductionDB
        self.fadesCompleted = fadesCompleted
        self.fadesSkipped = fadesSkipped
        self.fadesAbandoned = fadesAbandoned
    }
}

/// Scratch latency by the ADR 0007 definition and the cost of the scratch path (spike S0.3a),
/// read on the main thread. Times in seconds. Percentiles are nearest-rank, resolved to the upper
/// edge of their 0.25 ms bin (never below the true value); above 64 ms they read the maximum.
public struct LatencyStatistics: Sendable, Equatable {
    /// Touch-batch markers (`ScratchController.markTouchBatch`) drained by render callbacks: the
    /// delivered batches of ADR 0007. Hand commands without a marker are not counted.
    public var count: Int
    /// Samples in the `drain` histogram (one per marker, at most 8 per callback; negative values
    /// excluded).
    public var drainCount: Int
    /// Samples in the `present` histogram. 0 when no callback had a valid host time (offline
    /// manual rendering): then the `present` percentiles read 0 and mean nothing.
    public var presentCount: Int
    /// `present < 0` (clock mismatch would show here; not in `presentCount`).
    public var negativeCount: Int
    /// Markers beyond the 8 a single callback records (the oldest 8 are kept); in `count`, in no
    /// histogram.
    public var overflowCount: Int
    /// Callback start (`mach_absolute_time`) minus the batch's newest touch timestamp: the
    /// main-thread and scheduling part.
    public var drainP50: Double, drainP95: Double, drainMax: Double
    /// `mHostTime` of the buffer's first frame minus the same touch timestamp: the software latency
    /// of ADR 0007 (the criterion value, <= 15 ms). Valid only when `presentCount > 0`.
    public var presentP50: Double, presentP95: Double, presentMax: Double
    /// Callbacks rendered while the record was not plainly coupled to the motor (hand on, release,
    /// flick) or that consumed a touch-batch marker.
    public var scratchCallbacks: UInt64
    /// Longest of those callbacks and the duration of the buffer it filled.
    public var scratchMaximumCallbackSeconds: Double
    public var scratchBufferSecondsAtMaximum: Double

    public init(
        count: Int = 0, drainCount: Int = 0, presentCount: Int = 0, negativeCount: Int = 0,
        overflowCount: Int = 0,
        drainP50: Double = 0, drainP95: Double = 0, drainMax: Double = 0,
        presentP50: Double = 0, presentP95: Double = 0, presentMax: Double = 0,
        scratchCallbacks: UInt64 = 0, scratchMaximumCallbackSeconds: Double = 0,
        scratchBufferSecondsAtMaximum: Double = 0
    ) {
        self.count = count
        self.drainCount = drainCount
        self.presentCount = presentCount
        self.negativeCount = negativeCount
        self.overflowCount = overflowCount
        self.drainP50 = drainP50
        self.drainP95 = drainP95
        self.drainMax = drainMax
        self.presentP50 = presentP50
        self.presentP95 = presentP95
        self.presentMax = presentMax
        self.scratchCallbacks = scratchCallbacks
        self.scratchMaximumCallbackSeconds = scratchMaximumCallbackSeconds
        self.scratchBufferSecondsAtMaximum = scratchBufferSecondsAtMaximum
    }
}

/// How the output gate reaches its target.
enum GateSnap: UInt8, Sendable {
    /// Ramp from the current gain (20 ms).
    case none = 0
    /// Jump to the target at once (only while the output is inaudible, or a settled load).
    case toTarget = 1
    /// Restart from 0, then ramp to the target: a fade-in after the engine was stopped, whatever
    /// gain the last callback before the stop left behind.
    case fromSilence = 2
}

/// Shared by the main thread (writer of the gate, reader of the counters) and the render thread.
///
/// REAL-TIME NOTE: the render thread reaches this object through an `unowned(unsafe)` reference
/// (no reference counting) and only performs atomic loads, stores and exchanges on it (lock-free).
final class EngineControls: Sendable {
    /// Output gate target: open (1) or closed (0). The render thread ramps toward it.
    let gateOpen = Atomic<Bool>(false)
    /// A `GateSnap` raw value the render thread consumes (exchanges back to `.none`) at the start of
    /// its next callback. Written on every `setGate`, so a stale request never survives a newer one.
    let gateSnap = Atomic<UInt8>(GateSnap.none.rawValue)

    let callbacks = Atomic<UInt64>(0)
    /// Longest callback, in host clock ticks (`mach_absolute_time`).
    let maximumTicks = Atomic<UInt64>(0)
    /// Frames of the longest callback.
    let framesAtMaximum = Atomic<UInt64>(0)
    let lateCallbacks = Atomic<UInt64>(0)
    let lastFrames = Atomic<UInt64>(0)

    // Limiter (ADR 0040).
    let limitedFrames = Atomic<UInt64>(0)
    /// Smallest linear gain the limiter applied (`Double` bits; 1 = none). The main thread computes the dB.
    let minimumLimiterGainBits = Atomic<UInt64>((1.0 as Double).bitPattern)

    // Crossfade (ADR 0040).
    let fadesCompleted = Atomic<UInt64>(0)
    let fadesSkipped = Atomic<UInt64>(0)
    let fadesAbandoned = Atomic<UInt64>(0)

    // S0.3a latency (ADR 0007) and scratch-path cost.
    /// Callback start minus each drained touch-batch timestamp.
    let drainLatency = LatencyHistogram()
    /// Buffer host time minus each drained touch-batch timestamp.
    let presentLatency = LatencyHistogram()
    /// Touch-batch markers drained (stored and overflowed).
    let touchBatches = Atomic<UInt64>(0)
    /// Markers beyond the per-callback storage (counted, not recorded).
    let touchBatchOverflow = Atomic<UInt64>(0)
    let scratchCallbacks = Atomic<UInt64>(0)
    /// Longest scratch-window callback, host clock ticks, and its frames.
    let scratchMaximumTicks = Atomic<UInt64>(0)
    let scratchFramesAtMaximum = Atomic<UInt64>(0)

    init() {}

    /// Main thread. `gateOpen` is written first and `gateSnap` with release: the render thread
    /// reads `gateSnap` with acquire, then `gateOpen`, so it never pairs a snap with an older target.
    func setGate(open: Bool, snap: GateSnap) {
        gateOpen.store(open, ordering: .releasing)
        gateSnap.store(snap.rawValue, ordering: .releasing)
    }

    /// Main thread. A race with the render thread can at worst keep one fresh maximum, which is
    /// a real measurement anyway.
    func resetCounters() {
        callbacks.store(0, ordering: .relaxed)
        maximumTicks.store(0, ordering: .relaxed)
        framesAtMaximum.store(0, ordering: .relaxed)
        lateCallbacks.store(0, ordering: .relaxed)
        limitedFrames.store(0, ordering: .relaxed)
        minimumLimiterGainBits.store((1.0 as Double).bitPattern, ordering: .relaxed)
        fadesCompleted.store(0, ordering: .relaxed)
        fadesSkipped.store(0, ordering: .relaxed)
        fadesAbandoned.store(0, ordering: .relaxed)
    }

    /// Main thread. Same race tolerance as `resetCounters`.
    func resetLatency() {
        drainLatency.reset()
        presentLatency.reset()
        touchBatches.store(0, ordering: .relaxed)
        touchBatchOverflow.store(0, ordering: .relaxed)
        scratchCallbacks.store(0, ordering: .relaxed)
        scratchMaximumTicks.store(0, ordering: .relaxed)
        scratchFramesAtMaximum.store(0, ordering: .relaxed)
    }
}
