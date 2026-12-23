// The locked groove (I-04, ADR 0050 #8): when the queue ends by itself the record goes on turning in its run-out groove.
// Pure: how the disc turns without the engine, and when it may. The sound and the clock are the app's (`LockedGroove`).

/// The angle of a disc that turns while the engine is paused, and what is left of it afterwards.
///
/// While it turns the angle comes from here alone. When it ends, the angle is the audio's again (SPEC 7.2) plus an
/// offset that stays: the disc goes on from where it was, as at a track change (`DiscRotation`). The turn may run down
/// (`coast`) instead of stopping dead. Radians, clockwise; times in seconds of one clock.
public struct RunOutSpin: Sendable, Equatable {
    private struct Turning: Sendable, Equatable {
        var angle: Double
        var since: Double
        var speed: Double
    }

    private struct Coasting: Sendable, Equatable {
        var since: Double
        var speed: Double
        var constant: Double
    }

    private var turning: Turning?
    private var coasting: Coasting?
    private var base: Double = 0

    public init() {}

    public var isTurning: Bool { turning != nil }

    /// Starts from the `angle` shown at `time`, at `rate` times 33 1/3 rpm.
    public mutating func begin(angle: Double, at time: Double, rate: Double) {
        let speed: Double = PlatterMath.degreesPerSecond(rpm: PlatterMath.rpm33) * rate * Double.pi / 180
        turning = Turning(angle: angle, since: time, speed: speed)
        coasting = nil
    }

    /// The disc's angle while it turns; nil otherwise.
    public func angle(at time: Double) -> Double? {
        turning.map { (t: Turning) -> Double in CoreMath.wrapPi(t.angle + t.speed * (time - t.since)) }
    }

    /// The end at `time`, when the audio's own angle is `audio`. `coast`: time constant of the run down, 0 = at once.
    public mutating func end(at time: Double, audio: Double, coast: Double) {
        guard let turning, let shown: Double = angle(at: time) else { return }
        self.turning = nil
        base = CoreMath.wrapPi(shown - audio)
        coasting = coast > 0 ? Coasting(since: time, speed: turning.speed, constant: coast) : nil
    }

    /// A hand stops what is left of the turn.
    public mutating func halt(at time: Double) {
        guard coasting != nil else { return }
        base = offset(at: time)
        coasting = nil
    }

    /// Added to the audio's angle while the disc does not turn by itself.
    public func offset(at time: Double) -> Double {
        guard let coasting else { return base }
        let elapsed: Double = max(time - coasting.since, 0)
        let run: Double = coasting.speed * coasting.constant * (1 - CoreMath.exponential(-elapsed / coasting.constant))
        return CoreMath.wrapPi(base + run)
    }
}

public enum LockedGrooveRules {
    /// Left alone, the record turns this long, seconds.
    public static let limit: Double = 60

    /// Everything the locked groove depends on.
    public struct Situation: Sendable, Equatable {
        public var isOn: Bool
        public var inFront: Bool
        public var isPlaying: Bool
        public var isSelfTesting: Bool
        public var reduceMotion: Bool
        public var voiceOver: Bool
        public var otherAudio: Bool
        public var handOnDisc: Bool

        public init(
            isOn: Bool = true, inFront: Bool = true, isPlaying: Bool = false, isSelfTesting: Bool = false,
            reduceMotion: Bool = false, voiceOver: Bool = false, otherAudio: Bool = false, handOnDisc: Bool = false
        ) {
            self.isOn = isOn
            self.inFront = inFront
            self.isPlaying = isPlaying
            self.isSelfTesting = isSelfTesting
            self.reduceMotion = reduceMotion
            self.voiceOver = voiceOver
            self.otherAudio = otherAudio
            self.handOnDisc = handOnDisc
        }
    }

    public enum Mode: Sendable, Equatable {
        /// The disc turns without a sound (VoiceOver is speaking).
        case silent
        case sounding
    }

    /// Nil: the disc must not turn, or must stop.
    public static func mode(_ now: Situation) -> Mode? {
        guard now.isOn, now.inFront, !now.isPlaying, !now.isSelfTesting, !now.reduceMotion, !now.otherAudio,
            !now.handOnDisc
        else { return nil }
        return now.voiceOver ? .silent : .sounding
    }

    /// Why it ends.
    public enum Ending: String, Sendable, CaseIterable {
        /// The music starts, or the player asks for it.
        case player
        case hand
        case timeUp
        /// A call, the headphones unplugged, the app sent to the background: not one more sound.
        case cutOff
        /// The switch, Reduce Motion, another app.
        case notWanted

        /// Time constant with which the disc runs down, seconds. A play starts the motor's own ramp meanwhile, so the
        /// disc keeps turning; a hand stops it dead.
        public var coast: Double {
            switch self {
            case .hand: 0
            case .timeUp: 1
            case .player, .cutOff, .notWanted: 0.35
            }
        }

        /// Seconds the sound takes to fade out, 0 = cut.
        public var fade: Double {
            switch self {
            case .cutOff: 0
            case .player, .hand: 0.03
            case .timeUp: 2
            case .notWanted: 0.3
            }
        }
    }

    public static func isTimeUp(started: Double, now: Double) -> Bool { now - started >= limit }

    /// The speed the record had when the music ended, as a multiple of 33 1/3 rpm; 1 when it cannot be told.
    public static func rate(platter: Double) -> Double {
        platter.isFinite && platter >= 0.4 && platter <= 2.1 ? platter : 1
    }

    /// One turn = one "tup": 1.8 s at 33 1/3 rpm.
    public static func turnSeconds(rate: Double) -> Double {
        PlatterMath.secondsPerTurn(rpm: PlatterMath.rpm33) / rate
    }
}
