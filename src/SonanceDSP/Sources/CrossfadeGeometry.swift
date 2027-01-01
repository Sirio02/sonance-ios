// The crossfade as geometry (ADR 0040 #3-#4): two tracks on one platter, so that everything about a fade is a pure
// function of the platter position. No time, no state, no Foundation.
//
// Outgoing track A (nA frames at rate rA), incoming track B (at rate rB), length F seconds:
//
//     A:  ...----------[ start = nA - F rA ......... middle ......... nA ]
//     B:               [ 0 ...................... F rB / 2 ......... F rB ]----------...
//
// The platter's timeline is A up to the middle and B from there on.

public struct CrossfadeGeometry: Sendable, Equatable {
    /// A fade shorter than this is no fade (the change stays gapless).
    public static var minimumSeconds: Double { 0.005 }

    /// Length F in seconds; 0 in the empty geometry (`init()`).
    public let seconds: Double
    /// Frames of the outgoing track.
    public let outgoingFrames: Double
    public let outgoingRate: Double
    public let incomingRate: Double
    /// F in frames of the outgoing track: always whole, so that two tracks at one rate stay aligned to whole frames
    /// together (both voices are then exact copies of their PCM, scaled by the gains).
    public let outgoingLength: Double
    /// F in frames of the incoming track: where the fade ends in it.
    public let incomingLength: Double

    /// No fade (a placeholder: never armed).
    public init() {
        seconds = 0
        outgoingFrames = 0
        outgoingRate = 48_000
        incomingRate = 48_000
        outgoingLength = 0
        incomingLength = 0
    }

    /// The fade for a setting of `wanted` seconds: at most half of either track, so that three tracks never sound
    /// together. `nil` when what is left is shorter than `minimumSeconds`.
    public init?(
        seconds wanted: Double, outgoingFrames nA: Int, outgoingRate rA: Double, incomingFrames nB: Int,
        incomingRate rB: Double
    ) {
        // REAL-TIME: pure arithmetic.
        guard wanted > 0, nA > 0, nB > 0, rA > 0, rB > 0 else { return nil }
        let halfA: Double = 0.5 * Double(nA) / rA
        let halfB: Double = 0.5 * Double(nB) / rB
        let limited: Double = min(wanted, min(halfA, halfB))
        let length: Double = (limited * rA).rounded(.down)
        let result: Double = length / rA
        guard result >= Self.minimumSeconds else { return nil }
        seconds = result
        outgoingFrames = Double(nA)
        outgoingRate = rA
        incomingRate = rB
        outgoingLength = length
        incomingLength = length * (rB / rA)
    }

    // MARK: Boundaries

    /// Where the fade starts, in the outgoing track (frame 0 of the incoming one).
    public var outgoingStart: Double { outgoingFrames - outgoingLength }
    /// Where the timeline changes, in the outgoing track.
    public var outgoingMiddle: Double { outgoingStart + 0.5 * outgoingLength }
    /// Where the timeline changes, in the incoming track.
    public var incomingMiddle: Double { 0.5 * incomingLength }

    // MARK: Positions

    /// The incoming track's frame under the needle when the outgoing one is at `position`.
    public func incomingPosition(outgoing position: Double) -> Double {
        // REAL-TIME: pure arithmetic.
        (position - outgoingStart) * (incomingRate / outgoingRate)
    }

    /// The outgoing track's frame under the needle when the incoming one is at `position`.
    public func outgoingPosition(incoming position: Double) -> Double {
        // REAL-TIME: pure arithmetic.
        outgoingStart + position * (outgoingRate / incomingRate)
    }

    /// Progress of the fade, 0 at its start and 1 at its end (not clamped). Never called on the empty geometry.
    public func progress(outgoing position: Double) -> Double {
        // REAL-TIME: pure arithmetic.
        (position - outgoingStart) / outgoingLength
    }

    public func progress(incoming position: Double) -> Double {
        // REAL-TIME: pure arithmetic.
        position / incomingLength
    }

    // MARK: Gains

    /// Equal-power gains: the powers are `1 - s` and `s` with `s` the smoothstep of the progress. Exactly (1, 0) up to
    /// the start and (0, 1) from the end on, equal at the middle, finite slope everywhere (at most 1.74 per unit of
    /// progress), so a scratch over an edge makes no step.
    public static func gains(_ progress: Double) -> (outgoing: Double, incoming: Double) {
        // REAL-TIME: `squareRoot` is one `fsqrt` instruction, not a call.
        let power: Double = VariableRateReader.smoothstep(progress)
        return ((1 - power).squareRoot(), power.squareRoot())
    }
}
