// When a track's lyrics are looked for, and where the music is as the ear hears it (slice 6.3, 6.4, ADR 0046). Pure.

/// The last answer about a track's lyrics. The raw values are stored (`track_lyrics.kind`): never renumber.
public enum LyricsKind: Int, Sendable, Equatable {
    case missing = 0
    case plain = 1
    case synced = 2
    case instrumental = 3
    /// The user took a wrong text away: not looked for again unless they ask.
    case removed = 4

    /// There are words to show.
    public var hasText: Bool { return self == .plain || self == .synced }

    /// How much there is to lose: a new answer never replaces a better one.
    public var worth: Int {
        switch self {
        case .synced: return 2
        case .plain: return 1
        case .missing, .instrumental, .removed: return 0
        }
    }
}

public enum LyricsRules {
    static let dayMs: Int64 = 86_400_000
    /// LRCLIB grows by the day: a miss is worth another try after two weeks.
    static let missLifetimeMs: Int64 = 14 * dayMs
    /// Untimed words may get their times later.
    static let plainLifetimeMs: Int64 = 30 * dayMs
    /// The user's correction, either way.
    public static let maxOffsetMs: Int = 10_000

    /// - Parameters:
    ///   - kind: nil when nothing was ever asked.
    ///   - askedAt: when the question was asked, ms.
    ///   - trackChangedAt: when title, artist or album of the track last changed: a miss under another name is void.
    public static func needsLookup(kind: LyricsKind?, askedAt: Int64?, trackChangedAt: Int64, now: Int64) -> Bool {
        guard let kind: LyricsKind = kind, let askedAt: Int64 = askedAt else { return true }
        switch kind {
        case .synced, .removed: return false
        case .plain: return now - askedAt >= plainLifetimeMs || askedAt > now + dayMs
        case .missing, .instrumental:
            // A clock set back must not freeze the answer for good.
            return trackChangedAt >= askedAt || now - askedAt >= missLifetimeMs || askedAt > now + dayMs
        }
    }

    public static func clampedOffset(_ milliseconds: Int) -> Int {
        return min(max(milliseconds, -maxOffsetMs), maxOffsetMs)
    }
}

/// The position the listener hears now: what the platter published, carried on with its rate, minus the time the sound
/// takes to come out (a Bluetooth headset can hold it for 200 ms). A record at rest has nothing on the way.
public enum HeardPosition {
    /// - Parameters:
    ///   - seconds: playhead at `hostTime`, in seconds of the track.
    ///   - rate: seconds of audio per second.
    public static func seconds(
        _ seconds: Double, rate: Double, hostTime: Double, now: Double, outputLatency: Double
    ) -> Double {
        // A stopped engine leaves a stale host time: the text must not run away.
        let elapsed: Double = min(max(now - hostTime, 0), 0.25)
        let latency: Double = outputLatency.isFinite ? min(max(outputLatency, 0), 2) : 0
        let heard: Double = seconds + rate * (elapsed - latency)
        return heard.isFinite ? max(heard, 0) : 0
    }
}
