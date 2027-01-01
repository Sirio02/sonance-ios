// ScratchKernel: the whole render-thread side of the scratchable vinyl in one value type.
// It owns the PlatterModel, turns it into samples with VariableRateReader and applies the
// de-click gains. `AVAudioSourceNode` only calls it (ADR 0008). No Foundation, no AVFoundation.
//
// Real-time rules: no allocation, no locks, no classes, no existentials. The caller owns every buffer.
// REAL-TIME NOTE (confirm on device): keep the kernel in memory the render callback reaches without
// going through a class property (for example an `UnsafeMutablePointer<ScratchKernel>` allocated
// once), so that no dynamic exclusivity check or retain/release runs per callback.

import SonanceCore

/// De-click settings of the kernel, in frames.
public struct ScratchKernelConfig: Sendable, Equatable {
    /// Length of the fade used around a jump (seek, slip return) and of the fade-in when missing
    /// PCM becomes available, output frames. 144 frames = 3 ms at 48 kHz.
    public var declickFrames: Double = 144
    /// Length of the position-based fade toward missing PCM, source frames.
    public var edgeFadeFrames: Double = 1024

    public init() {}

    func sanitized() -> ScratchKernelConfig {
        var c = self
        c.declickFrames = declickFrames.isFinite ? min(max(declickFrames, 16), 48_000) : 144
        c.edgeFadeFrames = edgeFadeFrames.isFinite ? min(max(edgeFadeFrames, 64), 480_000) : 1024
        return c
    }
}

/// The other track of a crossfade (ADR 0040), as one stretch of rendering needs it. The kernel reads it at the
/// position tied to the platter's and adds it under the fade's gains.
public struct CrossfadeVoice: Sendable {
    /// PCM of the other track over the whole fade.
    public var window: PCMWindow
    public var geometry: CrossfadeGeometry
    /// The platter is in the incoming track: the voice is the outgoing one.
    public var platterIsIncoming: Bool
    /// The other track was lost: it fades out over `declickFrames` while the platter's track returns to full gain.
    public var isReleasing: Bool

    public init(window: PCMWindow, geometry: CrossfadeGeometry, platterIsIncoming: Bool, isReleasing: Bool) {
        self.window = window
        self.geometry = geometry
        self.platterIsIncoming = platterIsIncoming
        self.isReleasing = isReleasing
    }
}

public struct ScratchKernel: Sendable {
    public private(set) var platter: PlatterModel
    public private(set) var config: ScratchKernelConfig
    /// Gain that follows PCM availability: falls with the edge fade, rises at most `1 / declickFrames` per frame.
    public private(set) var availabilityGain: Double
    /// Linear phase of the jump fade in `[0, 1]`; the applied gain is its smoothstep.
    public private(set) var jumpFade: Double
    /// Gain applied to the most recently rendered frame.
    public private(set) var lastGain: Float
    /// Frames rendered below full gain because PCM was missing.
    public private(set) var starvedFrames: UInt64
    /// The finite `touchBatch` marker timestamps consumed by the last `drain`, in ring order (touch
    /// clock, seconds); empty when it consumed none. Each one is a latency sample of ADR 0007: the
    /// batch's hand commands act on the first frame rendered next. Hand commands are not samples.
    public private(set) var drainedTouchBatches: TouchBatchTimestamps
    /// Jumps completed (seek, slip return, timeline jump) and hard positions set (`prepare`, `load`) so far: the
    /// caller compares it to learn that the platter moved by something else than its rotation.
    public private(set) var landings: UInt64
    /// Where the latest of them landed, frames of the timeline it landed in.
    public private(set) var lastLanding: Double
    /// Availability gain of the other voice of a crossfade, as `availabilityGain` for the platter's track.
    public private(set) var partnerAvailability: Double
    /// Linear phase of the fade-out of a lost voice: 1 = not started, 0 = gone.
    public private(set) var partnerRelease: Double
    /// Gain applied to the other voice in the most recent frame rendered with one.
    public private(set) var lastPartnerGain: Float

