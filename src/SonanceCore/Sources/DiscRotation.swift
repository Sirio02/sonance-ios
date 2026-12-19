// The drawn angle of the disc over track changes (ADR 0040 #11). Pure, no imports.

/// Within a track the disc's angle is a function of the audio playhead only (SPEC 7.2). Every track counts its own
/// playhead, so at a track change that angle alone would jump, in the middle of a crossfade too, under a scratching
/// finger. This value keeps an offset per stretch of one timeline: the disc goes on from the angle it had.
public struct DiscRotation: Sendable, Equatable {
    /// One published platter state, in seconds of its own track.
    public struct Sample: Sendable, Equatable {
        public var timeline: UInt64
        public var seconds: Double
        /// Seconds of audio per second.
        public var rate: Double
        /// Host clock of `seconds`.
        public var hostTime: Double

        public init(timeline: UInt64, seconds: Double, rate: Double, hostTime: Double) {
            self.timeline = timeline
            self.seconds = seconds
            self.rate = rate
            self.hostTime = hostTime
        }

        /// Seconds at `time`. Clamped: a stopped engine leaves a stale host time, the disc must not run away.
        func seconds(at time: Double) -> Double {
            let elapsed: Double = min(max(time - hostTime, -0.05), 0.25)
            return seconds + rate * elapsed
        }
    }

    /// Degrees added to the angle of the current timeline, 0..<360.
    public private(set) var offset: Double = 0
    private var last: Sample?

    public init() {}

    /// Degrees (0..<360) of the disc at host time `time`, from the latest published state. When the timeline is not the
    /// one of the previous call, the offset is set so that the angle at `time` is the one the previous state leads to.
    public mutating func degrees(_ sample: Sample, at time: Double, rpm: Double = PlatterMath.rpm33) -> Double {
        let own: Double = PlatterMath.angleDegrees(playheadSeconds: sample.seconds(at: time), rpm: rpm)
        if let last, last.timeline != sample.timeline {
            let before: Double = PlatterMath.angleDegrees(playheadSeconds: last.seconds(at: time), rpm: rpm)
            offset = Self.wrapped(before + offset - own)
        }
        last = sample
        return Self.wrapped(own + offset)
    }

    private static func wrapped(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return 0 }
        var value: Double = degrees.truncatingRemainder(dividingBy: 360)
        if value < 0 { value += 360 }
        return value >= 360 ? 0 : value
    }
}
