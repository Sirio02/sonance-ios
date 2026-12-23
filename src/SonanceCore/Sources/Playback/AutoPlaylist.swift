// The automatic playlists (SPEC 10, ADR 0048 #5): pure rules over the track facts and the listening events. Nothing
// is stored: the same facts and events always give the same lists.

/// What the rules need to know about a track.
public struct TrackFacts: Sendable, Equatable {
    public let trackID: Int64
    /// The main artist (the credit at the lowest position); nil for a track without artists.
    public let artistID: Int64?
    /// Import time, milliseconds since 1970 like every time here.
    public let addedAt: Int64
    /// 1 liked, 0 no opinion, -1 disliked.
    public let rating: Int
    /// Time of the last rating change; nil when there was none.
    public let ratedAt: Int64?

    public init(trackID: Int64, artistID: Int64?, addedAt: Int64, rating: Int, ratedAt: Int64?) {
        self.trackID = trackID
        self.artistID = artistID
        self.addedAt = addedAt
        self.rating = rating
        self.ratedAt = ratedAt
    }
}

/// A listen or a skip (ADR 0048 #1 and #2).
public struct PlayEvent: Sendable, Equatable {
    public let trackID: Int64
    public let startedAt: Int64
    /// False: a skip.
    public let isListen: Bool

    public init(trackID: Int64, startedAt: Int64, isListen: Bool) {
        self.trackID = trackID
        self.startedAt = startedAt
        self.isListen = isListen
    }
}

public enum AutoPlaylist: String, CaseIterable, Sendable, Codable {
    case recentlyPlayed
    case mostPlayed
    case favorites
    case thisYear
    case favoriteArtists
    case recentlyAdded
    case neverPlayed
}

public enum AutoPlaylistRules {
    /// A listen or a skip weighs half after 90 days.
    static let halfLifeMs: Double = 90 * 86_400_000
    /// How many artists `favoriteArtists` takes its tracks from.
    static let artistCount: Int = 5

    /// A track with its listens in the period the list looks at.
    private struct Row {
        let track: TrackFacts
        var listens: Int = 0
        var lastListen: Int64 = Int64.min
    }

    private struct ArtistScore {
        let artistID: Int64
        let score: Double
    }

    static func limit(_ playlist: AutoPlaylist) -> Int {
        switch playlist {
        case .favorites: return 500
        case .neverPlayed: return 100
        case .recentlyPlayed, .mostPlayed, .thisYear, .favoriteArtists, .recentlyAdded: return 50
        }
    }

    /// The tracks of a playlist in order. `yearStart` is 1 January in the user's time zone. Events of tracks that are
    /// not in `tracks` are ignored.
    public static func trackIDs(
        _ playlist: AutoPlaylist, tracks: [TrackFacts], events: [PlayEvent], now: Int64, yearStart: Int64
    ) -> [Int64] {
        let since: Int64 = playlist == .thisYear ? yearStart : Int64.min
        let rows: [Row] = tally(tracks, events, since: since)
        let ordered: [Row]
        switch playlist {
        case .recentlyPlayed:
            let played: [Row] = rows.filter { (row: Row) -> Bool in row.listens > 0 }
            ordered = newestFirst(played, by: { (row: Row) -> Int64 in row.lastListen })
        case .mostPlayed, .thisYear:
            let played: [Row] = rows.filter { (row: Row) -> Bool in row.listens > 0 }
            let sorted: [Row] = played.sorted { (a: Row, b: Row) -> Bool in moreListened(a, b) }
            ordered = dislikedLast(sorted)
        case .favorites:
            let liked: [Row] = rows.filter { (row: Row) -> Bool in row.track.rating > 0 }
            ordered = newestFirst(liked, by: { (row: Row) -> Int64 in row.track.ratedAt ?? Int64.min })
        case .favoriteArtists:
            ordered = dislikedLast(ofBestArtists(rows, events: events, now: now))
        case .recentlyAdded:
            ordered = newestFirst(rows, by: { (row: Row) -> Int64 in row.track.addedAt })
        case .neverPlayed:
            let unheard: [Row] = rows.filter { (row: Row) -> Bool in row.listens == 0 }
            let sorted: [Row] = newestFirst(unheard, by: { (row: Row) -> Int64 in row.track.addedAt })
            ordered = dislikedLast(sorted)
        }
        return ordered.prefix(limit(playlist)).map { (row: Row) -> Int64 in row.track.trackID }
    }