    public init(platter: PlatterModel = PlatterModel(), config: ScratchKernelConfig = ScratchKernelConfig()) {
        self.platter = platter
        self.config = config.sanitized()
        self.availabilityGain = 1
        self.jumpFade = 1
        self.lastGain = 1
        self.starvedFrames = 0
        self.drainedTouchBatches = TouchBatchTimestamps()
        self.landings = 0
        self.lastLanding = platter.playhead
        self.partnerAvailability = 1
        self.partnerRelease = 1
        self.lastPartnerGain = 0
    }

    // MARK: Control (render thread)

    public mutating func configure(_ newConfig: ScratchKernelConfig) {
        config = newConfig.sanitized()
    }

    public mutating func apply(_ command: ScratchCommand) {
        switch command {
        case .handBegin(let timestamp):
            platter.handBegin(timestamp: timestamp)
        case .handMove(let deltaTurns, let timestamp):
            platter.handMove(deltaTurns: deltaTurns, timestamp: timestamp)
        case .handEnd(let velocity, let timestamp):
            platter.handEnd(velocityTurnsPerSecond: velocity, timestamp: timestamp)
        case .setMotor(let on):
            platter.setMotor(on: on)
        case .setPitch(let pitch):
            platter.setPitch(pitch)
        case .setRPM(let rpm):
            platter.setRPM(rpm)
        case .setSlip(let enabled):
            platter.setSlip(enabled)
        case .setMotorTimes(let start, let brake):
            platter.setMotorTimes(start: start, brake: brake)
        case .setReleaseTime(let seconds):
            platter.setReleaseTime(seconds)
        case .seek(let frame):
            platter.seek(toFrame: frame)
        case .prepare(let frame, let motorOn):
            platter.prepare(playheadFrame: frame, motorOn: motorOn)
            availabilityGain = 1
            jumpFade = 1
            noteLanding()
        case .jump(let frame, let timeline, let sourceSampleRate):
            platter.seek(toFrame: frame, timeline: timeline, sourceSampleRate: sourceSampleRate)
        case .load(let frame, let timeline, let sourceSampleRate, let motorOn):
            platter.rebase(origin: 0, timeline: timeline, sourceSampleRate: sourceSampleRate)
            platter.prepare(playheadFrame: frame, motorOn: motorOn)
            availabilityGain = 1
            jumpFade = 1
            noteLanding()
        case .setHandTuning(let lead, let threshold, let deceleration):
            // Only these three fields change, so `configure` leaves the motion state and every
            // derived value untouched: no rate discontinuity. The lead acts from the next touch
            // segment, the flick settings from the next release.
            var c = platter.config
            if lead.isFinite { c.handLead = lead }
            if threshold.isFinite { c.flickThreshold = threshold }
            if deceleration.isFinite { c.flickDeceleration = deceleration }
            platter.configure(c)
        case .touchBatch:
            // A latency marker, collected by `drain`; nothing for the platter.
            break
        }
    }

    /// Gapless track boundary: re-expresses the platter in the next (or previous) track's
    /// coordinates without any audible change (`PlatterModel.rebase`). Gains are untouched.
    public mutating func rebase(origin: Double, timeline: UInt64, sourceSampleRate: Double) {
        platter.rebase(origin: origin, timeline: timeline, sourceSampleRate: sourceSampleRate)
    }

    private mutating func noteLanding() {
        // REAL-TIME: two stores.
        landings &+= 1
        lastLanding = platter.playhead
    }

    /// A crossfade starts: the other voice has its PCM and is not being released.
    public mutating func beginPartner() {
        // REAL-TIME: three stores.
        partnerAvailability = 1
        partnerRelease = 1
        lastPartnerGain = 0
    }

