// PlatterModel: the one physical model behind scratch, release, flick, backspin, motor brake/start,
// pitch, 33/45/78 rpm and slip mode (ADR 0008). Design and equations: docs/design/platter-dsp.md.
//
// Real-time notes: a value type made of Doubles and Bools, no imports, no allocation, no classes,
// no existentials. `stepFrame()` is meant to be called once per output frame on the render thread.

@inline(__always)
private func sane(_ value: Double, _ lower: Double, _ upper: Double, _ fallback: Double) -> Double {
    guard value.isFinite else { return fallback }
    return min(max(value, lower), upper)
}

@inline(__always)
private func clamped(_ value: Double, _ limit: Double) -> Double {
    min(max(value, -limit), limit)
}

/// Moves `value` toward `target` by at most `maxStep` and lands on it exactly.
@inline(__always)
private func approach(_ value: Double, _ target: Double, _ maxStep: Double) -> Double {
    let delta = target - value
    if delta > maxStep { return value + maxStep }
    if delta < -maxStep { return value - maxStep }
    return target
}

/// Parameters of the platter. Every value is sanitized by `PlatterModel`; out-of-range or non-finite
/// values fall back to a legal one, so no input can produce NaN or an unbounded rate.
public struct PlatterConfig: Sendable, Equatable {
    /// Sample rate of the render callback (one `stepFrame()` lasts `1 / outputSampleRate` seconds).
    public var outputSampleRate: Double = 48_000
    /// Sample rate of the decoded PCM. The playhead is measured in frames at this rate.
    public var sourceSampleRate: Double = 48_000
    /// Nominal rotation speed. Only changes the angle mapping (one turn = 60 / rpm s), never the audio speed.
    public var rpm: Double = PlatterMath.rpm33
    /// Motor target rate (playback speed, pitch fader). 1 = normal speed.
    public var pitch: Double = 1.0
    /// Seconds for the motor to go from standstill to `pitch` (SPEC 7.3: 0-3 s).
    public var startTime: Double = 0.6
    /// Seconds for the motor to go from `pitch` to standstill (SPEC 7.3: 0-3 s).
    public var brakeTime: Double = 0.8
    /// Upper bound of the time the record takes to rejoin the motor after a normal release (SPEC 19 #1).
    public var releaseTime: Double = 0.2
    /// Shortest ramp ever used, so a "0 s" setting still cannot step the rate.
    public var minimumRampTime: Double = 0.005
    /// Whether a fast release coasts (flick / backspin) instead of returning in `releaseTime`.
    public var flickEnabled: Bool = true
    /// Release speed (absolute rate) at or above which the release is a flick.
    public var flickThreshold: Double = 2.5
    /// Deceleration of a flicked record toward the motor, in rate units per second (slipmat friction).
    public var flickDeceleration: Double = 4.0
    /// Time constant of the hand coupling (critically damped follower), seconds.
    public var handTimeConstant: Double = 0.004
    /// Aim point of each touch segment in touch intervals: -0.5 = smoothest (quadratic B-spline),
    /// 0 = aim at the latest touch, > 0 = predict ahead. See the design doc for the trade-off table.
    public var handLead: Double = -0.5
    /// Expected time between touch batches before any has been measured (60 Hz device, ADR 0007).
    public var nominalTouchInterval: Double = 1.0 / 60.0
    /// Shortest timestamp span used for one hand velocity estimate, seconds.
    public var velocityWindow: Double = 0.008
    /// 1 = use each velocity estimate as is; lower values low-pass it (noisy digitizers).
    public var velocitySmoothing: Double = 1.0
    /// Rate clamp (SPEC 7.3: +-6x).
    public var maximumRate: Double = 6.0
    /// Largest distance, in seconds of audio, the record may trail the hand before the excess is dropped.
    public var maximumLag: Double = 0.25
    /// Slip mode: a ghost playhead keeps running while the hand is on the record (off by default).
    public var slipEnabled: Bool = false
    /// Lowest playhead position, source frames.
    public var lowerLimit: Double = -1.0e15
    /// Highest playhead position, source frames.
    public var upperLimit: Double = 1.0e15
    /// Largest per-frame nudge (source frames) used to land on a whole frame once the record is
    /// coupled at exactly 1x. 0 disables the alignment.
    public var alignmentStep: Double = 0.001

