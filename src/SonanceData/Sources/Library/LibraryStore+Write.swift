import Foundation
import SonanceCore

extension LibraryStore {
    // MARK: - Writes

    /// Inserts a track with its artists, album and full-text row in one transaction.
    /// A second file with the same content hash throws `LibraryError.duplicate(existingID:)` and writes nothing.
    public func insertTrack(_ new: NewTrack) throws -> TrackRecord {
        if new.contentHash.isEmpty { throw LibraryError.emptyContentHash }
        let now: Int64 = clock()
        let id: Int64 = try connection.transaction { () throws -> Int64 in
            if let existing: Int64 = try self.trackID(contentHash: new.contentHash) {
                throw LibraryError.duplicate(existingID: existing)
            }
            return try self.insertRows(new, now: now)
        }
        guard let record: TrackRecord = try loadTrack(id: id) else { throw LibraryError.notFound }
        return record
    }

    /// Sets the recognition state (and the time of the change).
    /// Test support.
    public func setRecognition(trackID: Int64, state: RecognitionState) throws {
        let row: RecognitionRow = state.row
        let changed: Int = try run(
            """
            UPDATE track SET rec_state = ?, rec_score = ?, rec_source = ?, rec_reason = ?,
                confirmed_by = NULL, updated_at = ?
            WHERE id = ?
            """,
            [
                .text(row.state), .optionalReal(row.score), .optionalText(row.source), .optionalText(row.reason),
                .integer(clock()), .integer(trackID),
            ]
        )
        if changed == 0 { throw LibraryError.notFound }
    }

    /// Replaces title, version, credits, album and year of a track. Credits and album are re-resolved by key, the
    /// full-text row is rewritten, and an album or artist that no track uses any more is removed.
    /// Test support.
    @discardableResult
    public func updateMetadata(
        trackID: Int64,
        title: String,
        version: String?,
        artists: [ArtistCredit],
        album: AlbumRef?,
        year: Int?
    ) throws -> TrackRecord {
        let now: Int64 = clock()
        let cleanTitle: String = title.trimmingCharacters(in: .whitespacesAndNewlines)
        try connection.transaction { () throws -> Void in
            let before: Neighbours = try self.neighbours(ofTrack: trackID)
            guard before.exists else { throw LibraryError.notFound }
            let credits: [CleanCredit] = LibraryStore.cleanCredits(artists)
            let resolved: Resolved = try self.resolve(credits: credits, album: album, year: year, now: now)
            _ = try self.run(
                """
                UPDATE track SET title = ?, title_key = ?, version = ?, album_id = ?, year = ?, updated_at = ?
                WHERE id = ?
                """,
                [
                    .text(cleanTitle), .text(SearchKey.make(cleanTitle)), .optionalText(version), .optionalInteger(resolved.albumID),
                    .optionalInt(year), .integer(now), .integer(trackID),
                ]
            )
            _ = try self.run("DELETE FROM track_artist WHERE track_id = ?", [.integer(trackID)])
            try self.writeCredits(trackID: trackID, credits: credits, artistIDs: resolved.artistIDs)
            try self.writeArtistKey(trackID: trackID, credits: credits)
            try self.refreshSearchRow(trackID: trackID)
            try self.removeOrphans(before, renamedOn: trackID)
        }
        guard let record: TrackRecord = try loadTrack(id: trackID) else { throw LibraryError.notFound }
        return record
    }

    /// Deletes a track, its credits (cascade) and its full-text row, then removes the albums and artists it leaves
    /// without tracks. Its plays, lyrics, loudness, origin and places in the playlists cascade. Returns false when there
    /// was no such track. The audio file is the caller's business.
    @discardableResult
    public func deleteTrack(id: Int64) throws -> Bool {
        return try connection.transaction { () throws -> Bool in try self.removeTrack(id) }
    }

    /// The same for many, all or none (ADR 0056). Returns the names of their audio files ("<content_hash>.<file_ext>"),
    /// for the caller to delete; an ID with no track is skipped.
    public func deleteTracks(ids: [Int64]) throws -> [String] {
        let deleted: [String] = try connection.transaction { () throws -> [String] in
            var names: [String] = []
            for id: Int64 in Set(ids).sorted() {
                let name: [String] = try self.query(
                    "SELECT content_hash || '.' || file_ext FROM track WHERE id = ?", [.integer(id)]
                ) { (row: SQLiteStatement) -> String in
                    var reader: RowReader = RowReader(statement: row)
                    return reader.text()
                }
                if try self.removeTrack(id) { names += name }
            }
            return names
        }
        // On the disk before the caller deletes the files: a commit alone may be lost with the battery (`synchronous` NORMAL),
        // and the tracks would come back without their music.
        if !deleted.isEmpty { try? checkpoint() }
        return deleted
    }

