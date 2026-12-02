// Render thread -> any thread: the latest platter state, published once per render quantum.
// A sequence lock built on atomics: the writer never waits, a reader retries if it raced a write.
// No Foundation.

import SonanceCore
import Synchronization

/// What the UI needs to draw the disc and what Diagnostics records.
public struct PublishedPlatterState: Sendable, Equatable {
    /// Platter state at the end of the last rendered quantum.
    public var platter: PlatterSnapshot
    /// Host time (seconds) at which the frame after that quantum reaches the output, as supplied
    /// by the integration layer. The UI extrapolates: `playhead + rate * (now - hostTime)`.
    public var hostTime: Double
    /// Frames rendered below full gain because PCM was missing (window miss).
    public var starvedFrames: UInt64
    /// Number of publications so far (0 = nothing published yet).
    public var generation: UInt64

    public init(
        platter: PlatterSnapshot = PlatterSnapshot(),
        hostTime: Double = 0,
        starvedFrames: UInt64 = 0,
        generation: UInt64 = 0
    ) {
        self.platter = platter
        self.hostTime = hostTime
        self.starvedFrames = starvedFrames
        self.generation = generation
    }
}

/// Single-writer mailbox. `publish` is called by the render thread only; `read` by anyone.
///
/// REAL-TIME NOTE (confirm on device): `Atomic<UInt64>` must compile to plain load/store
/// instructions on arm64 and the class reference must be captured once by the render callback.
public final class PlatterStateMailbox: Sendable {
    private let sequence = Atomic<UInt64>(0)
    private let playheadBits = Atomic<UInt64>(0)
    private let rateBits = Atomic<UInt64>(0)
    private let motorRateBits = Atomic<UInt64>(0)
    private let ghostBits = Atomic<UInt64>(0)
    private let hostTimeBits = Atomic<UInt64>(0)
    private let starved = Atomic<UInt64>(0)
    private let flags = Atomic<UInt64>(0)
    private let timelineBits = Atomic<UInt64>(0)

    public init() {}

    private static let motorOnFlag: UInt64 = 1 << 8
    private static let ghostActiveFlag: UInt64 = 1 << 9
    private static let pendingJumpFlag: UInt64 = 1 << 10
    private static let atLimitFlag: UInt64 = 1 << 11
    private static let alignedFlag: UInt64 = 1 << 12

    /// Render thread only.
    public func publish(_ snapshot: PlatterSnapshot, hostTime: Double, starvedFrames: UInt64) {
        var bits = UInt64(snapshot.mode.rawValue)
        if snapshot.motorOn { bits |= Self.motorOnFlag }
        if snapshot.ghostActive { bits |= Self.ghostActiveFlag }
        if snapshot.pendingJump { bits |= Self.pendingJumpFlag }
        if snapshot.isAtLimit { bits |= Self.atLimitFlag }
        if snapshot.isAligned { bits |= Self.alignedFlag }

        let current = sequence.load(ordering: .relaxed)
        sequence.store(current &+ 1, ordering: .sequentiallyConsistent)  // odd: write in progress
        playheadBits.store(snapshot.playhead.bitPattern, ordering: .sequentiallyConsistent)
        rateBits.store(snapshot.rate.bitPattern, ordering: .sequentiallyConsistent)
        motorRateBits.store(snapshot.motorRate.bitPattern, ordering: .sequentiallyConsistent)
        ghostBits.store(snapshot.ghostPlayhead.bitPattern, ordering: .sequentiallyConsistent)
        hostTimeBits.store(hostTime.bitPattern, ordering: .sequentiallyConsistent)
        starved.store(starvedFrames, ordering: .sequentiallyConsistent)
        flags.store(bits, ordering: .sequentiallyConsistent)
        timelineBits.store(snapshot.timeline, ordering: .sequentiallyConsistent)
        sequence.store(current &+ 2, ordering: .sequentiallyConsistent)  // even: consistent
    }

    /// Any thread. Never blocks the writer; gives up after a few retries and returns the last
    /// values it read (each field is still a valid value on its own).
    public func read() -> PublishedPlatterState {
        var state = PublishedPlatterState()
        var attempt = 0
        while attempt < 16 {
            let before = sequence.load(ordering: .sequentiallyConsistent)
            let playhead = Double(bitPattern: playheadBits.load(ordering: .sequentiallyConsistent))
            let rate = Double(bitPattern: rateBits.load(ordering: .sequentiallyConsistent))
            let motorRate = Double(bitPattern: motorRateBits.load(ordering: .sequentiallyConsistent))
            let ghost = Double(bitPattern: ghostBits.load(ordering: .sequentiallyConsistent))
            let hostTime = Double(bitPattern: hostTimeBits.load(ordering: .sequentiallyConsistent))
            let starvedFrames = starved.load(ordering: .sequentiallyConsistent)
            let bits = flags.load(ordering: .sequentiallyConsistent)
            let timeline = timelineBits.load(ordering: .sequentiallyConsistent)
            let after = sequence.load(ordering: .sequentiallyConsistent)

            state.platter = PlatterSnapshot(
                playhead: playhead,
                rate: rate,
                motorRate: motorRate,
                ghostPlayhead: ghost,
                mode: PlatterModel.Mode(rawValue: UInt8(truncatingIfNeeded: bits & 0xFF)) ?? .coupled,
                motorOn: bits & Self.motorOnFlag != 0,
                ghostActive: bits & Self.ghostActiveFlag != 0,
                pendingJump: bits & Self.pendingJumpFlag != 0,
                isAtLimit: bits & Self.atLimitFlag != 0,
                isAligned: bits & Self.alignedFlag != 0,
                timeline: timeline
            )
            state.hostTime = hostTime
            state.starvedFrames = starvedFrames
            state.generation = after / 2
            if before == after && before & 1 == 0 { break }
            attempt += 1
        }
        return state
    }
}