    /// The timeline changed in the middle of a fade: each voice keeps its own availability.
    public mutating func swapVoices() {
        // REAL-TIME: two stores.
        let own: Double = availabilityGain
        availabilityGain = partnerAvailability
        partnerAvailability = own
    }

    /// Applies every command waiting in the ring. Call at the top of the render callback.
    /// Collects the `touchBatch` markers in `drainedTouchBatches` (inline storage, oldest kept on
    /// overflow; non-finite timestamps are ignored). Real-time safe: no allocation.
    public mutating func drain(_ ring: ScratchCommandRing) {
        drainedTouchBatches.removeAll()
        while let command = ring.pop() {
            if case .touchBatch(let timestamp) = command {
                if timestamp.isFinite { drainedTouchBatches.append(timestamp) }
                continue
            }
            apply(command)
        }
    }

    // MARK: Render

    /// Renders `frameCount` frames at the platter position and advances the platter.
    ///
    /// - Parameters:
    ///   - window: PCM around the playhead. Pass `PCMWindow.empty` when nothing is decoded.
    ///   - left: output, channel 0. With `right == nil` it receives the mono mix.
    ///   - right: output, channel 1, or `nil` for mono output.
    ///   - frameCount: frames to render; clipped to the buffer sizes.
    public mutating func render(
        window: PCMWindow,
        left: UnsafeMutableBufferPointer<Float>,
        right: UnsafeMutableBufferPointer<Float>?,
        frameCount: Int
    ) {
        var count = min(frameCount, left.count)
        if let right { count = min(count, right.count) }
        // With infinite boundaries the bounded render only returns early right after a completed
        // jump; the same window simply carries on.
        var done = 0
        while done < count {
            let leftPart = UnsafeMutableBufferPointer(rebasing: left[done..<count])
            var rightPart: UnsafeMutableBufferPointer<Float>?
            if let right { rightPart = UnsafeMutableBufferPointer(rebasing: right[done..<count]) }
            let rendered = render(
                window: window, left: leftPart, right: rightPart, frameCount: count - done,
                lowerBoundary: -Double.infinity, upperBoundary: Double.infinity)
            if rendered <= 0 { break }
            done += rendered
        }
    }

