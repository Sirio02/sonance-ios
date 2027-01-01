import Foundation
import SonanceCore

/// A track with what was heard of it in a period (ADR 0049).
public struct TrackPlays: Sendable, Equatable {
    public let track: TrackRecord
    public let listens: Int
    /// Skips included: that time was heard too.
    public let heardMs: Int64

    public init(track: TrackRecord, listens: Int, heardMs: Int64) {
        self.track = track
        self.listens = listens
        self.heardMs = heardMs
    }
}

/// An artist with the listens of every track they perform on, as main artist or guest (not as producer, ADR 0066 #5).
public struct ArtistPlays: Sendable, Equatable {
    public let artistID: Int64
    public let name: String
    public let listens: Int
    public let heardMs: Int64

    public init(artistID: Int64, name: String, listens: Int, heardMs: Int64) {
        self.artistID = artistID
        self.name = name
        self.listens = listens
        self.heardMs = heardMs
    }
}

public struct AlbumPlays: Sendable, Equatable {
    public let albumID: Int64
    public let title: String
    /// The album artist; nil for an album without one.
    public let artistName: String?
    /// File name in Library/Covers.
    public let coverFile: String?
    public let palette: PressingPalette?
    public let listens: Int
    public let heardMs: Int64

    public init(
        albumID: Int64, title: String, artistName: String?, coverFile: String?, palette: PressingPalette?, listens: Int,
        heardMs: Int64
    ) {
        self.albumID = albumID
        self.title = title
        self.artistName = artistName
        self.coverFile = coverFile
        self.palette = palette
        self.listens = listens
        self.heardMs = heardMs
    }
}

/// What was heard in a period.
public struct ListeningStats: Sendable, Equatable {
    public let listens: Int
    public let skips: Int
    /// Listens and skips.
    public let heardMs: Int64
    /// Different tracks with at least one listen: a track that was only skipped is not one of them.
    public let distinctTracks: Int
    /// The rankings: most listens first, then the longest time heard, then the lower ID. Without a listen, not in them.
    public let tracks: [TrackPlays]
    public let artists: [ArtistPlays]
    public let albums: [AlbumPlays]
    /// Milliseconds heard, one value per bucket asked for.
    public let series: [Int64]

    public init(
        listens: Int, skips: Int, heardMs: Int64, distinctTracks: Int, tracks: [TrackPlays], artists: [ArtistPlays],
        albums: [AlbumPlays], series: [Int64]
    ) {
        self.listens = listens
        self.skips = skips
        self.heardMs = heardMs
        self.distinctTracks = distinctTracks
        self.tracks = tracks
        self.artists = artists
        self.albums = albums
        self.series = series
    }
}

/// The first row of the statistics, before the rankings.
private struct ListeningTotals {
    var listens: Int = 0
    var skips: Int = 0
    var heardMs: Int64 = 0
    var distinctTracks: Int = 0
}

/// One line of the track ranking, before its record is read.
private struct TrackRank {
    let trackID: Int64
    let listens: Int
    let heardMs: Int64
}

extension LibraryStore {
    // MARK: - Statistics (slice 7.3, ADR 0049)

    /// Everything about the events with `from` <= `started_at` < `to`, from the events as they are now. `buckets` are
    /// ascending starts inside the period: each ends where the next begins, the last at `to`. What comes before the
    /// first one is in the totals and in no bucket. `limit` is the length of each ranking, clamped to 1...1000.
    public func listeningStats(from: Int64, to: Int64, buckets: [Int64], limit: Int = 20) throws -> ListeningStats {
        let size: Int = LibraryStore.clamp(limit, 1, 1000)
        let totals: ListeningTotals = try listeningTotals(from: from, to: to)
        let tracks: [TrackPlays] = try trackRanking(from: from, to: to, limit: size)
        let artists: [ArtistPlays] = try artistRanking(from: from, to: to, limit: size)
        let albums: [AlbumPlays] = try albumRanking(from: from, to: to, limit: size)
        var series: [Int64] = []
        series.reserveCapacity(buckets.count)
        for index: Int in buckets.indices {
            let next: Int64 = index + 1 < buckets.count ? buckets[index + 1] : to
            let heard: Int64 = try heardMilliseconds(from: max(buckets[index], from), to: min(next, to))
            series.append(heard)
        }
        return ListeningStats(
            listens: totals.listens, skips: totals.skips, heardMs: totals.heardMs,
            distinctTracks: totals.distinctTracks, tracks: tracks, artists: artists, albums: albums, series: series)
    }

    /// The start of the oldest event still stored, nil without any.
    public func firstPlayAt() throws -> Int64? {
        let found: [Int64] = try query("SELECT started_at FROM play_event ORDER BY started_at LIMIT 1") {
            (row: SQLiteStatement) -> Int64 in
            return row.columnInt64(at: 0)
        }
        return found.first
    }

    // MARK: - Steps

    private func listeningTotals(from: Int64, to: Int64) throws -> ListeningTotals {
        let rows: [ListeningTotals] = try query(
            """
            SELECT COALESCE(sum(is_listen), 0), COALESCE(sum(1 - is_listen), 0), COALESCE(sum(heard_ms), 0),
                   count(DISTINCT CASE WHEN is_listen = 1 THEN track_id END)
            FROM play_event WHERE started_at >= ? AND started_at < ?
            """,
            [.integer(from), .integer(to)]
        ) { (row: SQLiteStatement) -> ListeningTotals in
            var reader: RowReader = RowReader(statement: row)
            let listens: Int = Int(clamping: reader.integer())
            let skips: Int = Int(clamping: reader.integer())
            let heardMs: Int64 = reader.integer()
            let distinctTracks: Int = Int(clamping: reader.integer())
            return ListeningTotals(listens: listens, skips: skips, heardMs: heardMs, distinctTracks: distinctTracks)
        }
        return rows.first ?? ListeningTotals()
    }