    public init() {}

    /// A copy with every field forced into its legal range.
    public func sanitized() -> PlatterConfig {
        let d = PlatterConfig()
        var c = self
        c.outputSampleRate = sane(outputSampleRate, 8_000, 384_000, d.outputSampleRate)
        c.sourceSampleRate = sane(sourceSampleRate, 8_000, 384_000, d.sourceSampleRate)
        c.rpm = sane(rpm, 1, 200, d.rpm)
        c.pitch = sane(pitch, 0.25, 4, d.pitch)
        c.startTime = sane(startTime, 0, 3, d.startTime)
        c.brakeTime = sane(brakeTime, 0, 3, d.brakeTime)
        c.releaseTime = sane(releaseTime, 0.02, 1, d.releaseTime)
        c.minimumRampTime = sane(minimumRampTime, 0.001, 0.1, d.minimumRampTime)
        c.flickThreshold = sane(flickThreshold, 0.5, 100, d.flickThreshold)
        c.flickDeceleration = sane(flickDeceleration, 0.5, 100, d.flickDeceleration)
        c.handTimeConstant = sane(handTimeConstant, 0.002, 0.05, d.handTimeConstant)
        c.handLead = sane(handLead, -0.5, 1, d.handLead)
        c.nominalTouchInterval = sane(nominalTouchInterval, 0.004, 0.05, d.nominalTouchInterval)
        c.velocityWindow = sane(velocityWindow, 0.001, 0.05, d.velocityWindow)
        c.velocitySmoothing = sane(velocitySmoothing, 0.05, 1, d.velocitySmoothing)
        c.maximumRate = sane(maximumRate, 1, 6, d.maximumRate)
        c.maximumLag = sane(maximumLag, 0.01, 1, d.maximumLag)
        c.lowerLimit = sane(lowerLimit, -1.0e15, 1.0e15, d.lowerLimit)
        c.upperLimit = sane(upperLimit, -1.0e15, 1.0e15, d.upperLimit)
        if c.upperLimit < c.lowerLimit { c.upperLimit = c.lowerLimit }
        c.alignmentStep = sane(alignmentStep, 0, 0.01, d.alignmentStep)
        return c
    }
}

/// A copy of the observable platter state, safe to hand to another thread.
public struct PlatterSnapshot: Sendable, Equatable {
    public var playhead: Double
    public var rate: Double
    public var motorRate: Double
    public var ghostPlayhead: Double
    public var mode: PlatterModel.Mode
    public var motorOn: Bool
    public var ghostActive: Bool
    public var pendingJump: Bool
    public var isAtLimit: Bool
    public var isAligned: Bool
    /// Coordinate system of `playhead` (see `PlatterModel.timeline`).
    public var timeline: UInt64

    public init(
        playhead: Double = 0, rate: Double = 0, motorRate: Double = 0, ghostPlayhead: Double = 0,
        mode: PlatterModel.Mode = .coupled, motorOn: Bool = false, ghostActive: Bool = false,
        pendingJump: Bool = false, isAtLimit: Bool = false, isAligned: Bool = false, timeline: UInt64 = 0
    ) {
        self.playhead = playhead
        self.rate = rate
        self.motorRate = motorRate
        self.ghostPlayhead = ghostPlayhead
        self.mode = mode
        self.motorOn = motorOn
        self.ghostActive = ghostActive
        self.pendingJump = pendingJump
        self.isAtLimit = isAtLimit
        self.isAligned = isAligned
        self.timeline = timeline
    }
}

/// The record on the platter.
///
/// Units: `playhead` is in source frames; `rate` is dimensionless (seconds of audio per second,
/// 1 = normal speed, negative = reverse). The angle is derived from the playhead and never stored.
public struct PlatterModel: Sendable {
    public enum Mode: UInt8, Sendable {
        /// The record sits on the platter and turns with the motor (`rate == motorRate`).
        case coupled = 0
        /// A hand holds the record; the motor keeps turning underneath.
        case hand = 1
        /// The hand let go; slipmat friction pulls the record back to the motor speed.
        case releasing = 2
    }