    // MARK: - Steps

    /// One row per track with its listens at or after `since`. A track listed twice counts once.
    private static func tally(_ tracks: [TrackFacts], _ events: [PlayEvent], since: Int64) -> [Row] {
        var rows: [Row] = []
        rows.reserveCapacity(tracks.count)
        var places: [Int64: Int] = [:]
        for track: TrackFacts in tracks where places[track.trackID] == nil {
            places[track.trackID] = rows.count
            rows.append(Row(track: track))
        }
        for event: PlayEvent in events where event.isListen && event.startedAt >= since {
            guard let place: Int = places[event.trackID] else { continue }
            rows[place].listens += 1
            rows[place].lastListen = max(rows[place].lastListen, event.startedAt)
        }
        return rows
    }

    private static func newestFirst(_ rows: [Row], by time: (Row) -> Int64) -> [Row] {
        return rows.sorted { (a: Row, b: Row) -> Bool in
            let timeA: Int64 = time(a)
            let timeB: Int64 = time(b)
            if timeA != timeB { return timeA > timeB }
            return a.track.trackID > b.track.trackID
        }
    }

    private static func moreListened(_ a: Row, _ b: Row) -> Bool {
        if a.listens != b.listens { return a.listens > b.listens }
        if a.lastListen != b.lastListen { return a.lastListen > b.lastListen }
        return a.track.trackID < b.track.trackID
    }

    /// The same order with the disliked tracks after all the others.
    private static func dislikedLast(_ rows: [Row]) -> [Row] {
        let others: [Row] = rows.filter { (row: Row) -> Bool in row.track.rating >= 0 }
        let disliked: [Row] = rows.filter { (row: Row) -> Bool in row.track.rating < 0 }
        return others + disliked
    }

    /// The tracks of the best artists: best artist first, and the most listened tracks first within an artist.
    private static func ofBestArtists(_ rows: [Row], events: [PlayEvent], now: Int64) -> [Row] {
        var scores: [Int64: Double] = [:]
        var artistOfTrack: [Int64: Int64] = [:]
        for row: Row in rows {
            guard let artist: Int64 = row.track.artistID else { continue }
            artistOfTrack[row.track.trackID] = artist
            if row.track.rating > 0 {
                scores[artist, default: 0] += 2
            } else if row.track.rating < 0 {
                scores[artist, default: 0] -= 2
            }
        }
        for event: PlayEvent in events {
            guard let artist: Int64 = artistOfTrack[event.trackID] else { continue }
            // As Double, so that no pair of times overflows. A time in the future (the clock was moved) counts whole.
            let age: Double = max(0, Double(now) - Double(event.startedAt))
            let weight: Double = event.isListen ? 1 : -0.5
            scores[artist, default: 0] += weight * CoreMath.power(0.5, age / halfLifeMs)
        }
        var best: [ArtistScore] = []
        for (artist, score) in scores where score > 0 {
            best.append(ArtistScore(artistID: artist, score: score))
        }
        best.sort { (a: ArtistScore, b: ArtistScore) -> Bool in
            if a.score != b.score { return a.score > b.score }
            return a.artistID < b.artistID
        }
        var result: [Row] = []
        for artist: ArtistScore in best.prefix(artistCount) {
            let own: [Row] = rows.filter { (row: Row) -> Bool in row.track.artistID == artist.artistID }
            result += own.sorted { (a: Row, b: Row) -> Bool in moreListened(a, b) }
        }
        return result
    }
}
