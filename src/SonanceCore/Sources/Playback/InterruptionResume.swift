// The end of an interruption (a call, Siri, another app): does the music start again by itself? A pure value type, tested
// on Linux. `PlaybackEngine` owns the session, its notifications and the waiting; this decides.

public struct InterruptionResume: Sendable, Equatable {
    /// Where the sound goes, as far as this decision needs it.
    public enum Output: Sendable, Equatable {
        /// The phone's own speaker or receiver: everybody around hears it.
        case builtIn
        /// Headphones, wireless or not, a car, AirPlay.
        case external
        case unknown
    }

    public enum Answer: Sendable, Equatable {
        case resume
        case stay
        /// Ask `recheck` again in `recheckInterval`.
        case recheck
    }

    /// A headset that was in the call takes a moment to come back to music, and the route shows the phone meanwhile.
    public static let recheckInterval: Duration = .milliseconds(250)
    /// Still the phone after this long: the headphones came off.
    public static let recheckWindow: Duration = .seconds(2)
    /// An answer later than this comes from an app that was suspended meanwhile: music out of nowhere, so none.
    public static let recheckExpiry: Duration = .seconds(3)

    /// The music was playing when the interruption began, and nothing has settled the matter since.
    public private(set) var isPending: Bool = false
    /// The interruption has ended and the output is being watched.
    public private(set) var isRechecking: Bool = false
    private var outputBefore: Output = .unknown

    public init() {}

    public mutating func began(wasPlaying: Bool, output: Output) {
        if isRechecking {
            // The system had just agreed to the music, and only the look at the output was left: this interruption comes on
            // top of that one. The music is paused by now, but it was playing, on the output remembered then.
            isRechecking = false
            return
        }
        isPending = wasPlaying
        outputBefore = output
    }

    /// The user paused or started the music: that stands, whatever the interruption does next.
    public mutating func userDecided() {
        settle()
    }

    /// Never aloud on the phone when it was not aloud before: the headphones may have come off during the call. The route
    /// alone tells: a headset that changes profile for the call, or back, may be reported as gone.
    public mutating func ended(shouldResume: Bool, output: Output) -> Answer {
        guard isPending, shouldResume else {
            settle()
            return .stay
        }
        if outputBefore == .external && output == .builtIn {
            isRechecking = true
            return .recheck
        }
        settle()
        return .resume
    }

    /// `elapsed`: since the interruption ended. Only headphones that are really there resume: here the phone's own output
    /// has just been seen, so an unknown one is no longer a reason to play.
    public mutating func recheck(output: Output, elapsed: Duration) -> Answer {
        guard isRechecking else { return .stay }
        if output == .external && elapsed <= Self.recheckExpiry {
            settle()
            return .resume
        }
        guard elapsed < Self.recheckWindow else {
            settle()
            return .stay
        }
        return .recheck
    }

    private mutating func settle() {
        isPending = false
        isRechecking = false
    }
}