    // MARK: Observable state

    public private(set) var config: PlatterConfig
    /// Read position in source frames.
    public private(set) var playhead: Double
    /// Rate of the record.
    public private(set) var rate: Double
    /// Rate of the motor (platter under the slipmat).
    public private(set) var motorRate: Double
    public private(set) var motorOn: Bool
    public private(set) var mode: Mode
    /// Slip mode: where the track would be if nobody had touched it. Valid while `ghostActive`.
    public private(set) var ghostPlayhead: Double
    public private(set) var ghostActive: Bool
    /// A position jump (seek or slip return) is waiting for the audio side to fade out.
    /// Whoever owns the model calls `completeJump()` once the output gain is zero.
    public private(set) var pendingJump: Bool
    /// The playhead is pinned to `lowerLimit` or `upperLimit`.
    public private(set) var isAtLimit: Bool
    /// Opaque tag of the coordinate system `playhead` is measured in, chosen by the integration
    /// (for example the queue entry whose PCM the frames address). 0 by default. Changed only by
    /// `rebase` and by a jump to another timeline (`seek(toFrame:timeline:sourceSampleRate:)`).
    public private(set) var timeline: UInt64

    // MARK: Private state

    private var jumpTarget: Double
    private var jumpToGhost: Bool
    private var jumpTimeline: UInt64     // coordinate system of `jumpTarget`
    private var jumpSampleRate: Double   // source sample rate of that coordinate system
    // Hand coupling.
    private var handTruth: Double        // where the hand says the playhead is, source frames
    private var handTarget: Double       // smooth target the record follows, source frames
    private var handVelocity: Double     // latest hand velocity estimate, rate units
    private var hasVelocity: Bool
    private var velocityAnchorTime: Double
    private var velocityAccumulated: Double  // seconds of audio since the velocity anchor
    private var touchInterval: Double    // measured time between touch batches, seconds
    private var sinceLastPlan: Double
    private var planElapsed: Double
    private var planDuration: Double
    private var planSlope: Double        // mean target velocity of the segment, rate units
    private var planStartVelocity: Double
    private var planEndVelocity: Double
    private var targetVelocity: Double
    private var releaseSlew: Double      // rate units per second
    // Derived from the config.
    private var frameDuration: Double
    private var frameRatio: Double       // source frames per output frame at rate 1
    private var secondsPerTurn: Double
    private var omega: Double
    private var startSlew: Double
    private var brakeSlew: Double

    // MARK: Setup

    public init(config: PlatterConfig = PlatterConfig(), playheadFrame: Double = 0, motorOn: Bool = false) {
        let c = config.sanitized()
        self.config = c
        self.playhead = 0
        self.rate = 0
        self.motorRate = 0
        self.motorOn = false
        self.mode = .coupled
        self.ghostPlayhead = 0
        self.ghostActive = false
        self.pendingJump = false
        self.isAtLimit = false
        self.timeline = 0
        self.jumpTarget = 0
        self.jumpToGhost = false
        self.jumpTimeline = 0
        self.jumpSampleRate = c.sourceSampleRate
        self.handTruth = 0
        self.handTarget = 0
        self.handVelocity = 0
        self.hasVelocity = false
        self.velocityAnchorTime = 0
        self.velocityAccumulated = 0
        self.touchInterval = c.nominalTouchInterval
        self.sinceLastPlan = 0
        self.planElapsed = 0
        self.planDuration = c.nominalTouchInterval
        self.planSlope = 0
        self.planStartVelocity = 0
        self.planEndVelocity = 0
        self.targetVelocity = 0
        self.releaseSlew = 1
        self.frameDuration = 1
        self.frameRatio = 1
        self.secondsPerTurn = 1
        self.omega = 1
        self.startSlew = 1
        self.brakeSlew = 1
        refreshDerived()
        prepare(playheadFrame: playheadFrame, motorOn: motorOn)
    }

