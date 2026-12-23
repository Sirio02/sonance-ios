import Foundation
import SonanceCore

/// What the list of the automatic playlists shows of one of them.
public struct AutoPlaylistSummary: Sendable, Equatable {
    public let playlist: AutoPlaylist
    public let trackCount: Int
    /// The first different album covers in the playlist's order, at most 4 (names inside `Covers/`).
    public let coverFiles: [String]

    public init(playlist: AutoPlaylist, trackCount: Int, coverFiles: [String]) {
        self.playlist = playlist
        self.trackCount = trackCount
        self.coverFiles = coverFiles
    }
}

extension LibraryStore {
    // MARK: - Listening events (slice 7.0, ADR 0048)

    /// Covers in a collage.
    static let collageSize: Int = 4

    /// Stores a listen or a skip and returns its ID, for `updatePlay`. Throws `LibraryError.notFound` when there is no
    /// such track (it was deleted while it played).
    public func recordPlay(trackID: Int64, startedAt: Int64, heardMs: Int64, isListen: Bool) throws -> Int64 {
        let added: Int = try run(
            """
            INSERT INTO play_event (track_id, started_at, heard_ms, is_listen)
            SELECT id, ?, ?, ? FROM track WHERE id = ?
            """,
            [.integer(startedAt), .integer(max(0, heardMs)), .integer(isListen ? 1 : 0), .integer(trackID)]
        )
        if added == 0 { throw LibraryError.notFound }
        return connection.lastInsertRowID
    }

    /// The time heard so far; a lower value than the stored one changes nothing, and so does an unknown event.
    public func updatePlay(id: Int64, heardMs: Int64) throws {
        _ = try run(
            "UPDATE play_event SET heard_ms = max(heard_ms, ?) WHERE id = ?", [.integer(heardMs), .integer(id)])
    }

    public func playEventCounts() throws -> (listens: Int, skips: Int) {
        let rows: [(listens: Int, skips: Int)] = try query(
            "SELECT COALESCE(sum(is_listen), 0), COALESCE(sum(1 - is_listen), 0) FROM play_event"
        ) { (row: SQLiteStatement) -> (listens: Int, skips: Int) in
            var reader: RowReader = RowReader(statement: row)
            let listens: Int = Int(clamping: reader.integer())
            let skips: Int = Int(clamping: reader.integer())
            return (listens: listens, skips: skips)
        }
        return rows.first ?? (listens: 0, skips: 0)
    }

    /// The listens of one track, skips left out; 0 for an unknown track.
    public func listenCount(trackID: Int64) throws -> Int {
        let rows: [Int] = try query(
            "SELECT count(*) FROM play_event WHERE track_id = ? AND is_listen = 1", [.integer(trackID)]
        ) { (row: SQLiteStatement) -> Int in
            var reader: RowReader = RowReader(statement: row)
            return Int(clamping: reader.integer())
        }
        return rows.first ?? 0
    }

    // MARK: - Automatic playlists (slice 7.1, ADR 0048 #5)

    /// The tracks of an automatic playlist as it is now. `yearStart` is 1 January in the user's time zone.
    public func autoPlaylistTracks(_ playlist: AutoPlaylist, now: Int64, yearStart: Int64) throws -> [TrackRecord] {
        let ids: [Int64] = AutoPlaylistRules.trackIDs(
            playlist, tracks: try trackFacts(), events: try playEvents(), now: now, yearStart: yearStart)
        return try tracks(ids: ids)
    }

    /// Every automatic playlist, in the order of the cases, empty ones included.
    public func autoPlaylistSummaries(now: Int64, yearStart: Int64) throws -> [AutoPlaylistSummary] {
        let facts: [TrackFacts] = try trackFacts()
        let events: [PlayEvent] = try playEvents()
        let covers: [Int64: String] = try coverFilesByTrack()
        var result: [AutoPlaylistSummary] = []
        for playlist: AutoPlaylist in AutoPlaylist.allCases {
            let ids: [Int64] = AutoPlaylistRules.trackIDs(
                playlist, tracks: facts, events: events, now: now, yearStart: yearStart)
            var files: [String] = []
            for id: Int64 in ids {
                if files.count == LibraryStore.collageSize { break }
                guard let file: String = covers[id], !files.contains(file) else { continue }
                files.append(file)
            }
            result.append(AutoPlaylistSummary(playlist: playlist, trackCount: ids.count, coverFiles: files))
        }
        return result
    }

    private func trackFacts() throws -> [TrackFacts] {
        return try query(
            """
            SELECT t.id,
                   (SELECT ta.artist_id FROM track_artist ta WHERE ta.track_id = t.id ORDER BY ta.position LIMIT 1),
                   t.added_at, t.rating, t.rated_at
            FROM track t
            """
        ) { (row: SQLiteStatement) -> TrackFacts in
            var reader: RowReader = RowReader(statement: row)
            let id: Int64 = reader.integer()
            let artistID: Int64? = reader.optionalInteger()
            let addedAt: Int64 = reader.integer()
            let rating: Int = Int(clamping: reader.integer())
            let ratedAt: Int64? = reader.optionalInteger()
            return TrackFacts(trackID: id, artistID: artistID, addedAt: addedAt, rating: rating, ratedAt: ratedAt)
        }
    }

    /// In a fixed order: the artist scores add up fractions, and their last digits depend on it.
    private func playEvents() throws -> [PlayEvent] {
        return try query("SELECT track_id, started_at, is_listen FROM play_event ORDER BY id") {
            (row: SQLiteStatement) -> PlayEvent in
            var reader: RowReader = RowReader(statement: row)
            let trackID: Int64 = reader.integer()
            let startedAt: Int64 = reader.integer()
            let isListen: Bool = reader.integer() != 0
            return PlayEvent(trackID: trackID, startedAt: startedAt, isListen: isListen)
        }
    }

    private func coverFilesByTrack() throws -> [Int64: String] {
        let rows: [(Int64, String)] = try query(
            "SELECT t.id, al.cover_file FROM track t JOIN album al ON al.id = t.album_id WHERE al.cover_file IS NOT NULL"
        ) { (row: SQLiteStatement) -> (Int64, String) in
            var reader: RowReader = RowReader(statement: row)
            let id: Int64 = reader.integer()
            let file: String = reader.text()
            return (id, file)
        }
        var result: [Int64: String] = [:]
        for entry: (Int64, String) in rows { result[entry.0] = entry.1 }
        return result
    }
}