    /// Renders like `render(window:left:right:frameCount:)` but returns early, so that the caller
    /// can switch coordinates and windows at the exact frame:
    /// - before the first frame whose playhead is `>= upperBoundary` or `< lowerBoundary` (a track
    ///   boundary: the caller calls `rebase` and renders the rest with the neighbour's window);
    /// - right after any jump completed (seek, slip return or a jump into another timeline). That
    ///   frame is silent anyway (jump fade at 0); the window passed in may not cover the new
    ///   position, so the caller picks the window again before the fade-in reads it.
    ///
    /// Returns the number of frames written, from the start of the buffers. With infinite
    /// boundaries and no jump it renders everything, exactly like `render`. The stopping frame
    /// depends on the playhead only, so the output does not depend on the block size.
    @discardableResult
    public mutating func render(
        window: PCMWindow,
        left: UnsafeMutableBufferPointer<Float>,
        right: UnsafeMutableBufferPointer<Float>?,
        frameCount: Int,
        lowerBoundary: Double,
        upperBoundary: Double
    ) -> Int {
        var count = min(frameCount, left.count)
        if let right { count = min(count, right.count) }
        guard count > 0, let leftOut = left.baseAddress else { return 0 }
        let rightOut = right?.baseAddress
        let fadeStep = 1.0 / config.declickFrames
        let source0 = window.frameCount > 0 ? window.channel0 : nil
        let source1 = window.frameCount > 0 ? window.channel1 : nil

        var n = 0
        while n < count {
            // Track boundary: hand back to the caller before reading this frame.
            let here = platter.playhead
            if here >= upperBoundary || here < lowerBoundary { break }

            // Jump fade: down to zero, jump while silent, back up.
            if platter.pendingJump {
                jumpFade -= fadeStep
                if jumpFade <= 0 {
                    jumpFade = 0
                    platter.completeJump()
                    noteLanding()
                    // This frame is silent (gain 0 anyway). The window may belong to the old
                    // position or timeline: only a window that already covers the new position
                    // updates the availability (as a normal frame would); a miss is not judged
                    // here, the caller re-plans first. Then hand back.
                    let landed = platter.playhead
                    let covered = VariableRateReader.edgeGain(
                        window: window, position: landed, fadeFrames: config.edgeFadeFrames)
                    if covered >= 1 && availabilityGain < 1 {
                        availabilityGain = min(1, availabilityGain + fadeStep)
                    }
                    leftOut[n] = 0
                    if let rightOut { rightOut[n] = 0 }
                    lastGain = 0
                    platter.stepFrame()
                    n += 1
                    break
                }
            } else if jumpFade < 1 {
                jumpFade = min(1, jumpFade + fadeStep)
            }

            let position = platter.playhead
            let target = VariableRateReader.edgeGain(
                window: window, position: position, fadeFrames: config.edgeFadeFrames)
            if target < availabilityGain {
                availabilityGain = target
            } else if availabilityGain < 1 {
                availabilityGain = min(target, availabilityGain + fadeStep)
            }
            if target < 1 { starvedFrames &+= 1 }

            let gain = Float(availabilityGain * VariableRateReader.smoothstep(jumpFade))
            var a: Float = 0
            var b: Float = 0
            if gain > 0, let source0 {
                let step = platter.sourceStep
                a = VariableRateReader.read(samples: source0, window: window, position: position, step: step)
                if let source1 {
                    b = VariableRateReader.read(samples: source1, window: window, position: position, step: step)
                } else {
                    b = a
                }
                a *= gain
                b *= gain
            }
            if let rightOut {
                leftOut[n] = a
                rightOut[n] = b
            } else {
                leftOut[n] = source1 == nil ? a : 0.5 * (a + b)
            }
            lastGain = gain

            platter.stepFrame()
            n += 1
        }
        return n
    }

