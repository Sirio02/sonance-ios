// The crossfade's memory on the render thread (ADR 0040 #4-#9): which fade is armed, how the current track was
// entered, and what each boundary means. It owns no PCM and knows no table: the caller (the engine's render state,
// or a test) tells it what the queue offers and whether both windows are there. No Foundation.

/// One fade between two queue entries, with everything that stays fixed while it is armed.
public struct CrossfadeLink: Sendable, Equatable {
    /// Entry ids (timelines of the platter); 0 = no fade.
    public var outgoing: UInt64
    public var incoming: UInt64
    public var geometry: CrossfadeGeometry

    public init(outgoing: UInt64, incoming: UInt64, geometry: CrossfadeGeometry) {
        self.outgoing = outgoing
        self.incoming = incoming
        self.geometry = geometry
    }

    /// No fade.
    public init() {
        outgoing = 0
        incoming = 0
        geometry = CrossfadeGeometry()
    }
}

/// How far one render pass may go (positions in the platter's timeline), and whether the limiter has the crossfade
/// as a reason meanwhile.
public struct CrossfadeStretch: Sendable, Equatable {
    public var lower: Double
    public var upper: Double
    public var limiterOn: Bool

    public init(lower: Double, upper: Double, limiterOn: Bool) {
        self.lower = lower
        self.upper = upper
        self.limiterOn = limiterOn
    }
}

/// The platter moved into a fade zone: from its start (in the outgoing track) or back from its end (in the incoming
/// one). The caller arms the fade if both windows are there.
public enum CrossfadeEntrance: UInt8, Sendable {
    case none
    case start
    case end
}

/// Diagnostics since the previous `takeCounts()`.
public struct CrossfadeCounts: Sendable, Equatable {
    /// Fades the platter left on the far side.
    public var completed: UInt64 = 0
    /// Changes that stayed gapless because the PCM for the fade was not there when the platter reached its start.
    public var skipped: UInt64 = 0
    /// Fades whose other track left the queue (or lost its PCM) while they sounded.
    public var abandoned: UInt64 = 0

    public init() {}
}

public struct CrossfadeDeck: Sendable {
    public enum Phase: UInt8, Sendable {
        /// One voice.
        case idle
        /// Armed, the platter is in the outgoing track (before the middle).
        case outgoing
        /// Armed, the platter is in the incoming track (after the middle).
        case incoming
        /// The other track was lost: it fades out in a few milliseconds (time, not position).
        case releasing
    }

    /// How the platter entered its current track.
    public enum Arrival: UInt8, Sendable {
        /// Load, skip, seek, slip return: nothing lies before the track (with the crossfade on).
        case byHand
        case gapless
        /// Through `arrivalLink`: going back below its end rewinds that fade.
        case faded
    }

    public private(set) var phase: Phase = .idle
    /// The fade in progress (meaningless when idle).
    public private(set) var link = CrossfadeLink()
    public private(set) var arrival: Arrival = .byHand
    public private(set) var arrivalLink = CrossfadeLink()
    // How the track before the current one had been entered: restored when the platter goes back into it.
    private var earlierArrival: Arrival = .gapless
    private var earlierLink = CrossfadeLink()
    /// Leaving the far end counts as a completed fade (not when the platter only dipped back into it from there).
    private var countsExit = false
    private var counts = CrossfadeCounts()

    /// Tolerance of the middle seen from the incoming track, frames: the two timelines round differently, and
    /// without it a platter resting exactly on the middle could change timeline for ever.
    private let middleSlack: Double = 0.001

    public init() {}

    /// The crossfade matters now even with the setting at 0.
    public var isEngaged: Bool {
        // REAL-TIME: two comparisons.
        phase != .idle || arrival == .faded
    }

    /// Both tracks of `link` are needed.
    public var isArmed: Bool {
        // REAL-TIME: two comparisons.
        phase == .outgoing || phase == .incoming
    }

    /// The fade whose two windows the decoder must keep: the armed one, or the one behind the current track.
    public var neededLink: CrossfadeLink {
        // REAL-TIME: copies a value.
        if isArmed { return link }
        if phase == .idle && arrival == .faded { return arrivalLink }
        return CrossfadeLink()
    }

    public mutating func takeCounts() -> CrossfadeCounts {
        // REAL-TIME: copies three numbers.
        let result: CrossfadeCounts = counts
        counts = CrossfadeCounts()
        return result
    }

    // MARK: One pass

    /// The boundaries of the next pass from `position`. `lower` and `upper` are the gapless ones; `upcoming` is the
    /// fade the queue and the setting give for the end of the current track; `jumping` = a de-clicked jump is fading
    /// out (it ends within milliseconds, and until then nothing may change the timeline its target is written in).
    /// The limiter's lead is `leadSeconds` of the outgoing track before the start.
    public func stretch(
        position: Double, jumping: Bool, upcoming: CrossfadeLink?, leadSeconds: Double, lower: Double, upper: Double
    ) -> CrossfadeStretch {
        // REAL-TIME: comparisons and a little arithmetic.
        let far: Double = Double.infinity
        if phase == .releasing || (jumping && phase != .idle) {
            return CrossfadeStretch(lower: -far, upper: far, limiterOn: true)
        }
        if phase == .outgoing {
            let g: CrossfadeGeometry = link.geometry
            return CrossfadeStretch(lower: g.outgoingStart, upper: g.outgoingMiddle, limiterOn: true)
        }
        if phase == .incoming {
            let g: CrossfadeGeometry = link.geometry
            return CrossfadeStretch(lower: g.incomingMiddle - middleSlack, upper: g.incomingLength, limiterOn: true)
        }
        var result = CrossfadeStretch(lower: lower, upper: upper, limiterOn: false)
        if let upcoming {
            let start: Double = upcoming.geometry.outgoingStart
            let ahead: Double = start - leadSeconds * upcoming.geometry.outgoingRate
            if position < ahead {
                result.upper = min(result.upper, ahead)
            } else if position < start {
                result.limiterOn = true
                result.lower = max(result.lower, ahead)
                result.upper = min(result.upper, start)
            } else {
                // In the zone without a fade: gapless, until the platter goes back out of it.
                result.lower = max(result.lower, start)
            }
        }
        if arrival == .faded {
            let end: Double = arrivalLink.geometry.incomingLength
            if position >= end {
                result.lower = max(result.lower, end)
            } else {
                result.upper = min(result.upper, end)
            }
        }
        return result
    }

