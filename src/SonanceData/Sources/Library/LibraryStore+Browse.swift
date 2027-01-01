import Foundation
import SonanceCore

extension LibraryStore {
    // MARK: - Browsing reads (slice 4.4, ADR 0032)

    /// One album (same fields and track count as `albums()`), nil for an unknown id.
    public func album(id: Int64) throws -> AlbumRecord? {
        let rows: [AlbumRecord] = try query(
            "SELECT \(LibraryStore.albumColumns) \(LibraryStore.albumFrom) WHERE al.id = ?", [.integer(id)]
        ) { (row: SQLiteStatement) -> AlbumRecord in
            return LibraryStore.decodeAlbum(row)
        }
        return rows.first
    }

    /// One artist (same fields and track count as `artists()`), nil for an unknown id.
    public func artist(id: Int64) throws -> ArtistRecord? {
        let rows: [ArtistRecord] = try query(
            "SELECT \(LibraryStore.artistColumns) \(LibraryStore.artistFrom) WHERE a.id = ?", [.integer(id)]
        ) { (row: SQLiteStatement) -> ArtistRecord in
            return LibraryStore.decodeArtist(row)
        }
        return rows.first
    }

    /// The tracks of an album by disc and track number (a missing number sorts after the numbered ones), then title.
    public func tracks(albumID: Int64) throws -> [TrackRecord] {
        return try trackRows(
            """
            SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom)
            WHERE t.album_id = ?
            ORDER BY (t.disc_no IS NULL), t.disc_no, (t.track_no IS NULL), t.track_no, t.title_key, t.id
            """,
            [.integer(albumID)]
        )
    }

    /// The tracks of an artist: credited on them (in any role) or on an album the artist is the album artist
    /// of, each once. Ordered by album (title key, then album id; tracks without an album last), disc, track number
    /// (missing numbers last), title, id. `limit` is clamped to 1...100,000.
    public func tracks(artistID: Int64, limit: Int) throws -> [TrackRecord] {
        let size: Int = LibraryStore.clamp(limit, 1, 100_000)
        return try trackRows(
            """
            SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom)
            WHERE EXISTS (SELECT 1 FROM track_artist c WHERE c.track_id = t.id AND c.artist_id = ?)
               OR al.album_artist_id = ?
            ORDER BY (al.title_key IS NULL), al.title_key, t.album_id, (t.disc_no IS NULL), t.disc_no,
                     (t.track_no IS NULL), t.track_no, t.title_key, t.id
            LIMIT ?
            """,
            [.integer(artistID), .integer(artistID), .integer(Int64(size))]
        )
    }

    /// The albums of an artist: the artist is the album artist, or is credited on at least one track of the album.
    /// Oldest year first (no year last), then title key, id. Track counts are those of `albums()` (all tracks).
    public func albums(artistID: Int64) throws -> [AlbumRecord] {
        let sql: String = """
            SELECT \(LibraryStore.albumColumns) \(LibraryStore.albumFrom)
            WHERE al.album_artist_id = ?
               OR EXISTS (SELECT 1 FROM track t JOIN track_artist c ON c.track_id = t.id
                          WHERE t.album_id = al.id AND c.artist_id = ?)
            ORDER BY (al.year IS NULL), al.year, al.title_key, al.id
            """
        return try query(sql, [.integer(artistID), .integer(artistID)]) { (row: SQLiteStatement) -> AlbumRecord in
            return LibraryStore.decodeAlbum(row)
        }
    }

    /// Albums whose title key contains the folded input (`SearchKey.make`); keys that start with it come first, then
    /// by key. Empty (or blank) input gives []. `limit` is clamped to 1...200.
    public func searchAlbums(_ userInput: String, limit: Int) throws -> [AlbumRecord] {
        return try searchByKey(
            userInput, limit: limit, columns: LibraryStore.albumColumns, from: LibraryStore.albumFrom,
            keyColumn: "al.title_key", idColumn: "al.id"
        ) { (row: SQLiteStatement) -> AlbumRecord in
            return LibraryStore.decodeAlbum(row)
        }
    }

    /// Artists whose name key contains the folded input; keys that start with it come first, then by key. Empty
    /// input gives []. `limit` is clamped to 1...200.
    public func searchArtists(_ userInput: String, limit: Int) throws -> [ArtistRecord] {
        return try searchByKey(
            userInput, limit: limit, columns: LibraryStore.artistColumns, from: LibraryStore.artistFrom,
            keyColumn: "a.name_key", idColumn: "a.id"
        ) { (row: SQLiteStatement) -> ArtistRecord in
            return LibraryStore.decodeArtist(row)
        }
    }

    /// The query shape of `searchAlbums` and `searchArtists`: rows whose key column contains the folded input, keys
    /// that start with it first. `columns`, `from`, `keyColumn` and `idColumn` are fixed strings of the store, never
    /// user input.
    private func searchByKey<T>(
        _ userInput: String,
        limit: Int,
        columns: String,
        from: String,
        keyColumn: String,
        idColumn: String,
        _ map: (SQLiteStatement) throws -> T
    ) throws -> [T] {
        let folded: String = LibraryStore.foldedNeedle(userInput)
        if folded.isEmpty { return [] }
        let size: Int = LibraryStore.clamp(limit, 1, 200)
        let escaped: String = LibraryStore.escapeLike(folded)
        let sql: String = """
            SELECT \(columns) \(from)
            WHERE \(keyColumn) LIKE ? ESCAPE '\\'
            ORDER BY CASE WHEN \(keyColumn) LIKE ? ESCAPE '\\' THEN 0 ELSE 1 END, \(keyColumn), \(idColumn)
            LIMIT ?
            """
        return try query(sql, [.text("%" + escaped + "%"), .text(escaped + "%"), .integer(Int64(size))], map)
    }