    /// One bucket. `play_event_by_start` finds its events, so all the buckets together read each event once.
    private func heardMilliseconds(from: Int64, to: Int64) throws -> Int64 {
        let rows: [Int64] = try query(
            "SELECT COALESCE(sum(heard_ms), 0) FROM play_event WHERE started_at >= ? AND started_at < ?",
            [.integer(from), .integer(to)]
        ) { (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0) }
        return rows.first ?? 0
    }

    private func trackRanking(from: Int64, to: Int64, limit: Int) throws -> [TrackPlays] {
        let ranks: [TrackRank] = try query(
            """
            SELECT track_id, sum(is_listen), sum(heard_ms)
            FROM play_event WHERE started_at >= ? AND started_at < ?
            GROUP BY track_id HAVING sum(is_listen) > 0
            ORDER BY sum(is_listen) DESC, sum(heard_ms) DESC, track_id LIMIT ?
            """,
            [.integer(from), .integer(to), .integer(Int64(limit))]
        ) { (row: SQLiteStatement) -> TrackRank in
            var reader: RowReader = RowReader(statement: row)
            let trackID: Int64 = reader.integer()
            let listens: Int = Int(clamping: reader.integer())
            let heardMs: Int64 = reader.integer()
            return TrackRank(trackID: trackID, listens: listens, heardMs: heardMs)
        }
        let records: [TrackRecord] = try tracks(ids: ranks.map { (rank: TrackRank) -> Int64 in rank.trackID })
        var byID: [Int64: TrackRecord] = [:]
        for record: TrackRecord in records { byID[record.id] = record }
        return ranks.compactMap { (rank: TrackRank) -> TrackPlays? in
            guard let record: TrackRecord = byID[rank.trackID] else { return nil }
            return TrackPlays(track: record, listens: rank.listens, heardMs: rank.heardMs)
        }
    }

    /// The events are first added up per track, so that the credits are read once per track and not once per event.
    /// Of two credits of the same artist on a track only the first counts; a producer is no performer.
    private func artistRanking(from: Int64, to: Int64, limit: Int) throws -> [ArtistPlays] {
        return try query(
            """
            WITH played AS (
                SELECT track_id, sum(is_listen) AS listens, sum(heard_ms) AS heard
                FROM play_event WHERE started_at >= ? AND started_at < ? GROUP BY track_id
            ), ranked AS (
                SELECT c.artist_id AS artist_id, sum(p.listens) AS listens, sum(p.heard) AS heard
                FROM played p JOIN track_artist c ON c.track_id = p.track_id
                WHERE c.role <> 'producer'
                  AND NOT EXISTS (SELECT 1 FROM track_artist b
                                  WHERE b.track_id = c.track_id AND b.artist_id = c.artist_id
                                    AND b.role <> 'producer' AND b.position < c.position)
                GROUP BY c.artist_id HAVING sum(p.listens) > 0
                ORDER BY sum(p.listens) DESC, sum(p.heard) DESC, c.artist_id LIMIT ?
            )
            SELECT r.artist_id, a.name, r.listens, r.heard
            FROM ranked r JOIN artist a ON a.id = r.artist_id
            ORDER BY r.listens DESC, r.heard DESC, r.artist_id
            """,
            [.integer(from), .integer(to), .integer(Int64(limit))]
        ) { (row: SQLiteStatement) -> ArtistPlays in
            var reader: RowReader = RowReader(statement: row)
            let artistID: Int64 = reader.integer()
            let name: String = reader.text()
            let listens: Int = Int(clamping: reader.integer())
            let heardMs: Int64 = reader.integer()
            return ArtistPlays(artistID: artistID, name: name, listens: listens, heardMs: heardMs)
        }
    }

    /// Titles, covers and palettes are read for the ranked albums only.
    private func albumRanking(from: Int64, to: Int64, limit: Int) throws -> [AlbumPlays] {
        return try query(
            """
            WITH played AS (
                SELECT track_id, sum(is_listen) AS listens, sum(heard_ms) AS heard
                FROM play_event WHERE started_at >= ? AND started_at < ? GROUP BY track_id
            ), ranked AS (
                SELECT t.album_id AS album_id, sum(p.listens) AS listens, sum(p.heard) AS heard
                FROM played p JOIN track t ON t.id = p.track_id
                WHERE t.album_id IS NOT NULL
                GROUP BY t.album_id HAVING sum(p.listens) > 0
                ORDER BY sum(p.listens) DESC, sum(p.heard) DESC, t.album_id LIMIT ?
            )
            SELECT r.album_id, al.title, ar.name, al.cover_file, al.palette, r.listens, r.heard
            FROM ranked r JOIN album al ON al.id = r.album_id LEFT JOIN artist ar ON ar.id = al.album_artist_id
            ORDER BY r.listens DESC, r.heard DESC, r.album_id
            """,
            [.integer(from), .integer(to), .integer(Int64(limit))]
        ) { (row: SQLiteStatement) -> AlbumPlays in
            var reader: RowReader = RowReader(statement: row)
            let albumID: Int64 = reader.integer()
            let title: String = reader.text()
            let artistName: String? = reader.optionalText()
            let coverFile: String? = reader.optionalText()
            let paletteText: String? = reader.optionalText()
            let listens: Int = Int(clamping: reader.integer())
            let heardMs: Int64 = reader.integer()
            var palette: PressingPalette? = nil
            if let text: String = paletteText { palette = PaletteCodec.decode(text) }
            return AlbumPlays(
                albumID: albumID, title: title, artistName: artistName, coverFile: coverFile, palette: palette,
                listens: listens, heardMs: heardMs)
        }
    }
}
