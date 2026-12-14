// ScratchController: the Audio <-> UI contract of SPEC 8, producer side.
// The vinyl UI calls begin / move / end from the main thread; the commands cross to the render
// thread through the lock-free ring. No Foundation.

/// Main-thread front end of the scratch engine. Not thread-safe: use it from one thread only
/// (the main thread). The ring it writes to is the only state shared with the render thread.
///
/// Angles are in radians, clockwise positive (clockwise = forward in the track). Timestamps are
/// `UITouch.timestamp` values in seconds; pass every coalesced touch, in order.
public final class ScratchController {
    public let ring: ScratchCommandRing
    /// Commands that could not be queued because the ring was full (render thread stalled).
    /// Touch-batch markers are not commands and are never counted here.
    public private(set) var droppedCommands: Int = 0
    /// Timestamp of the latest hand command (`begin` / `move` / `end`), `nil` before the first one. The engine
    /// uses it to attribute starved frames to a scratch (Diagnostics).
    public private(set) var lastHandTimestamp: Double?

    private var carriedTurns: Double = 0
    private var deferredEnd: ScratchCommand?
    /// Ring slots a touch-batch marker must leave free: markers are the first thing a filling
    /// ring refuses, so they never cost a hand command its slot.
    private let markerReserve: Int

    private static let radiansPerTurn: Double = 6.283185307179586

    public init(ring: ScratchCommandRing) {
        self.ring = ring
        markerReserve = max(4, ring.capacity / 8)
    }

    /// Latency marker (ADR 0007): call once at the end of every touches began / moved / ended /
    /// cancelled handler that sent hand commands, after them, with the timestamp of the newest
    /// real touch of the batch (coalesced touches included). Never pass a synthetic time (a held
    /// still grab stamped with `CACurrentMediaTime()`, a display-link time): those are not
    /// delivered touches. A marker that does not fit (non-finite timestamp, ring nearly full) is
    /// dropped silently: it is not counted in `droppedCommands` and never retried.
    public func markTouchBatch(timestamp: Double) {
        flush()
        guard timestamp.isFinite else { return }
        _ = ring.push(.touchBatch(timestamp: timestamp), keepingFree: markerReserve)
    }

    /// The finger landed on the disc at `angle`. The mapping is relative, so the audio side does
    /// not use the absolute angle: the record is grabbed where it is, without any jump.
    public func begin(angle: Double, timestamp: Double) {
        _ = angle
        flush()
        carriedTurns = 0
        noteHand(timestamp)
        send(.handBegin(timestamp: timestamp))
    }

    /// The finger moved by `deltaAngle` radians since the previous call.
    public func move(deltaAngle: Double, timestamp: Double) {
        flush()
        guard deltaAngle.isFinite else { return }
        noteHand(timestamp)
        let turns = carriedTurns + deltaAngle / Self.radiansPerTurn
        if ring.push(.handMove(deltaTurns: turns, timestamp: timestamp)) {
            carriedTurns = 0
        } else {
            // Do not lose rotation within a gesture: the next move carries it.
            carriedTurns = turns
            droppedCommands += 1
        }
    }

    /// The finger lifted with `angularVelocity` radians per second.
    public func end(angularVelocity: Double, timestamp: Double) {
        flush()
        noteHand(timestamp)
        if carriedTurns != 0 {
            if ring.push(.handMove(deltaTurns: carriedTurns, timestamp: timestamp)) { carriedTurns = 0 }
        }
        let command = ScratchCommand.handEnd(
            velocityTurnsPerSecond: angularVelocity / Self.radiansPerTurn, timestamp: timestamp)
        if !ring.push(command) {
            // An end must never be lost, or the record would stay held: retry on the next call.
            deferredEnd = command
            droppedCommands += 1
        }
    }

    /// Retries a deferred `end`. Called by every other method; call it from a display-link tick
    /// too if the UI can go quiet after a touch ends.
    public func flush() {
        if let command = deferredEnd, ring.push(command) {
            deferredEnd = nil
        }
    }

    public func setMotor(on: Bool) { send(.setMotor(on: on)) }
    public func setPitch(_ pitch: Double) { send(.setPitch(pitch)) }
    public func setRPM(_ rpm: Double) { send(.setRPM(rpm)) }
    public func setSlip(_ enabled: Bool) { send(.setSlip(enabled)) }
    public func setMotorTimes(start: Double, brake: Double) { send(.setMotorTimes(start: start, brake: brake)) }
    public func setReleaseTime(_ seconds: Double) { send(.setReleaseTime(seconds)) }
    /// Live tuning of the hand coupling and the flick; see `ScratchCommand.setHandTuning`.
    public func setHandTuning(lead: Double, flickThreshold: Double, flickDeceleration: Double) {
        send(.setHandTuning(lead: lead, flickThreshold: flickThreshold, flickDeceleration: flickDeceleration))
    }
    public func seek(toFrame frame: Double) { send(.seek(frame: frame)) }
    public func prepare(frame: Double, motorOn: Bool) { send(.prepare(frame: frame, motorOn: motorOn)) }
    /// De-clicked jump to another track (timeline); see `ScratchCommand.jump`.
    public func jump(toFrame frame: Double, timeline: UInt64, sourceSampleRate: Double) {
        send(.jump(frame: frame, timeline: timeline, sourceSampleRate: sourceSampleRate))
    }
    /// Hard load of a track (timeline) while the output is inaudible; see `ScratchCommand.load`.
    public func load(frame: Double, timeline: UInt64, sourceSampleRate: Double, motorOn: Bool) {
        send(.load(frame: frame, timeline: timeline, sourceSampleRate: sourceSampleRate, motorOn: motorOn))
    }

    private func noteHand(_ timestamp: Double) {
        if timestamp.isFinite { lastHandTimestamp = timestamp }
    }

    private func send(_ command: ScratchCommand) {
        flush()
        if !ring.push(command) { droppedCommands += 1 }
    }
}