    /// `limit` (1...5000) tracks in random order (a new draw on every call).
    public func randomTracks(limit: Int) throws -> [TrackRecord] {
        let size: Int = LibraryStore.clamp(limit, 1, 5000)
        return try trackRows(
            "SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom) ORDER BY random() LIMIT ?",
            [.integer(Int64(size))]
        )
    }

    static let fiveHundredMarks: String = Array(repeating: "?", count: 500).joined(separator: ",")

    /// The tracks with these IDs, in the order of `ids` (an ID with no track is skipped; repeats are kept). Read in
    /// blocks of 500, for the playback queue (ADR 0036).
    public func tracks(ids: [Int64]) throws -> [TrackRecord] {
        var byID: [Int64: TrackRecord] = [:]
        let unique: [Int64] = Array(Set(ids))
        var start: Int = 0
        while start < unique.count {
            var block: [Int64] = Array(unique[start..<min(start + 500, unique.count)])
            // Always 500 values (the last one repeated): one SQL text, so one cached statement.
            while block.count < 500 { block.append(block[block.count - 1]) }
            let rows: [TrackRecord] = try trackRows(
                "SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom) WHERE t.id IN (\(LibraryStore.fiveHundredMarks))",
                block.map { (id: Int64) -> Argument in .integer(id) })
            for row: TrackRecord in rows { byID[row.id] = row }
            start += 500
        }
        return ids.compactMap { (id: Int64) -> TrackRecord? in byID[id] }
    }

    /// Every track as (id, artist key), in random order: "Riproduci in shuffle" queues the whole library without
    /// loading the records (ADR 0036). The artist key is `track.artist_key` (nil when the track has no artist).
    public func shuffleEntries() throws -> [(id: Int64, artistKey: String?)] {
        return try query("SELECT id, artist_key FROM track ORDER BY random()") {
            (row: SQLiteStatement) -> (id: Int64, artistKey: String?) in
            let key: String = row.columnText(at: 1) ?? ""
            return (id: row.columnInt64(at: 0), artistKey: key.isEmpty ? nil : key)
        }
    }

    /// `SearchKey.make` of the input, cut to 200 characters (SQLite refuses a LIKE pattern over 50,000 bytes).
    static func foldedNeedle(_ userInput: String) -> String {
        return String(SearchKey.make(userInput).prefix(200))
    }

    /// Escapes `\`, `%` and `_` for a LIKE pattern that declares `ESCAPE '\'`.
    static func escapeLike(_ text: String) -> String {
        var result: String = ""
        for character: Character in text {
            if character == "\\" || character == "%" || character == "_" {
                result.append("\\")
            }
            result.append(character)
        }
        return result
    }

    static let albumColumns: String = """
        al.id, al.title, al.album_artist_id, ar.name, al.year, al.mbid, al.palette, al.side_breaks, \
        al.created_at, (SELECT count(*) FROM track t WHERE t.album_id = al.id), al.cover_file
        """

    static let albumFrom: String = "FROM album al LEFT JOIN artist ar ON ar.id = al.album_artist_id"

    static func decodeAlbum(_ row: SQLiteStatement) -> AlbumRecord {
        var reader: RowReader = RowReader(statement: row)
        let id: Int64 = reader.integer()
        let title: String = reader.text()
        let artistID: Int64? = reader.optionalInteger()
        let artistName: String? = reader.optionalText()
        let year: Int? = reader.optionalInt()
        let mbid: String? = reader.optionalText()
        let paletteText: String? = reader.optionalText()
        let sideBreaks: String? = reader.optionalText()
        let createdAt: Int64 = reader.integer()
        let count: Int = Int(clamping: reader.integer())
        let coverFile: String? = reader.optionalText()
        var palette: PressingPalette? = nil
        if let text: String = paletteText {
            palette = PaletteCodec.decode(text)
        }
        return AlbumRecord(
            id: id, title: title, albumArtistID: artistID, albumArtistName: artistName, year: year, mbid: mbid,
            palette: palette, sideBreaks: sideBreaks, trackCount: count, createdAt: createdAt, coverFile: coverFile)
    }

    static let artistColumns: String = """
        a.id, a.name, a.mbid, a.created_at, \
        (SELECT count(DISTINCT ta.track_id) FROM track_artist ta WHERE ta.artist_id = a.id) \
        + (SELECT count(*) FROM track t JOIN album al ON al.id = t.album_id \
           WHERE al.album_artist_id = a.id \
             AND NOT EXISTS (SELECT 1 FROM track_artist c WHERE c.track_id = t.id AND c.artist_id = a.id)), \
        CASE WHEN EXISTS (SELECT 1 FROM artist_photo_choice p WHERE p.artist_id = a.id) \
             THEN (SELECT p.file_name FROM artist_photo_choice p WHERE p.artist_id = a.id) \
             ELSE (SELECT i.file_name FROM artist_image i WHERE i.artist_id = a.id) END
        """

    static let artistFrom: String = "FROM artist a"

    static func decodeArtist(_ row: SQLiteStatement) -> ArtistRecord {
        var reader: RowReader = RowReader(statement: row)
        let id: Int64 = reader.integer()
        let name: String = reader.text()
        let mbid: String? = reader.optionalText()
        let createdAt: Int64 = reader.integer()
        let count: Int = Int(clamping: reader.integer())
        let imageFile: String? = reader.optionalText()
        return ArtistRecord(
            id: id, name: name, mbid: mbid, trackCount: count, createdAt: createdAt, imageFile: imageFile)
    }
}