    private mutating func refreshDerived() {
        frameDuration = 1.0 / config.outputSampleRate
        frameRatio = config.sourceSampleRate / config.outputSampleRate
        secondsPerTurn = 60.0 / config.rpm
        omega = 1.0 / config.handTimeConstant
        startSlew = config.pitch / max(config.startTime, config.minimumRampTime)
        brakeSlew = config.pitch / max(config.brakeTime, config.minimumRampTime)
    }

    private func clampToLimits(_ frame: Double) -> Double {
        guard !frame.isNaN else { return min(max(0, config.lowerLimit), config.upperLimit) }
        return min(max(frame, config.lowerLimit), config.upperLimit)
    }

    /// Replaces the configuration. State is kept; the playhead is re-clamped to the new limits.
    public mutating func configure(_ newConfig: PlatterConfig) {
        config = newConfig.sanitized()
        refreshDerived()
        playhead = clampToLimits(playhead)
        if !config.slipEnabled {
            ghostActive = false
            if pendingJump && jumpToGhost { pendingJump = false }
        }
    }

    public mutating func setPitch(_ pitch: Double) {
        guard pitch.isFinite else { return }
        var c = config
        c.pitch = pitch
        configure(c)
    }

    public mutating func setRPM(_ rpm: Double) {
        guard rpm.isFinite else { return }
        var c = config
        c.rpm = rpm
        configure(c)
    }

    public mutating func setSlip(_ enabled: Bool) {
        var c = config
        c.slipEnabled = enabled
        configure(c)
    }

    public mutating func setMotorTimes(start: Double, brake: Double) {
        guard start.isFinite, brake.isFinite else { return }
        var c = config
        c.startTime = start
        c.brakeTime = brake
        configure(c)
    }

    public mutating func setReleaseTime(_ seconds: Double) {
        guard seconds.isFinite else { return }
        var c = config
        c.releaseTime = seconds
        configure(c)
    }

    /// Motor on = play (start curve), off = pause (brake curve).
    public mutating func setMotor(on: Bool) {
        motorOn = on
    }

    /// Hard reset to a known position with the record coupled and the motor already settled.
    /// No ramp: only for use while the output is inaudible or provably identical (hand-off in).
    public mutating func prepare(playheadFrame: Double, motorOn: Bool) {
        playhead = clampToLimits(playheadFrame)
        self.motorOn = motorOn
        motorRate = motorOn ? config.pitch : 0
        rate = motorRate
        mode = .coupled
        ghostPlayhead = playhead
        ghostActive = false
        pendingJump = false
        jumpToGhost = false
        isAtLimit = false
        targetVelocity = 0
    }

    // MARK: Derived values

    public var playheadSeconds: Double { playhead / config.sourceSampleRate }
    public var ghostPlayheadSeconds: Double { ghostPlayhead / config.sourceSampleRate }
    /// Source frames travelled per output frame (signed). This is what the reader needs.
    public var sourceStep: Double { rate * frameRatio }
    public var isHandEngaged: Bool { mode == .hand }
    /// Disc angle in degrees, `[0, 360)`: a function of the playhead only (SPEC 7.2).
    public var angleDegrees: Double { PlatterMath.angleDegrees(playheadSeconds: playheadSeconds, rpm: config.rpm) }
    /// Unwrapped disc angle in turns.
    public var angleTurns: Double { PlatterMath.angleTurns(playheadSeconds: playheadSeconds, rpm: config.rpm) }
    /// Coupled, motor settled and the playhead on a whole source frame: at pitch 1 and equal sample
    /// rates the reader output is then a bit-exact copy of the PCM (hand-off out is transparent).
    public var isAligned: Bool {
        mode == .coupled && !pendingJump && motorRate == (motorOn ? config.pitch : 0)
            && playhead == playhead.rounded()
    }

    public var snapshot: PlatterSnapshot {
        PlatterSnapshot(
            playhead: playhead, rate: rate, motorRate: motorRate, ghostPlayhead: ghostPlayhead,
            mode: mode, motorOn: motorOn, ghostActive: ghostActive, pendingJump: pendingJump,
            isAtLimit: isAtLimit, isAligned: isAligned, timeline: timeline
        )
    }