    /// Puts every commit so far on the disk, before files that the database makes superfluous are deleted. Throws when the
    /// checkpoint could not finish: the caller keeps its files then.
    public func checkpoint() throws {
        try connection.checkpointFull()
    }

    /// Inside a transaction.
    private func removeTrack(_ id: Int64) throws -> Bool {
        let before: Neighbours = try neighbours(ofTrack: id)
        guard before.exists else { return false }
        _ = try run("DELETE FROM track_search WHERE rowid = ?", [.integer(id)])
        let removed: Int = try run("DELETE FROM track WHERE id = ?", [.integer(id)])
        try removeOrphans(before)
        return removed > 0
    }

    /// Stores (or, with nil, clears) the pressing palette of an album.
    public func setPalette(albumID: Int64, _ palette: PressingPalette?) throws {
        var value: Argument = .null
        if let palette: PressingPalette = palette {
            value = .text(PaletteCodec.encode(palette))
        }
        let changed: Int = try run("UPDATE album SET palette = ? WHERE id = ?", [value, .integer(albumID)])
        if changed == 0 { throw LibraryError.notFound }
    }

    // MARK: - Insert and resolve helpers

    struct CleanCredit {
        let name: String
        let key: String
        let role: ArtistRole
    }

    struct Resolved {
        let artistIDs: [Int64]
        let albumID: Int64?
    }

    /// What a track points at before a change: used to remove albums and artists the change orphans.
    struct Neighbours {
        var exists: Bool = false
        var albumID: Int64? = nil
        var artistIDs: [Int64] = []
        var albumArtistID: Int64? = nil
    }

    /// Trims names, drops empty ones and repeated artists (first wins), keeps the order. An artist may stay twice only as
    /// performer and as producer. The first credit is `primary` whatever it said (ADR 0066 #1), so position 0 is always
    /// the main artist.
    static func cleanCredits(_ credits: [ArtistCredit]) -> [CleanCredit] {
        var result: [CleanCredit] = []
        var performers: Set<String> = []
        var producers: Set<String> = []
        for credit: ArtistCredit in credits {
            let name: String = credit.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let key: String = SearchKey.make(name)
            if key.isEmpty { continue }
            let role: ArtistRole = result.isEmpty ? ArtistRole.primary : credit.role
            let isNew: Bool = role == .producer ? producers.insert(key).inserted : performers.insert(key).inserted
            if !isNew { continue }
            result.append(CleanCredit(name: name, key: key, role: role))
        }
        return result
    }

    /// Above every ID the table has or had (migration 17). `table`: "track", "album", "artist" or "import_batch".
    func newID(in table: String) throws -> Int64 {
        let found: [Int64] = try query(
            """
            SELECT max(COALESCE((SELECT value FROM id_floor WHERE name = ?), 0),
                       COALESCE((SELECT max(id) FROM \(table)), 0)) + 1
            """,
            [.text(table)]
        ) { (row: SQLiteStatement) -> Int64 in row.columnInt64(at: 0) }
        guard let id: Int64 = found.first else { throw LibraryError.notFound }
        return id
    }

