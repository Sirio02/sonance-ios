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
            WHERE l.album_id = ? AND l.release_group_mbid IS al.mbid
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

    /// Stores a found edition, replacing the previous answer, in one transaction. An album without a release group
    /// takes `releaseGroupMBID` (the lookup proved it on an owned track). False, and nothing written, when the album
    /// is gone or got another release group while the lookup ran.
    @discardableResult
    public func storeTracklist(albumID: Int64, releaseGroupMBID: String, edition: CatalogEdition) throws -> Bool {
        return try connection.transaction { () throws -> Bool in
            _ = try self.run(
                "UPDATE album SET mbid = ? WHERE id = ? AND mbid IS NULL", [.text(releaseGroupMBID), .integer(albumID)])
            guard try self.writeTracklistHead(
                albumID: albumID, releaseGroupMBID: releaseGroupMBID, releaseMBID: edition.releaseID)
            else { return false }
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
    public func storeTracklistMiss(albumID: Int64, releaseGroupMBID: String?) throws -> Bool {
        return try connection.transaction { () throws -> Bool in
            let kept: Int = try self.run(
                """
                UPDATE album_tracklist SET fetched_at = ? WHERE album_id = ? AND release_mbid IS NOT NULL
                  AND release_group_mbid IS ? AND EXISTS (SELECT 1 FROM album WHERE id = ? AND mbid IS ?)
                """,
                [
                    .integer(self.clock()), .integer(albumID), .optionalText(releaseGroupMBID), .integer(albumID),
                    .optionalText(releaseGroupMBID),
                ]
            )
            if kept > 0 { return true }
            return try self.writeTracklistHead(albumID: albumID, releaseGroupMBID: releaseGroupMBID, releaseMBID: nil)
        }
    }

    /// Replaces the head row (and so drops the old tracks) when the album still has this release group.
    private func writeTracklistHead(albumID: Int64, releaseGroupMBID: String?, releaseMBID: String?) throws -> Bool {
        let current: [Int64] = try query(
            "SELECT id FROM album WHERE id = ? AND mbid IS ?", [.integer(albumID), .optionalText(releaseGroupMBID)]
        ) { (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0) }
        if current.isEmpty { return false }
        _ = try run("DELETE FROM album_tracklist WHERE album_id = ?", [.integer(albumID)])
        _ = try run(
            "INSERT INTO album_tracklist (album_id, release_group_mbid, release_mbid, fetched_at) VALUES (?, ?, ?, ?)",
            [.integer(albumID), .optionalText(releaseGroupMBID), .optionalText(releaseMBID), .integer(clock())]
        )
        return true
    }
}

extension OwnedTrack {
    public init(_ record: TrackRecord) {
        self.init(
            id: record.id, title: record.title, version: record.version, durationMs: record.durationMs,
            disc: record.discNumber, number: record.trackNumber, recordingID: record.recordingMBID)
    }
}
