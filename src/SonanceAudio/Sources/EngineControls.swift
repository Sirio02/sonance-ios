// Main thread <-> render thread state of the engine that is not a platter command: the output
// gate and the Diagnostics counters of the S0.2 device criterion. Atomics only (ADR 0016).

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

    public init(
        callbacks: UInt64 = 0, maximumCallbackSeconds: Double = 0, bufferSecondsAtMaximum: Double = 0,
        lateCallbacks: UInt64 = 0, lastBufferFrames: Int = 0, starvedFrames: UInt64 = 0
    ) {
        self.callbacks = callbacks
        self.maximumCallbackSeconds = maximumCallbackSeconds
        self.bufferSecondsAtMaximum = bufferSecondsAtMaximum
        self.lateCallbacks = lateCallbacks
        self.lastBufferFrames = lastBufferFrames
        self.starvedFrames = starvedFrames
    }
}

/// Shared by the main thread (writer of the gate, reader of the counters) and the render thread.
///
/// REAL-TIME NOTE: the render thread reaches this object through an `unowned(unsafe)` reference
/// (no reference counting) and only performs relaxed atomic loads and stores on it.
final class EngineControls: Sendable {
    /// Output gate target: open (1) or closed (0). The render thread ramps toward it.
    let gateOpen = Atomic<Bool>(false)
    /// Jump to the target instead of ramping (only while the output is inaudible).
    let gateSnap = Atomic<Bool>(false)

    let callbacks = Atomic<UInt64>(0)
    /// Longest callback, in host clock ticks (`mach_absolute_time`).
    let maximumTicks = Atomic<UInt64>(0)
    /// Frames of the longest callback.
    let framesAtMaximum = Atomic<UInt64>(0)
    let lateCallbacks = Atomic<UInt64>(0)
    let lastFrames = Atomic<UInt64>(0)

    init() {}

    /// Main thread.
    func setGate(open: Bool, snap: Bool) {
        gateOpen.store(open, ordering: .relaxed)
        if snap { gateSnap.store(true, ordering: .relaxed) }
    }

    /// Main thread. A race with the render thread can at worst keep one fresh maximum, which is
    /// a real measurement anyway.
    func resetCounters() {
        callbacks.store(0, ordering: .relaxed)
        maximumTicks.store(0, ordering: .relaxed)
        framesAtMaximum.store(0, ordering: .relaxed)
        lateCallbacks.store(0, ordering: .relaxed)
    }
}