    // MARK: Hand (ScratchController contract, SPEC 8)

    /// The hand lands on the record. The mapping starts from the current position: no jump.
    /// `timestamp` is in the touch clock (seconds); only differences between timestamps are used.
    public mutating func handBegin(timestamp: Double) {
        // Critically damped stop without overshoot: the record comes to rest `rate / omega`
        // seconds of audio ahead, which is where the hand is taken to be.
        let anchor = clampToLimits(playhead + rate * config.handTimeConstant * config.sourceSampleRate)
        handTruth = anchor
        handTarget = anchor
        handVelocity = 0
        hasVelocity = false
        velocityAccumulated = 0
        velocityAnchorTime = timestamp.isFinite ? timestamp : 0
        touchInterval = config.nominalTouchInterval
        sinceLastPlan = 0
        targetVelocity = 0
        startPlan(toward: anchor, endVelocity: 0)
        if config.slipEnabled {
            let resumingGhost = ghostActive && pendingJump && jumpToGhost
            if !resumingGhost { ghostPlayhead = playhead }
            ghostActive = true
        }
        if pendingJump && jumpToGhost { pendingJump = false }
        mode = .hand
    }

    /// The hand moved by `deltaTurns` (clockwise positive = forward) at `timestamp`.
    /// Call once per touch sample, coalesced touches included, in order.
    public mutating func handMove(deltaTurns: Double, timestamp: Double) {
        guard mode == .hand, deltaTurns.isFinite else { return }
        let seconds = clamped(deltaTurns, 4) * secondsPerTurn
        handTruth = clampToLimits(handTruth + seconds * config.sourceSampleRate)
        velocityAccumulated += seconds

        if timestamp.isFinite {
            let span = timestamp - velocityAnchorTime
            if span >= config.velocityWindow {
                // A long span means the finger was resting (no events while still): the motion
                // happened within the last touch interval or so, not over the whole span.
                let effectiveSpan = min(span, 1.5 * touchInterval)
                let estimate = clamped(velocityAccumulated / effectiveSpan, 2 * config.maximumRate)
                if hasVelocity {
                    handVelocity += config.velocitySmoothing * (estimate - handVelocity)
                } else {
                    handVelocity = estimate
                    hasVelocity = true
                }
                velocityAccumulated = 0
                velocityAnchorTime = timestamp
            } else if span < 0 {
                // Timestamps went backwards: restart the window, keep the last estimate.
                velocityAccumulated = 0
                velocityAnchorTime = timestamp
            }
        }

        // Touches of one batch arrive in the same render quantum; only a real gap is an interval sample.
        if sinceLastPlan > 0.002 {
            let sample = min(max(sinceLastPlan, 0.004), 0.05)
            touchInterval += 0.25 * (sample - touchInterval)
            sinceLastPlan = 0
        }

        let endVelocity = clamped(handVelocity, config.maximumRate)
        let aim = handTruth + config.handLead * endVelocity * touchInterval * config.sourceSampleRate
        startPlan(toward: clampToLimits(aim), endVelocity: endVelocity)
    }

    /// The hand lifts. `velocityTurnsPerSecond` is the release velocity measured by the UI; it only
    /// classifies the release (flick or not). The rate itself stays continuous.
    public mutating func handEnd(velocityTurnsPerSecond: Double, timestamp: Double) {
        guard mode == .hand else { return }
        let reference = velocityTurnsPerSecond.isFinite
            ? clamped(velocityTurnsPerSecond * secondsPerTurn, config.maximumRate)
            : rate
        if config.flickEnabled && abs(reference) >= config.flickThreshold {
            releaseSlew = config.flickDeceleration
        } else {
            releaseSlew = max(1, abs(motorRate - rate)) / config.releaseTime
        }
        mode = .releasing
        if config.slipEnabled && ghostActive {
            pendingJump = true
            jumpToGhost = true
        }
    }