    /// After a pass that started at `before` and completed no jump: changes the timeline at the middle, leaves the
    /// fade at its ends, and says whether the platter moved into a zone (then call `arm` or `skip`).
    public mutating func advance(
        _ kernel: inout ScratchKernel, from before: Double, upcoming: CrossfadeLink?
    ) -> CrossfadeEntrance {
        // REAL-TIME: comparisons, at most one `rebase`.
        if phase == .releasing {
            if kernel.partnerRelease <= 0 { phase = .idle }
            return .none
        }
        if kernel.platter.pendingJump { return .none }
        let position: Double = kernel.platter.playhead
        let g: CrossfadeGeometry = link.geometry
        if phase == .outgoing {
            if position >= g.outgoingMiddle {
                kernel.rebase(origin: g.outgoingStart, timeline: link.incoming, sourceSampleRate: g.incomingRate)
                kernel.swapVoices()
                earlierArrival = arrival
                earlierLink = arrivalLink
                arrival = .faded
                arrivalLink = link
                phase = .incoming
                return .none
            }
            if position >= g.outgoingStart { return .none }
            phase = .idle
        } else if phase == .incoming {
            if position < g.incomingMiddle - middleSlack {
                rebaseIntoOutgoing(&kernel, link)
                kernel.swapVoices()
                arrival = earlierArrival
                arrivalLink = earlierLink
                earlierArrival = .gapless
                phase = .outgoing
                countsExit = true
                return .none
            }
            if position < g.incomingLength { return .none }
            phase = .idle
            if countsExit { counts.completed &+= 1 }
        }
        // One voice, and `before` is in the same timeline.
        if arrival == .faded {
            let end: Double = arrivalLink.geometry.incomingLength
            if before >= end && position < end { return .end }
        }
        if let upcoming {
            let start: Double = upcoming.geometry.outgoingStart
            if before < start && position >= start { return .start }
        }
        return .none
    }

    /// Starts the fade the platter moved into. Only with the PCM of both tracks over the whole zone in the table.
    public mutating func arm(_ newLink: CrossfadeLink, at entrance: CrossfadeEntrance, _ kernel: inout ScratchKernel) {
        // REAL-TIME: copies values.
        if entrance == .none { return }
        link = newLink
        phase = entrance == .start ? .outgoing : .incoming
        countsExit = entrance == .start
        kernel.beginPartner()
    }

    /// The fade could not be armed at its start: this change stays gapless.
    public mutating func skip() {
        // REAL-TIME: one addition.
        counts.skipped &+= 1
    }

    // MARK: Events

    /// The caller crossed a gapless boundary (`ScratchKernel.rebase`) into the next or the previous track.
    public mutating func crossedGaplessly(forward: Bool) {
        // REAL-TIME: copies values.
        if forward {
            earlierArrival = arrival
            earlierLink = arrivalLink
            arrival = .gapless
        } else {
            arrival = earlierArrival
            arrivalLink = earlierLink
            earlierArrival = .gapless
        }
    }

    /// A jump completed, or a load was applied (the output is silent): one voice, and the track counts as entered by
    /// hand, wherever the platter landed (ADR 0040 #7-#8).
    public mutating func landed(_ kernel: inout ScratchKernel) {
        // REAL-TIME: copies values, at most one `rebase`.
        let behind: Bool = kernel.lastLanding < 0
        if behind && arrival == .faded && kernel.platter.timeline == arrivalLink.incoming {
            // A slip return to where the previous track still was alone: its own coordinates are the fade's.
            rebaseIntoOutgoing(&kernel, arrivalLink)
            arrival = .byHand
        } else {
            // Behind frame 0 otherwise: the target was carried over a gapless boundary while the jump faded out.
            // Let the platter cross back into the track it was meant for.
            arrival = behind ? .gapless : .byHand
        }
        earlierArrival = behind ? .byHand : .gapless
        phase = .idle
    }

    /// The queue no longer offers the other track of the armed fade. `audible`: its PCM can still be read, it fades
    /// out in a few milliseconds; otherwise (the engine was stopped meanwhile) it is gone at once.
    public mutating func abandon(audible: Bool) {
        // REAL-TIME: copies values.
        if !isArmed { return }
        counts.abandoned &+= 1
        if phase == .incoming {
            arrival = .gapless
            earlierArrival = .gapless
        }
        phase = audible ? .releasing : .idle
    }

    /// The PCM of a track that was fading out is gone (the engine was stopped meanwhile).
    public mutating func cancelRelease() {
        // REAL-TIME: one store.
        if phase == .releasing { phase = .idle }
    }

    /// From the incoming track's coordinates back to the outgoing track's.
    private func rebaseIntoOutgoing(_ kernel: inout ScratchKernel, _ link: CrossfadeLink) {
        // REAL-TIME: pure arithmetic.
        let g: CrossfadeGeometry = link.geometry
        kernel.rebase(
            origin: -g.outgoingStart * g.incomingRate / g.outgoingRate, timeline: link.outgoing,
            sourceSampleRate: g.outgoingRate)
    }
}
