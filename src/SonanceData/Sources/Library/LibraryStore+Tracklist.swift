import Foundation
import SonanceCore

/// The stored catalog answer for an album (`album_tracklist`).
public struct AlbumTracklistRecord: Sendable, Equatable {
    /// The chosen edition; nil when the catalog had nothing usable.
    public let releaseMBID: String?
    /// The edition's tracks in order, empty for a miss.
    public let tracks: [CatalogTrack]
    public let fetchedAt: Int64

    public init(releaseMBID: String?, tracks: [CatalogTrack], fetchedAt: Int64) {
        self.releaseMBID = releaseMBID
        self.tracks = tracks
        self.fetchedAt = fetchedAt
    }
}

extension LibraryStore {
    // MARK: - Album tracklists (slice 6.1, ADR 0045)

    /// Tracks kept per album: a bound against an odd answer (the largest box sets hold a few hundred).
    static let maxCatalogTracks: Int = 1000

    /// The stored answer of an album; nil when there is none, or when it was for another release group than the one
    /// the album has now.
    public func albumTracklist(albumID: Int64) throws -> AlbumTracklistRecord? {
        let heads: [(release: String?, fetchedAt: Int64)] = try query(
            """
            SELECT l.release_mbid, l.fetched_at FROM album_tracklist l JOIN album al ON al.id = l.album_id
            WHERE l.album_id = ? AND (al.mbid IS NULL OR al.mbid = l.release_group_mbid)
            """,
            [.integer(albumID)]
        ) { (row: SQLiteStatement) -> (release: String?, fetchedAt: Int64) in
            var reader: RowReader = RowReader(statement: row)
            let release: String? = reader.optionalText()
            return (release: release, fetchedAt: reader.integer())
        }
        guard let head: (release: String?, fetchedAt: Int64) = heads.first else { return nil }
        let tracks: [CatalogTrack] = try query(
            """
            SELECT disc_no, track_no, title, artist, length_ms, recording_mbid FROM album_catalog_track
            WHERE album_id = ? ORDER BY position
            """,
            [.integer(albumID)]
        ) { (row: SQLiteStatement) -> CatalogTrack in
            var reader: RowReader = RowReader(statement: row)
            let disc: Int = Int(clamping: reader.integer())
            let number: Int = Int(clamping: reader.integer())
            let title: String = reader.text()
            let artist: String? = reader.optionalText()
            let lengthMs: Int? = reader.optionalInt()
            let recording: String? = reader.optionalText()
            return CatalogTrack(
                disc: disc, number: number, title: title, artist: artist, lengthMs: lengthMs, recordingID: recording)
        }
        return AlbumTracklistRecord(releaseMBID: head.release, tracks: tracks, fetchedAt: head.fetchedAt)
    }

    /// Stores a found edition, replacing the previous answer, in one transaction. `askedAt` is when the owned tracks
    /// were read for the lookup. The album itself is not touched. False, and nothing written, when the album is gone
    /// or got another release group while the lookup ran.
    @discardableResult
    public func storeTracklist(
        albumID: Int64, releaseGroupMBID: String, edition: CatalogEdition, askedAt: Int64
    ) throws -> Bool {
        return try connection.transaction { () throws -> Bool in
            let current: [Int64] = try self.query(
                "SELECT id FROM album WHERE id = ? AND (mbid IS NULL OR mbid = ?)",
                [.integer(albumID), .text(releaseGroupMBID)]
            ) { (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0) }
            if current.isEmpty { return false }
            try self.replaceTracklistHead(
                albumID: albumID, releaseGroupMBID: releaseGroupMBID, releaseMBID: edition.releaseID, askedAt: askedAt)
            for (position, track) in edition.tracks.prefix(LibraryStore.maxCatalogTracks).enumerated() {
                _ = try self.run(
                    """
                    INSERT INTO album_catalog_track
                        (album_id, position, disc_no, track_no, title, artist, length_ms, recording_mbid)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    [
                        .integer(albumID), .integer(Int64(position)), .integer(Int64(track.disc)),
                        .integer(Int64(track.number)), .text(track.title), .optionalText(track.artist),
                        .optionalInt(track.lengthMs), .optionalText(track.recordingID),
                    ]
                )
            }
            return true
        }
    }

    /// Remembers that the catalog had nothing usable for the album as it is now (`releaseGroupMBID`: the group asked
    /// for, nil when it was searched by name). A tracklist already stored is kept, with the new date: an answer that
    /// got worse must not take the page away. False when the album is gone or changed group meanwhile.
    @discardableResult
    public func storeTracklistMiss(albumID: Int64, releaseGroupMBID: String?, askedAt: Int64) throws -> Bool {
        return try connection.transaction { () throws -> Bool in
            let current: [Int64] = try self.query(
                "SELECT id FROM album WHERE id = ? AND mbid IS ?", [.integer(albumID), .optionalText(releaseGroupMBID)]
            ) { (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0) }
            if current.isEmpty { return false }
            let kept: Int = try self.run(
                """
                UPDATE album_tracklist SET fetched_at = ? WHERE album_id = ? AND release_mbid IS NOT NULL
                  AND (? IS NULL OR release_group_mbid = ?)
                """,
                [
                    .integer(askedAt), .integer(albumID), .optionalText(releaseGroupMBID), .optionalText(releaseGroupMBID),
                ]
            )
            if kept == 0 {
                try self.replaceTracklistHead(
                    albumID: albumID, releaseGroupMBID: releaseGroupMBID, releaseMBID: nil, askedAt: askedAt)
            }
            return true
        }
    }

    /// Replaces the head row, and with it the old tracks. Inside a transaction.
    private func replaceTracklistHead(
        albumID: Int64, releaseGroupMBID: String?, releaseMBID: String?, askedAt: Int64
    ) throws {
        _ = try run("DELETE FROM album_tracklist WHERE album_id = ?", [.integer(albumID)])
        _ = try run(
            "INSERT INTO album_tracklist (album_id, release_group_mbid, release_mbid, fetched_at) VALUES (?, ?, ?, ?)",
            [.integer(albumID), .optionalText(releaseGroupMBID), .optionalText(releaseMBID), .integer(askedAt)]
        )
    }
}

extension OwnedTrack {
    public init(_ record: TrackRecord) {
        self.init(
            id: record.id, title: record.title, version: record.version, durationMs: record.durationMs,
            disc: record.discNumber, number: record.trackNumber, recordingID: record.recordingMBID)
    }
}
