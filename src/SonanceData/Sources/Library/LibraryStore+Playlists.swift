import Foundation
import SonanceCore

/// A playlist of the user, with what its list shows (ADR 0048 #6 and #7).
public struct PlaylistRecord: Sendable, Equatable {
    public let id: Int64
    public let name: String
    /// The user's own picture (a name inside `Covers/`); nil: the collage.
    public let coverFile: String?
    public let trackCount: Int
    /// How long the playlist plays: the sum of `TrackRecord.playedMs`, a track of unknown length counting nothing.
    public let durationMs: Int64
    /// The first different album covers in the playlist's order, at most 4.
    public let collage: [String]
    public let createdAt: Int64
    /// The last edit: name, cover, tracks or order.
    public let updatedAt: Int64

    public init(
        id: Int64, name: String, coverFile: String?, trackCount: Int, durationMs: Int64, collage: [String],
        createdAt: Int64, updatedAt: Int64
    ) {
        self.id = id
        self.name = name
        self.coverFile = coverFile
        self.trackCount = trackCount
        self.durationMs = durationMs
        self.collage = collage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

extension LibraryStore {
    // MARK: - Reads (slice 7.2, ADR 0048 #6)

    static let maxPlaylistNameLength: Int = 100

    /// Every playlist, the last edited first.
    public func playlists() throws -> [PlaylistRecord] {
        return try playlistRows("GROUP BY p.id ORDER BY p.updated_at DESC, p.id DESC", [])
    }

    /// One playlist, nil for an unknown ID.
    public func playlist(id: Int64) throws -> PlaylistRecord? {
        return try playlistRows("WHERE p.id = ? GROUP BY p.id", [.integer(id)]).first
    }

    /// The tracks in the user's order. Throws `LibraryError.notFound` for an unknown playlist.
    public func playlistTracks(id: Int64) throws -> [TrackRecord] {
        try requirePlaylist(id)
        return try trackRows(
            """
            SELECT \(LibraryStore.trackColumns)
            FROM playlist_item i JOIN track t ON t.id = i.track_id LEFT JOIN album al ON al.id = t.album_id
            WHERE i.playlist_id = ? ORDER BY i.position, i.track_id
            """,
            [.integer(id)]
        )
    }

    /// The playlists' own pictures in use, sorted: in the backup, and never to be pruned from Library/Covers.
    public func playlistCoverFiles() throws -> [String] {
        return try query(
            "SELECT DISTINCT cover_file FROM playlist WHERE cover_file IS NOT NULL ORDER BY cover_file"
        ) { (row: SQLiteStatement) -> String in
            var reader: RowReader = RowReader(statement: row)
            return reader.text()
        }
    }

    // MARK: - Writes

    /// A new playlist with these tracks in this order. Unknown tracks and repeats are skipped: the caller's list may be
    /// older than the library. Throws `LibraryError.emptyMetadata` for a name without text.
    public func createPlaylist(name: String, trackIDs: [Int64]) throws -> PlaylistRecord {
        let clean: String = try LibraryStore.cleanPlaylistName(name)
        let now: Int64 = clock()
        let id: Int64 = try connection.transaction { () throws -> Int64 in
            let created: Int64 = try self.insertPlaylist(name: clean, coverFile: nil, now: now)
            _ = try self.appendTracks(trackIDs, to: created)
            return created
        }
        return try loadPlaylist(id)
    }

    public func renamePlaylist(id: Int64, name: String) throws {
        let clean: String = try LibraryStore.cleanPlaylistName(name)
        let changed: Int = try run(
            "UPDATE playlist SET name = ?, updated_at = ? WHERE id = ?", [.text(clean), .integer(clock()), .integer(id)])
        if changed == 0 { throw LibraryError.notFound }
    }

    /// A copy with the same tracks in the same order. `coverFile` is the copy's own picture: a file of its own, so that
    /// changing one playlist's cover never takes the other's away.
    public func duplicatePlaylist(id: Int64, name: String, coverFile: String?) throws -> PlaylistRecord {
        let clean: String = try LibraryStore.cleanPlaylistName(name)
        let now: Int64 = clock()
        let copy: Int64 = try connection.transaction { () throws -> Int64 in
            try self.requirePlaylist(id)
            let created: Int64 = try self.insertPlaylist(name: clean, coverFile: coverFile, now: now)
            _ = try self.run(
                """
                INSERT INTO playlist_item (playlist_id, track_id, position)
                SELECT ?, track_id, position FROM playlist_item WHERE playlist_id = ?
                """,
                [.integer(created), .integer(id)]
            )
            return created
        }
        return try loadPlaylist(copy)
    }

    /// Deletes the playlist, never its tracks. The picture's file is the caller's to remove.
    public func deletePlaylist(id: Int64) throws {
        let removed: Int = try run("DELETE FROM playlist WHERE id = ?", [.integer(id)])
        if removed == 0 { throw LibraryError.notFound }
    }

    /// Adds the tracks at the end and returns how many were new. Tracks already there keep their place; unknown ones are
    /// skipped. When nothing is new the playlist does not count as edited.
    public func addToPlaylist(id: Int64, trackIDs: [Int64]) throws -> Int {
        let now: Int64 = clock()
        return try connection.transaction { () throws -> Int in
            try self.requirePlaylist(id)
            let added: Int = try self.appendTracks(trackIDs, to: id)
            if added > 0 { try self.touchPlaylist(id, now: now) }
            return added
        }
    }

    /// Takes the tracks out of the playlist; the ones that are not in it are skipped.
    public func removeFromPlaylist(id: Int64, trackIDs: [Int64]) throws {
        let now: Int64 = clock()
        try connection.transaction { () throws -> Void in
            try self.requirePlaylist(id)
            var removed: Int = 0
            for trackID: Int64 in trackIDs {
                removed += try self.run(
                    "DELETE FROM playlist_item WHERE playlist_id = ? AND track_id = ?", [.integer(id), .integer(trackID)])
            }
            if removed > 0 { try self.touchPlaylist(id, now: now) }
        }
    }

    /// Puts the tracks in this order. Tracks of the playlist that are not listed follow in the order they had; listed
    /// ones that are not in it are skipped, so a track deleted during the drag does not lose the new order.
    public func reorderPlaylist(id: Int64, trackIDs: [Int64]) throws {
        let now: Int64 = clock()
        try connection.transaction { () throws -> Void in
            try self.requirePlaylist(id)
            let current: [Int64] = try self.query(
                "SELECT track_id FROM playlist_item WHERE playlist_id = ? ORDER BY position, track_id", [.integer(id)]
            ) { (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0) }
            var left: Set<Int64> = Set(current)
            var ordered: [Int64] = []
            for trackID: Int64 in trackIDs + current where left.remove(trackID) != nil {
                ordered.append(trackID)
            }
            if ordered == current { return }
            for (position, trackID) in ordered.enumerated() {
                _ = try self.run(
                    "UPDATE playlist_item SET position = ? WHERE playlist_id = ? AND track_id = ?",
                    [.integer(Int64(position)), .integer(id), .integer(trackID)])
            }
            try self.touchPlaylist(id, now: now)
        }
    }

    /// Sets the playlist's own picture, or with nil goes back to the collage.
    public func setPlaylistCover(id: Int64, fileName: String?) throws {
        let changed: Int = try run(
            "UPDATE playlist SET cover_file = ?, updated_at = ? WHERE id = ?",
            [.optionalText(fileName), .integer(clock()), .integer(id)])
        if changed == 0 { throw LibraryError.notFound }
    }

    // MARK: - Helpers

    /// One line, without spaces around it, at most 100 characters.
    private static func cleanPlaylistName(_ name: String) throws -> String {
        let line: String = String(name.map { (character: Character) -> Character in
            character.isNewline ? " " : character
        })
        let cut: String = String(
            line.trimmingCharacters(in: .whitespacesAndNewlines).prefix(LibraryStore.maxPlaylistNameLength))
        let clean: String = cut.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { throw LibraryError.emptyMetadata }
        return clean
    }

    /// The playlists a query tail selects, each with its collage. `tail` is a constant of this file, never user input.
    private func playlistRows(_ tail: String, _ arguments: [Argument]) throws -> [PlaylistRecord] {
        let rows: [PlaylistRecord] = try query(
            """
            SELECT p.id, p.name, p.cover_file, count(t.id), COALESCE(sum(\(LibraryStore.playedMsSQL)), 0),
                   p.created_at, p.updated_at
            FROM playlist p
            LEFT JOIN playlist_item i ON i.playlist_id = p.id
            LEFT JOIN track t ON t.id = i.track_id
            \(tail)
            """,
            arguments
        ) { (row: SQLiteStatement) -> PlaylistRecord in
            var reader: RowReader = RowReader(statement: row)
            let id: Int64 = reader.integer()
            let name: String = reader.text()
            let coverFile: String? = reader.optionalText()
            let trackCount: Int = Int(clamping: reader.integer())
            let durationMs: Int64 = reader.integer()
            let createdAt: Int64 = reader.integer()
            let updatedAt: Int64 = reader.integer()
            return PlaylistRecord(
                id: id, name: name, coverFile: coverFile, trackCount: trackCount, durationMs: durationMs, collage: [],
                createdAt: createdAt, updatedAt: updatedAt)
        }
        var result: [PlaylistRecord] = []
        for row: PlaylistRecord in rows {
            let collage: [String] = try playlistCollage(row.id)
            result.append(PlaylistRecord(
                id: row.id, name: row.name, coverFile: row.coverFile, trackCount: row.trackCount,
                durationMs: row.durationMs, collage: collage, createdAt: row.createdAt, updatedAt: row.updatedAt))
        }
        return result
    }

    private func playlistCollage(_ id: Int64) throws -> [String] {
        return try query(
            """
            SELECT al.cover_file
            FROM playlist_item i JOIN track t ON t.id = i.track_id JOIN album al ON al.id = t.album_id
            WHERE i.playlist_id = ? AND al.cover_file IS NOT NULL
            GROUP BY al.cover_file ORDER BY min(i.position), al.cover_file LIMIT ?
            """,
            [.integer(id), .integer(Int64(LibraryStore.collageSize))]
        ) { (row: SQLiteStatement) -> String in
            var reader: RowReader = RowReader(statement: row)
            return reader.text()
        }
    }

    private func loadPlaylist(_ id: Int64) throws -> PlaylistRecord {
        guard let record: PlaylistRecord = try playlist(id: id) else { throw LibraryError.notFound }
        return record
    }

    private func requirePlaylist(_ id: Int64) throws {
        let found: [Int64] = try query("SELECT id FROM playlist WHERE id = ?", [.integer(id)]) {
            (row: SQLiteStatement) -> Int64 in
            return row.columnInt64(at: 0)
        }
        if found.isEmpty { throw LibraryError.notFound }
    }

    private func insertPlaylist(name: String, coverFile: String?, now: Int64) throws -> Int64 {
        _ = try run(
            "INSERT INTO playlist (name, cover_file, created_at, updated_at) VALUES (?, ?, ?, ?)",
            [.text(name), .optionalText(coverFile), .integer(now), .integer(now)])
        return connection.lastInsertRowID
    }

    private func touchPlaylist(_ id: Int64, now: Int64) throws {
        _ = try run("UPDATE playlist SET updated_at = ? WHERE id = ?", [.integer(now), .integer(id)])
    }

    /// Adds the tracks after the last one and returns how many went in. Inside a transaction.
    private func appendTracks(_ trackIDs: [Int64], to id: Int64) throws -> Int {
        let ends: [Int64] = try query(
            "SELECT COALESCE(max(position), -1) + 1 FROM playlist_item WHERE playlist_id = ?", [.integer(id)]
        ) { (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0) }
        let first: Int64 = ends.first ?? 0
        var added: Int = 0
        for trackID: Int64 in trackIDs {
            // Skips by itself a track that is gone, already there, or repeated in the call.
            added += try run(
                """
                INSERT OR IGNORE INTO playlist_item (playlist_id, track_id, position)
                SELECT ?, id, ? FROM track WHERE id = ?
                """,
                [.integer(id), .integer(first + Int64(added)), .integer(trackID)]
            )
        }
        return added
    }
}