    func insertRows(_ new: NewTrack, now: Int64) throws -> Int64 {
        let credits: [CleanCredit] = LibraryStore.cleanCredits(new.artists)
        let resolved: Resolved = try resolve(credits: credits, album: new.album, year: new.year, now: now)
        let row: RecognitionRow = new.recognition.row
        let title: String = new.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let identity: [Argument] = [
            .text(new.contentHash), .text(new.fileExtension), .integer(new.byteSize),
            .optionalInt(new.durationMs), .optionalInt(new.sampleRate), .optionalInt(new.channels),
            .optionalText(new.codec),
        ]
        let descriptive: [Argument] = [
            .text(title), .text(SearchKey.make(title)), .optionalText(new.version),
            .optionalInteger(resolved.albumID), .optionalInt(new.trackNumber), .optionalInt(new.discNumber),
            .optionalInt(new.year), .optionalText(new.genre), .optionalText(new.sourceName),
        ]
        let recognition: [Argument] = [
            .text(row.state), .optionalReal(row.score), .optionalText(row.source), .optionalText(row.reason),
            .optionalText(new.recordingMBID),
        ]
        let loudness: [Argument] = [
            .optionalReal(new.replayGain.trackGainDB), .optionalReal(new.replayGain.trackPeak),
            .optionalReal(new.replayGain.albumGainDB), .optionalReal(new.replayGain.albumPeak),
            .optionalReal(new.itunnormGainDB),
            .integer(new.addedAt ?? now), .integer(now),
        ]
        let partial: [Argument] = [
            .optionalText(new.partialKey?.canonical), .optionalText(new.sourceFolder),
            .text(credits.first?.key ?? ""), .optionalText(new.isrc),
        ]
        _ = try run(
            """
            INSERT INTO track (
                id, content_hash, file_ext, byte_size, duration_ms, sample_rate, channels, codec,
                title, title_key, version, album_id, track_no, disc_no, year, genre, source_name,
                rec_state, rec_score, rec_source, rec_reason, recording_mbid,
                rg_track_gain, rg_track_peak, rg_album_gain, rg_album_peak, itunnorm_gain_db,
                added_at, updated_at, partial_key, source_folder, artist_key, isrc
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [.integer(try newID(in: "track"))] + identity + descriptive + recognition + loudness + partial
        )
        let trackID: Int64 = connection.lastInsertRowID
        if let albumID: Int64 = resolved.albumID, let groupID: String = new.releaseGroupMBID, !groupID.isEmpty {
            _ = try run("UPDATE album SET mbid = ? WHERE id = ? AND mbid IS NULL", [.text(groupID), .integer(albumID)])
        }
        try writeCredits(trackID: trackID, credits: credits, artistIDs: resolved.artistIDs)
        try refreshSearchRow(trackID: trackID)
        if let origin: TrackOrigin = new.origin {
            try writeOrigin(trackID: trackID, origin, now: now)
            // The record said everything: a search by name could only bring the cover of another one.
            _ = try run("UPDATE track SET enriched_at = ? WHERE id = ?", [.integer(now), .integer(trackID)])
        }
        return trackID
    }

    /// Finds or creates the artists and the album of a track.
    func resolve(credits: [CleanCredit], album: AlbumRef?, year: Int?, now: Int64) throws -> Resolved {
        var artistIDs: [Int64] = []
        for credit: CleanCredit in credits {
            artistIDs.append(try findOrCreateArtist(name: credit.name, key: credit.key, now: now))
        }
        var albumID: Int64? = nil
        if let ref: AlbumRef = album {
            let titleKey: String = SearchKey.make(ref.title)
            if !titleKey.isEmpty {
                var albumArtistID: Int64? = nil
                let explicitName: String = (ref.artist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let explicitKey: String = SearchKey.make(explicitName)
                if !explicitKey.isEmpty {
                    albumArtistID = try findOrCreateArtist(name: explicitName, key: explicitKey, now: now)
                } else if let main: Int64 = artistIDs.first {
                    // No explicit album artist: the track's main artist. A compilation without album-artist
                    // tags therefore splits per track artist; slice 4.2 groups it with folder / batch context.
                    albumArtistID = main
                }
                albumID = try findOrCreateAlbum(
                    title: ref.title.trimmingCharacters(in: .whitespacesAndNewlines), key: titleKey,
                    artistID: albumArtistID, year: year, now: now)
            }
        }
        return Resolved(artistIDs: artistIDs, albumID: albumID)
    }

    func findOrCreateArtist(name: String, key: String, now: Int64) throws -> Int64 {
        let found: [Int64] = try query("SELECT id FROM artist WHERE name_key = ?", [.text(key)]) {
            (row: SQLiteStatement) -> Int64 in
            return row.columnInt64(at: 0)
        }
        if let id: Int64 = found.first { return id }
        _ = try run(
            "INSERT INTO artist (id, name, name_key, created_at) VALUES (?, ?, ?, ?)",
            [.integer(try newID(in: "artist")), .text(name), .text(key), .integer(now)]
        )
        return connection.lastInsertRowID
    }

    /// `album_artist_id IS ?` (not `=`) so that "no artist" also matches: UNIQUE does not dedup NULLs.
    func findOrCreateAlbum(title: String, key: String, artistID: Int64?, year: Int?, now: Int64) throws -> Int64 {
        let found: [Int64] = try query(
            "SELECT id FROM album WHERE title_key = ? AND album_artist_id IS ?",
            [.text(key), .optionalInteger(artistID)]
        ) { (row: SQLiteStatement) -> Int64 in
            return row.columnInt64(at: 0)
        }
        if let id: Int64 = found.first {
            if let year: Int = year {
                _ = try run("UPDATE album SET year = ? WHERE id = ? AND year IS NULL", [.integer(Int64(year)), .integer(id)])
            }
            return id
        }
        _ = try run(
            "INSERT INTO album (id, title, title_key, album_artist_id, year, created_at) VALUES (?, ?, ?, ?, ?, ?)",
            [.integer(try newID(in: "album")), .text(title), .text(key), .optionalInteger(artistID), .optionalInt(year), .integer(now)]
        )
        return connection.lastInsertRowID
    }

    func writeCredits(trackID: Int64, credits: [CleanCredit], artistIDs: [Int64]) throws {
        for (position, credit) in credits.enumerated() {
            _ = try run(
                "INSERT INTO track_artist (track_id, artist_id, role, position) VALUES (?, ?, ?, ?)",
                [.integer(trackID), .integer(artistIDs[position]), .text(credit.role.rawValue), .integer(Int64(position))]
            )
        }
    }

    /// Sets `track.artist_key` to the key of the credit at position 0 ("" without credits). Every write that
    /// replaces the credits of an existing track calls this right after `writeCredits` (the insert writes the key
    /// with the row).
    func writeArtistKey(trackID: Int64, credits: [CleanCredit]) throws {
        _ = try run(
            "UPDATE track SET artist_key = ? WHERE id = ?",
            [.text(credits.first?.key ?? ""), .integer(trackID)]
        )
    }

    /// Rewrites the full-text row of a track from the tables (delete + insert, so it also repairs a missing row).
    func refreshSearchRow(trackID: Int64) throws {
        let heads: [(String, String)] = try query(
            "SELECT t.title, al.title FROM track t LEFT JOIN album al ON al.id = t.album_id WHERE t.id = ?",
            [.integer(trackID)]
        ) { (row: SQLiteStatement) -> (String, String) in
            return (row.columnText(at: 0) ?? "", row.columnText(at: 1) ?? "")
        }
        guard let head: (String, String) = heads.first else { return }
        let names: [String] = try query(
            """
            SELECT a.name FROM track_artist ta JOIN artist a ON a.id = ta.artist_id
            WHERE ta.track_id = ? ORDER BY ta.position
            """,
            [.integer(trackID)]
        ) { (row: SQLiteStatement) -> String in
            return row.columnText(at: 0) ?? ""
        }
        _ = try run("DELETE FROM track_search WHERE rowid = ?", [.integer(trackID)])
        _ = try run(
            "INSERT INTO track_search (rowid, title, artists, album) VALUES (?, ?, ?, ?)",
            [.integer(trackID), .text(head.0), .text(names.joined(separator: " ")), .text(head.1)]
        )
    }

    // MARK: - Orphans

    func neighbours(ofTrack id: Int64) throws -> Neighbours {
        var result: Neighbours = Neighbours()
        let heads: [(Int64?, Int64?)] = try query(
            """
            SELECT t.album_id, al.album_artist_id FROM track t LEFT JOIN album al ON al.id = t.album_id
            WHERE t.id = ?
            """,
            [.integer(id)]
        ) { (row: SQLiteStatement) -> (Int64?, Int64?) in
            var reader: RowReader = RowReader(statement: row)
            let albumID: Int64? = reader.optionalInteger()
            let albumArtistID: Int64? = reader.optionalInteger()
            return (albumID, albumArtistID)
        }
        guard let head: (Int64?, Int64?) = heads.first else { return result }
        result.exists = true
        result.albumID = head.0
        result.albumArtistID = head.1
        result.artistIDs = try query("SELECT artist_id FROM track_artist WHERE track_id = ?", [.integer(id)]) {
            (row: SQLiteStatement) -> Int64 in
            return row.columnInt64(at: 0)
        }
        return result
    }

    /// Removes the album, then the artists, that `before` pointed at and that nothing uses now (album first: an
    /// album can be the last reference to its artist). `renamedOn`: the track whose credits were just rewritten; the
    /// user's photo of an artist that goes away follows its new spelling there.
    func removeOrphans(_ before: Neighbours, renamedOn trackID: Int64? = nil) throws {
        if let albumID: Int64 = before.albumID {
            _ = try run(
                "DELETE FROM album WHERE id = ? AND NOT EXISTS (SELECT 1 FROM track WHERE album_id = ?)",
                [.integer(albumID), .integer(albumID)]
            )
        }
        var candidates: [Int64] = before.artistIDs
        if let albumArtist: Int64 = before.albumArtistID, !candidates.contains(albumArtist) {
            candidates.append(albumArtist)
        }
        for artistID: Int64 in candidates {
            if let trackID: Int64 = trackID { try carryPhotoChoice(ofArtist: artistID, toTrack: trackID) }
            _ = try run(
                """
                DELETE FROM artist WHERE id = ?
                AND NOT EXISTS (SELECT 1 FROM track_artist WHERE artist_id = ?)
                AND NOT EXISTS (SELECT 1 FROM album WHERE album_artist_id = ?)
                """,
                [.integer(artistID), .integer(artistID), .integer(artistID)]
            )
        }
    }
}
