// Commands from the UI/main thread to the render thread, and the fixed-size lock-free ring that
// carries them. No Foundation.

import Synchronization

/// Everything the main thread can ask of the platter. A trivial value type (no references), so it
/// can be copied into and out of the ring without allocation or reference counting.
public enum ScratchCommand: Sendable, Equatable {
    /// The hand landed on the record. `timestamp` is the touch timestamp in seconds.
    case handBegin(timestamp: Double)
    /// The hand moved by `deltaTurns` (clockwise positive = forward).
    case handMove(deltaTurns: Double, timestamp: Double)
    /// The hand lifted with the given angular velocity.
    case handEnd(velocityTurnsPerSecond: Double, timestamp: Double)
    /// Motor on = play with the start curve, off = pause with the brake curve.
    case setMotor(on: Bool)
    /// Playback speed / pitch fader (1 = normal).
    case setPitch(Double)
    /// 33 1/3, 45 or 78: changes the angle mapping only.
    case setRPM(Double)
    /// Slip mode on/off.
    case setSlip(Bool)
    /// Motor start and brake times in seconds (0-3).
    case setMotorTimes(start: Double, brake: Double)
    /// Return-to-speed time after a normal release, seconds.
    case setReleaseTime(Double)
    /// De-clicked jump to a source frame (fade out, jump, fade in).
    case seek(frame: Double)
    /// Hard reset to a source frame with the record coupled and the motor settled. No fade:
    /// only while the kernel output is inaudible or identical to what is playing (hand-off in).
    case prepare(frame: Double, motorOn: Bool)
    /// De-clicked jump to `frame` of another timeline (another track) whose PCM is at
    /// `sourceSampleRate` (fade out, switch, fade in).
    case jump(frame: Double, timeline: UInt64, sourceSampleRate: Double)
    /// `prepare` in another timeline: hard reset, no fade. Only while the output is inaudible
    /// (engine stopped or output gate closed), for example when a queue is loaded.
    case load(frame: Double, timeline: UInt64, sourceSampleRate: Double, motorOn: Bool)
    /// Live tuning of the hand coupling and of the flick (S0.3a dials): `PlatterConfig.handLead`,
    /// `flickThreshold` and `flickDeceleration`. Non-finite values keep the current setting; the
    /// rest is sanitized like any `PlatterConfig`. Takes effect at the next touch segment / release.
    case setHandTuning(lead: Double, flickThreshold: Double, flickDeceleration: Double)
    /// Latency marker (ADR 0007), not a platter command: the end of one delivered touch batch whose
    /// hand commands precede it in the ring. `timestamp` is the newest real touch of that batch
    /// (`UITouch.timestamp`, coalesced touches included). Each marker drained by a render callback is
    /// one latency sample; the hand commands themselves are not (platter-dsp.md section 13).
    case touchBatch(timestamp: Double)
}

/// Single-producer single-consumer ring of `ScratchCommand`.
///
/// The main thread pushes, the render thread pops. Wait-free on both sides: one relaxed load, one
/// acquiring load and one releasing store per operation. The storage is allocated once in `init`.
///
/// REAL-TIME NOTE (confirm on device): this is a final class so that the atomics have a stable
/// address. The render callback must capture the reference once; whether the optimizer keeps
/// `pop()` free of retain/release in the callback has to be checked in the generated code.
public final class ScratchCommandRing: @unchecked Sendable {
    public let capacity: Int
    private let mask: Int
    private let storage: UnsafeMutablePointer<ScratchCommand>
    private let head = Atomic<Int>(0)  // next slot to read, owned by the consumer
    private let tail = Atomic<Int>(0)  // next slot to write, owned by the producer

    /// - Parameter minimumCapacity: rounded up to a power of two, between 16 and 65536.
    public init(minimumCapacity: Int = 512) {
        var size = 16
        while size < minimumCapacity && size < 65_536 {
            size *= 2
        }
        capacity = size
        mask = size - 1
        storage = UnsafeMutablePointer<ScratchCommand>.allocate(capacity: size)
        storage.initialize(repeating: .setSlip(false), count: size)
    }

    deinit {
        storage.deinitialize(count: capacity)
        storage.deallocate()
    }

    /// Producer side. Returns `false` when the ring is full (the command is not stored).
    public func push(_ command: ScratchCommand) -> Bool {
        push(command, keepingFree: 0)
    }

    /// Producer side, low priority: stores `command` only if at least `reserve` slots stay free
    /// after it (clamped to `0...capacity`), so that it never takes the room of a later command
    /// pushed with plain `push`. Returns `false` when it is not stored.
    public func push(_ command: ScratchCommand, keepingFree reserve: Int) -> Bool {
        let limit = capacity - min(max(reserve, 0), capacity)
        let writeIndex = tail.load(ordering: .relaxed)
        let readIndex = head.load(ordering: .acquiring)
        if writeIndex &- readIndex >= limit { return false }
        storage[writeIndex & mask] = command
        tail.store(writeIndex &+ 1, ordering: .releasing)
        return true
    }

    /// Consumer side. Returns `nil` when the ring is empty.
    public func pop() -> ScratchCommand? {
        let readIndex = head.load(ordering: .relaxed)
        let writeIndex = tail.load(ordering: .acquiring)
        if readIndex == writeIndex { return nil }
        let command = storage[readIndex & mask]
        head.store(readIndex &+ 1, ordering: .releasing)
        return command
    }
}
