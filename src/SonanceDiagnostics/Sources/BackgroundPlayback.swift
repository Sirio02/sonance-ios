import Foundation

/// Longest stretch of uninterrupted playback with the app in the background (SPEC 19 #3: 60 minutes with the screen
/// locked). Pure: the app feeds it every change and a heartbeat, so a run that ends with iOS killing the app still
/// counts up to the last heartbeat.
public struct BackgroundPlayback: Sendable, Equatable, Codable {
    /// The longest run, seconds, and when it ended (or was last seen running).
    public private(set) var longest: Double = 0
    public private(set) var longestEnd: Date?
    /// Starved frames counted during that run.
    public private(set) var longestStarved: UInt64 = 0

    private var startedAt: Date?
    private var starvedAtStart: UInt64 = 0

    /// Only the record survives a relaunch: a run in progress ended with the process.
    private enum CodingKeys: String, CodingKey {
        case longest
        case longestEnd
        case longestStarved
    }

    /// SPEC 19 #3.
    public static let target: Double = 3_600

    public init() {}

    /// The state at `now`: called at every play, pause, background, foreground and heartbeat. `starved` is the
    /// engine's running count. Returns whether the record changed (to be stored).
    @discardableResult
    public mutating func update(playing: Bool, inBackground: Bool, starved: UInt64, now: Date) -> Bool {
        let active: Bool = playing && inBackground
        guard let start: Date = startedAt else {
            if active {
                startedAt = now
                starvedAtStart = starved
            }
            return false
        }
        let seconds: Double = now.timeIntervalSince(start)
        if !active { startedAt = nil }
        guard seconds > longest else { return false }
        longest = seconds
        longestEnd = now
        // A counter reset during the run: what is left is all that is known.
        longestStarved = starved >= starvedAtStart ? starved - starvedAtStart : starved
        return true
    }

    /// One report line.
    public var summary: String {
        guard longest > 0 else { return "audio continuo in background: mai misurato" }
        let minutes: Int = Int(longest / 60)
        let verdict: String = longest >= Self.target && longestStarved == 0 ? "60 min ok" : "sotto i 60 min"
        let outcome: String = longest >= Self.target && longestStarved > 0 ? "con frame affamati" : verdict
        return "audio continuo in background: \(minutes) min (\(outcome)) · frame affamati \(longestStarved)"
    }
}