    /// Starts a new target segment from the current target state toward `aim` (source frames).
    private mutating func startPlan(toward aim: Double, endVelocity: Double) {
        let duration = touchInterval
        var distance = (aim - handTarget) / config.sourceSampleRate
        // The hand outran the clamp: drop the excess instead of catching up for seconds.
        if distance > config.maximumLag {
            handTruth = clampToLimits(handTruth - (distance - config.maximumLag) * config.sourceSampleRate)
            distance = config.maximumLag
        } else if distance < -config.maximumLag {
            handTruth = clampToLimits(handTruth - (distance + config.maximumLag) * config.sourceSampleRate)
            distance = -config.maximumLag
        }
        planDuration = duration
        planSlope = distance / duration
        planStartVelocity = targetVelocity
        planEndVelocity = endVelocity
        planElapsed = 0
    }

    // MARK: Jumps (seek, slip return)

    /// Requests a de-clicked jump. The position changes when `completeJump()` is called.
    public mutating func seek(toFrame frame: Double) {
        guard frame.isFinite else { return }
        jumpTarget = clampToLimits(frame)
        jumpToGhost = false
        jumpTimeline = timeline
        jumpSampleRate = config.sourceSampleRate
        pendingJump = true
    }

    /// Requests a de-clicked jump to `frame` of another coordinate system (another track): the
    /// position, the timeline and the source sample rate change together when `completeJump()` is
    /// called. With the current timeline and sample rate this is `seek(toFrame:)`.
    public mutating func seek(toFrame frame: Double, timeline target: UInt64, sourceSampleRate: Double) {
        guard frame.isFinite else { return }
        jumpTarget = clampToLimits(frame)
        jumpToGhost = false
        jumpTimeline = target
        jumpSampleRate = sane(sourceSampleRate, 8_000, 384_000, config.sourceSampleRate)
        pendingJump = true
    }

    /// Re-expresses the whole state in another coordinate system, without any audible change:
    /// every frame-valued quantity `x` becomes `(x - origin) * newRate / oldRate`, so positions keep
    /// their time and the rate (seconds of audio per second), the motor, the hand and the release
    /// carry on as if nothing happened. Used at a gapless track boundary: `origin` is the frame of
    /// the old coordinates where the new track starts. With equal rates and a whole `origin` an
    /// aligned playhead stays aligned (bit-exact concatenation). A pending seek in the old
    /// coordinates is carried over. The limits are absolute and are not transformed.
    public mutating func rebase(origin: Double, timeline target: UInt64, sourceSampleRate: Double) {
        guard origin.isFinite else { return }
        var c = config
        c.sourceSampleRate = sane(sourceSampleRate, 8_000, 384_000, config.sourceSampleRate)
        let k = c.sourceSampleRate / config.sourceSampleRate
        playhead = (playhead - origin) * k
        ghostPlayhead = (ghostPlayhead - origin) * k
        handTruth = (handTruth - origin) * k
        handTarget = (handTarget - origin) * k
        if pendingJump && (jumpToGhost
            || (jumpTimeline == timeline && jumpSampleRate == config.sourceSampleRate)) {
            jumpTarget = (jumpTarget - origin) * k
            jumpTimeline = target
            jumpSampleRate = c.sourceSampleRate
        }
        timeline = target
        configure(c)  // derived values for the new rate; re-clamps the playhead
        ghostPlayhead = clampToLimits(ghostPlayhead)
        handTruth = clampToLimits(handTruth)
        handTarget = clampToLimits(handTarget)
    }

    /// Performs the pending jump. Call while the output gain is zero.
    public mutating func completeJump() {
        guard pendingJump else { return }
        if !jumpToGhost && (jumpTimeline != timeline || jumpSampleRate != config.sourceSampleRate) {
            completeTimelineJump()
            return
        }
        let destination = clampToLimits(jumpToGhost ? ghostPlayhead : jumpTarget)
        let shift = destination - playhead
        playhead = destination
        if mode == .hand {
            handTruth = clampToLimits(handTruth + shift)
            handTarget = clampToLimits(handTarget + shift)
        } else {
            mode = .coupled
            rate = motorRate
        }
        if jumpToGhost { ghostActive = false }
        pendingJump = false
        jumpToGhost = false
    }