    /// Renders like the function above, with the other track of a crossfade added under equal-power gains that depend
    /// on the platter position only (`CrossfadeGeometry`). It returns early in the same cases and, while the voice is
    /// being released, right before the first frame without it (`partnerRelease == 0`): from that frame on the other
    /// `render` gives the same output.
    ///
    /// Both voices share the jump fade; each follows its own PCM, so a hole in one never silences the other. A frame
    /// counts as starved only when a voice that can be heard misses PCM.
    @discardableResult
    public mutating func render(
        window: PCMWindow,
        partner: CrossfadeVoice,
        left: UnsafeMutableBufferPointer<Float>,
        right: UnsafeMutableBufferPointer<Float>?,
        frameCount: Int,
        lowerBoundary: Double,
        upperBoundary: Double
    ) -> Int {
        // REAL-TIME: value types and the caller's buffers only; the loop is bounded by the frame count.
        var count: Int = min(frameCount, left.count)
        if let right { count = min(count, right.count) }
        guard count > 0, let leftOut = left.baseAddress else { return 0 }
        let rightOut: UnsafeMutablePointer<Float>? = right?.baseAddress
        let fadeStep: Double = 1.0 / config.declickFrames
        let edgeFade: Double = config.edgeFadeFrames
        let geometry: CrossfadeGeometry = partner.geometry
        let incoming: Bool = partner.platterIsIncoming
        let rateRatio: Double = incoming
            ? geometry.outgoingRate / geometry.incomingRate
            : geometry.incomingRate / geometry.outgoingRate

        var n = 0
        while n < count {
            let here: Double = platter.playhead
            if here >= upperBoundary || here < lowerBoundary { break }

            if partner.isReleasing {
                partnerRelease -= fadeStep
                if partnerRelease <= 0 {
                    partnerRelease = 0
                    break
                }
            }

            // Jump fade, as with one voice: the switch frame is silent, then hand back.
            if platter.pendingJump {
                jumpFade -= fadeStep
                if jumpFade <= 0 {
                    jumpFade = 0
                    platter.completeJump()
                    noteLanding()
                    leftOut[n] = 0
                    if let rightOut { rightOut[n] = 0 }
                    lastGain = 0
                    lastPartnerGain = 0
                    platter.stepFrame()
                    n += 1
                    break
                }
            } else if jumpFade < 1 {
                jumpFade = min(1, jumpFade + fadeStep)
            }

            // The fade's gains at this position.
            let progress: Double = incoming ? geometry.progress(incoming: here) : geometry.progress(outgoing: here)
            let gains: (outgoing: Double, incoming: Double) = CrossfadeGeometry.gains(progress)
            var ownFade: Double = incoming ? gains.incoming : gains.outgoing
            var otherFade: Double = incoming ? gains.outgoing : gains.incoming
            if partner.isReleasing {
                let rest: Double = VariableRateReader.smoothstep(partnerRelease)
                ownFade += (1 - ownFade) * (1 - rest)
                otherFade *= rest
            }

            // PCM availability of each voice.
            let ownTarget: Double = VariableRateReader.edgeGain(window: window, position: here, fadeFrames: edgeFade)
            if ownTarget < availabilityGain {
                availabilityGain = ownTarget
            } else if availabilityGain < 1 {
                availabilityGain = min(ownTarget, availabilityGain + fadeStep)
            }
            let there: Double = incoming
                ? geometry.outgoingPosition(incoming: here) : geometry.incomingPosition(outgoing: here)
            let otherTarget: Double = VariableRateReader.edgeGain(
                window: partner.window, position: there, fadeFrames: edgeFade)
            if otherTarget < partnerAvailability {
                partnerAvailability = otherTarget
            } else if partnerAvailability < 1 {
                partnerAvailability = min(otherTarget, partnerAvailability + fadeStep)
            }
            if (ownTarget < 1 && ownFade > 0) || (otherTarget < 1 && otherFade > 0) { starvedFrames &+= 1 }

            let shared: Double = VariableRateReader.smoothstep(jumpFade)
            let ownGain = Float(availabilityGain * shared * ownFade)
            let otherGain = Float(partnerAvailability * shared * otherFade)
            let step: Double = platter.sourceStep
            var a: Float = 0
            var b: Float = 0
            if ownGain > 0 {
                let own: (left: Float, right: Float) = Self.readFrame(window, position: here, step: step)
                a = own.left * ownGain
                b = own.right * ownGain
            }
            if otherGain > 0 {
                let other: (left: Float, right: Float) = Self.readFrame(
                    partner.window, position: there, step: step * rateRatio)
                a += other.left * otherGain
                b += other.right * otherGain
            }
            if let rightOut {
                leftOut[n] = a
                rightOut[n] = b
            } else {
                leftOut[n] = 0.5 * (a + b)
            }
            lastGain = ownGain
            lastPartnerGain = otherGain

            platter.stepFrame()
            n += 1
        }
        return n
    }

    /// Both channels of one frame (a mono window feeds both).
    @inline(__always)
    private static func readFrame(
        _ window: PCMWindow, position: Double, step: Double
    ) -> (left: Float, right: Float) {
        // REAL-TIME: reads the window only.
        guard window.frameCount > 0, let channel0 = window.channel0 else { return (0, 0) }
        let a: Float = VariableRateReader.read(samples: channel0, window: window, position: position, step: step)
        guard let channel1 = window.channel1 else { return (a, a) }
        let b: Float = VariableRateReader.read(samples: channel1, window: window, position: position, step: step)
        return (a, b)
    }

    /// State to publish after a render quantum.
    public var snapshot: PlatterSnapshot { platter.snapshot }
}