    /// A jump into another coordinate system: the hand state is carried over by `rebase` (same
    /// offsets in time), the playhead lands exactly on the target, a slip ghost restarts there.
    private mutating func completeTimelineJump() {
        let destination = jumpTarget
        let k = jumpSampleRate / config.sourceSampleRate
        pendingJump = false  // so that `rebase` does not move the target again
        rebase(origin: playhead - destination / k, timeline: jumpTimeline, sourceSampleRate: jumpSampleRate)
        playhead = clampToLimits(destination)
        if ghostActive { ghostPlayhead = playhead }
        if mode != .hand {
            mode = .coupled
            rate = motorRate
        }
        jumpToGhost = false
    }

    // MARK: Integration

    /// Advances the model by one output frame.
    public mutating func stepFrame() {
        // 1. Motor: constant torque toward the target, lands on it exactly.
        let motorTarget = motorOn ? config.pitch : 0
        if motorRate != motorTarget {
            let slew = abs(motorTarget) > abs(motorRate) ? startSlew : brakeSlew
            motorRate = approach(motorRate, motorTarget, slew * frameDuration)
        }

        // 2. Record.
        switch mode {
        case .coupled:
            rate = motorRate
        case .releasing:
            rate = approach(rate, motorRate, releaseSlew * frameDuration)
            if rate == motorRate { mode = .coupled }
        case .hand:
            // Target velocity: cubic Hermite segment over one touch interval, then a linear tail
            // to zero (finger still = record still).
            var velocity = 0.0
            if planElapsed < planDuration {
                let u = planElapsed / planDuration
                velocity = 6 * u * (1 - u) * planSlope
                    + (3 * u * u - 4 * u + 1) * planStartVelocity
                    + (3 * u * u - 2 * u) * planEndVelocity
            } else if planElapsed < 2 * planDuration {
                velocity = planEndVelocity * (2 - planElapsed / planDuration)
            }
            velocity = clamped(velocity, config.maximumRate)
            targetVelocity = velocity
            // Critically damped follower with velocity feed-forward.
            let error = clamped((handTarget - playhead) / config.sourceSampleRate, config.maximumLag)
            rate += (omega * omega * error + 2 * omega * (velocity - rate)) * frameDuration
            rate = clamped(rate, config.maximumRate)
            handTarget = clampToLimits(handTarget + velocity * frameRatio)
            planElapsed += frameDuration
            sinceLastPlan += frameDuration
        }
        if !rate.isFinite { rate = 0 }

        // 3. Playhead.
        var next = playhead + rate * frameRatio
        if mode == .coupled && rate == 1 && frameRatio == 1 && !pendingJump && config.alignmentStep > 0 {
            // Coupled at exactly 1x: drift onto a whole frame so the reader becomes a bit-exact copy.
            let nearest = next.rounded()
            let offset = next - nearest
            if offset != 0 {
                if abs(offset) <= config.alignmentStep {
                    next = nearest
                } else {
                    next -= offset > 0 ? config.alignmentStep : -config.alignmentStep
                }
            }
        }
        if !next.isFinite { next = playhead }
        if next <= config.lowerLimit {
            next = config.lowerLimit
            isAtLimit = true
            if mode != .coupled && rate < 0 { rate = 0 }
        } else if next >= config.upperLimit {
            next = config.upperLimit
            isAtLimit = true
            if mode != .coupled && rate > 0 { rate = 0 }
        } else {
            isAtLimit = false
        }
        playhead = next

        // 4. Slip ghost: runs with the motor, whatever the hand does.
        if ghostActive {
            ghostPlayhead = clampToLimits(ghostPlayhead + motorRate * frameRatio)
        }
    }

    /// Advances the model by `frames` output frames (UI previews and tests).
    public mutating func advance(frames: Int) {
        var remaining = frames
        while remaining > 0 {
            stepFrame()
            remaining -= 1
        }
    }
}
