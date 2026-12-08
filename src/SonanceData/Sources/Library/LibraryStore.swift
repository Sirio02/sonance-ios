import Foundation
import SonanceCore

/// Wall clock in milliseconds since 1970 (the unit of every time column).
public enum LibraryClock {
    public static func nowMilliseconds() -> Int64 {
        let milliseconds: Double = (Date().timeIntervalSince1970 * 1000).rounded()
        return Int64(exactly: milliseconds) ?? 0
    }
}

/// The library database (ADR 0029 #6): one serial writer that owns the only connection. Everything public is
/// `async` from outside the actor and returns Sendable values.
///
/// Every write is one transaction that includes the full-text row, so the index never disagrees with the tables.
/// Albums and artists are found or created by `SearchKey` (NFC, case, accents, typographic punctuation); the first
/// spelling seen is the display name. Artists and albums left without tracks are removed by the writes that orphan
/// them. The store never logs or throws titles, artists or file names (`LibraryError`).
public actor LibraryStore {
    let connection: SQLiteConnection
    let clock: @Sendable () -> Int64
    /// Prepared statements by SQL text. Every use resets the statement first and again when done.
    private var statements: [String: SQLiteStatement] = [:]

    // MARK: - Opening

    /// Opens (creating if needed) the database file, applies the library settings (WAL, foreign keys) and migrates
    /// to `LibrarySchema.latestVersion`. The caller creates the directory. Throws `SQLiteError` or `MigrationError`
    /// (a database from a newer app is refused, never changed).
    public init(
        databaseURL: URL,
        clock: @escaping @Sendable () -> Int64 = { LibraryClock.nowMilliseconds() }
    ) throws {
        let opened: SQLiteConnection = try SQLiteConnection(path: databaseURL.path)
        try LibraryStore.prepare(opened)
        self.connection = opened
        self.clock = clock
    }

    private init(inMemoryClock clock: @escaping @Sendable () -> Int64) throws {
        let opened: SQLiteConnection = try SQLiteConnection.openInMemory()
        try LibraryStore.prepare(opened)
        self.connection = opened
        self.clock = clock
    }

    /// A private in-memory library (tests).
    public static func inMemory(
        clock: @escaping @Sendable () -> Int64 = { LibraryClock.nowMilliseconds() }
    ) throws -> LibraryStore {
        return try LibraryStore(inMemoryClock: clock)
    }

    private static func prepare(_ connection: SQLiteConnection) throws {
        try connection.configureForLibrary()
        let migrator: Migrator = try Migrator(LibrarySchema.migrations)
        try migrator.migrate(connection)
    }

    // MARK: - Reads

    public func trackCount() throws -> Int {
        let counts: [Int] = try query("SELECT count(*) FROM track") { (row: SQLiteStatement) -> Int in
            return Int(clamping: row.columnInt64(at: 0))
        }
        return counts.first ?? 0
    }

    public func track(id: Int64) throws -> TrackRecord? {
        return try loadTrack(id: id)
    }

    public func track(contentHash: String) throws -> TrackRecord? {
        guard let id: Int64 = try trackID(contentHash: contentHash) else { return nil }
        return try loadTrack(id: id)
    }

    /// One page of the library in `sort` order, `limit` rows (1...5000) after `cursor` (nil: from the start).
    /// Concurrent inserts and deletes never repeat or skip a row that was already behind the cursor.
    public func tracks(sort: TrackSort, after cursor: TrackPageCursor?, limit: Int) throws -> TrackPage {
        let size: Int = LibraryStore.clamp(limit, 1, 5000)
        var sql: String = "SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom)"
        var arguments: [Argument] = []
        var rows: [TrackRecord] = []
        switch sort {
        case .title:
            if let position: TrackPageCursor = cursor {
                guard position.sort == .title else { throw LibraryError.invalidCursor }
                sql += " WHERE (t.title_key, t.id) > (?, ?)"
                arguments = [.text(position.textKey), .integer(position.id)]
            }
            sql += " ORDER BY t.title_key, t.id LIMIT ?"
        case .recentlyAdded:
            if let position: TrackPageCursor = cursor {
                guard position.sort == .recentlyAdded else { throw LibraryError.invalidCursor }
                sql += " WHERE (t.added_at, t.id) < (?, ?)"
                arguments = [.integer(position.number), .integer(position.id)]
            }
            sql += " ORDER BY t.added_at DESC, t.id DESC LIMIT ?"
        case .artist:
            if let position: TrackPageCursor = cursor {
                guard position.sort == .artist else { throw LibraryError.invalidCursor }
            }
            rows = try artistSortedRows(after: cursor, count: size + 1)
        }
        if sort != .artist {
            arguments.append(.integer(Int64(size) + 1))  // one extra row tells whether another page exists
            rows = try query(sql, arguments) { (row: SQLiteStatement) -> TrackRecord in
                return LibraryStore.decodeTrack(row)
            }
        }
        var next: TrackPageCursor? = nil
        if rows.count > size {
            rows.removeLast(rows.count - size)
            if let last: TrackRecord = rows.last {
                next = TrackPageCursor(
                    sort: sort, textKey: sort == .artist ? last.artistKey : last.titleKey, number: last.addedAt,
                    id: last.id, secondaryKey: sort == .artist ? last.titleKey : "")
            }
        }
        return TrackPage(rows: try attachArtists(rows), next: next)
    }

    /// `count` rows of the artist order after `cursor`: first the tracks that have an artist by (artist_key,
    /// title_key, id), then the ones without (artist_key = '') by (title_key, id). Two index range scans, so no
    /// sort step; the second runs only when the first did not fill the page. A cursor with an empty `textKey` is
    /// inside the no-artist group.
    private func artistSortedRows(after cursor: TrackPageCursor?, count: Int) throws -> [TrackRecord] {
        var rows: [TrackRecord] = []
        let inNoArtistGroup: Bool = cursor != nil && (cursor?.textKey ?? "").isEmpty
        if !inNoArtistGroup {
            var sql: String = "SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom) WHERE "
            var arguments: [Argument] = []
            if let position: TrackPageCursor = cursor {
                sql += "(t.artist_key, t.title_key, t.id) > (?, ?, ?)"
                arguments = [.text(position.textKey), .text(position.secondaryKey), .integer(position.id)]
            } else {
                sql += "t.artist_key > ''"
            }
            sql += " ORDER BY t.artist_key, t.title_key, t.id LIMIT ?"
            arguments.append(.integer(Int64(count)))
            rows = try query(sql, arguments) { (row: SQLiteStatement) -> TrackRecord in
                return LibraryStore.decodeTrack(row)
            }
        }
        let missing: Int = count - rows.count
        if missing > 0 {
            var sql: String = "SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom) WHERE t.artist_key = ''"
            var arguments: [Argument] = []
            if inNoArtistGroup, let position: TrackPageCursor = cursor {
                sql += " AND (t.title_key, t.id) > (?, ?)"
                arguments = [.text(position.secondaryKey), .integer(position.id)]
            }
            sql += " ORDER BY t.title_key, t.id LIMIT ?"
            arguments.append(.integer(Int64(missing)))
            let rest: [TrackRecord] = try query(sql, arguments) { (row: SQLiteStatement) -> TrackRecord in
                return LibraryStore.decodeTrack(row)
            }
            rows += rest
        }
        return rows
    }

    /// Full-text search over title, artists and album: accent and case insensitive, the last word matches as a
    /// prefix, best `bm25` match first (title weighs most). Any input is safe; input without a word gives [].
    public func search(_ userInput: String, limit: Int) throws -> [TrackRecord] {
        guard let match: String = FTSQuery.make(from: userInput) else { return [] }
        let size: Int = LibraryStore.clamp(limit, 1, 1000)
        let sql: String = """
            SELECT \(LibraryStore.trackColumns)
            FROM track_search
            JOIN track t ON t.id = track_search.rowid
            LEFT JOIN album al ON al.id = t.album_id
            WHERE track_search MATCH ?
            ORDER BY bm25(track_search, 10.0, 5.0, 2.0), t.id
            LIMIT ?
            """
        let rows: [TrackRecord] = try query(sql, [.text(match), .integer(Int64(size))]) {
            (row: SQLiteStatement) -> TrackRecord in
            return LibraryStore.decodeTrack(row)
        }
        return try attachArtists(rows)
    }

    /// Tracks whose recognition state is one of `kinds`, oldest import first (the Inbox order).
    ///
    /// The filter follows the same rule as the decoder (`decodeTrack`): a row counts as a kind only if its payload
    /// is valid for it (a score and a source for auto_accepted / to_verify, a known reason for inbox). Rows the
    /// decoder cannot read (unknown state, missing payload) are shown as `.inbox(.unreadable)`, so they are returned
    /// for `.inbox` and for no other kind.
    public func tracks(inState kinds: [RecognitionKind], limit: Int = 5000) throws -> [TrackRecord] {
        var unique: [RecognitionKind] = []
        for kind: RecognitionKind in kinds where !unique.contains(kind) {
            unique.append(kind)
        }
        if unique.isEmpty { return [] }
        let size: Int = LibraryStore.clamp(limit, 1, 100_000)
        var conditions: [String] = unique.map { (kind: RecognitionKind) -> String in
            return LibraryStore.validRowPredicate(kind)
        }
        if unique.contains(.inbox) {
            conditions.append(LibraryStore.damagedRowPredicate())
        }
        let sql: String = """
            SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom)
            WHERE \(conditions.joined(separator: " OR "))
            ORDER BY t.added_at, t.id
            LIMIT ?
            """
        let rows: [TrackRecord] = try query(sql, [.integer(Int64(size))]) { (row: SQLiteStatement) -> TrackRecord in
            return LibraryStore.decodeTrack(row)
        }
        return try attachArtists(rows)
    }

    /// SQL (over alias `t`) true for a row that `RecognitionState(row:)` decodes as `kind`. Built from enum raw
    /// values only, never from user input.
    private static func validRowPredicate(_ kind: RecognitionKind) -> String {
        switch kind {
        case .pending, .tagged, .userConfirmed:
            return "t.rec_state = '\(kind.rawValue)'"
        case .autoAccepted, .toVerify:
            return "(t.rec_state = '\(kind.rawValue)' AND t.rec_score IS NOT NULL AND abs(t.rec_score) < 9e999 "
                + "AND t.rec_source IS NOT NULL)"
        case .inbox:
            let reasons: String = InboxReason.allCases.map { (reason: InboxReason) -> String in
                return "'\(reason.rawValue)'"
            }.joined(separator: ", ")
            return "(t.rec_state = 'inbox' AND COALESCE(t.rec_reason, '') IN (\(reasons)))"
        }
    }

    /// SQL true for a row that decodes as no kind at all (shown as `.inbox(.unreadable)`).
    private static func damagedRowPredicate() -> String {
        let valid: String = RecognitionKind.allCases.map { (kind: RecognitionKind) -> String in
            return LibraryStore.validRowPredicate(kind)
        }.joined(separator: " OR ")
        return "NOT (\(valid))"
    }

    /// Every album with its track count, by title.
    public func albums() throws -> [AlbumRecord] {
        let sql: String = "SELECT \(LibraryStore.albumColumns) \(LibraryStore.albumFrom) ORDER BY al.title_key, al.id"
        return try query(sql) { (row: SQLiteStatement) -> AlbumRecord in
            return LibraryStore.decodeAlbum(row)
        }
    }

    /// Every artist with its number of tracks, by name. A track counts once for an artist that is credited on it
    /// and/or is the album artist of its album, so an album-only artist ("Various Artists") is not at zero.
    public func artists() throws -> [ArtistRecord] {
        let sql: String = "SELECT \(LibraryStore.artistColumns) \(LibraryStore.artistFrom) ORDER BY a.name_key, a.id"
        return try query(sql) { (row: SQLiteStatement) -> ArtistRecord in
            return LibraryStore.decodeArtist(row)
        }
    }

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
        let rows: [TrackRecord] = try query(
            """
            SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom)
            WHERE t.album_id = ?
            ORDER BY (t.disc_no IS NULL), t.disc_no, (t.track_no IS NULL), t.track_no, t.title_key, t.id
            """,
            [.integer(albumID)]
        ) { (row: SQLiteStatement) -> TrackRecord in
            return LibraryStore.decodeTrack(row)
        }
        return try attachArtists(rows)
    }

    /// The tracks of an artist: credited on them (primary or featured) or on an album the artist is the album artist
    /// of, each once. Ordered by album (title key, then album id; tracks without an album last), disc, track number
    /// (missing numbers last), title, id. `limit` is clamped to 1...100,000.
    public func tracks(artistID: Int64, limit: Int) throws -> [TrackRecord] {
        let size: Int = LibraryStore.clamp(limit, 1, 100_000)
        let rows: [TrackRecord] = try query(
            """
            SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom)
            WHERE EXISTS (SELECT 1 FROM track_artist c WHERE c.track_id = t.id AND c.artist_id = ?)
               OR al.album_artist_id = ?
            ORDER BY (al.title_key IS NULL), al.title_key, t.album_id, (t.disc_no IS NULL), t.disc_no,
                     (t.track_no IS NULL), t.track_no, t.title_key, t.id
            LIMIT ?
            """,
            [.integer(artistID), .integer(artistID), .integer(Int64(size))]
        ) { (row: SQLiteStatement) -> TrackRecord in
            return LibraryStore.decodeTrack(row)
        }
        return try attachArtists(rows)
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
        let folded: String = LibraryStore.foldedNeedle(userInput)
        if folded.isEmpty { return [] }
        let size: Int = LibraryStore.clamp(limit, 1, 200)
        let escaped: String = LibraryStore.escapeLike(folded)
        let sql: String = """
            SELECT \(LibraryStore.albumColumns) \(LibraryStore.albumFrom)
            WHERE al.title_key LIKE ? ESCAPE '\\'
            ORDER BY CASE WHEN al.title_key LIKE ? ESCAPE '\\' THEN 0 ELSE 1 END, al.title_key, al.id
            LIMIT ?
            """
        return try query(
            sql, [.text("%" + escaped + "%"), .text(escaped + "%"), .integer(Int64(size))]
        ) { (row: SQLiteStatement) -> AlbumRecord in
            return LibraryStore.decodeAlbum(row)
        }
    }

    /// Artists whose name key contains the folded input; keys that start with it come first, then by key. Empty
    /// input gives []. `limit` is clamped to 1...200.
    public func searchArtists(_ userInput: String, limit: Int) throws -> [ArtistRecord] {
        let folded: String = LibraryStore.foldedNeedle(userInput)
        if folded.isEmpty { return [] }
        let size: Int = LibraryStore.clamp(limit, 1, 200)
        let escaped: String = LibraryStore.escapeLike(folded)
        let sql: String = """
            SELECT \(LibraryStore.artistColumns) \(LibraryStore.artistFrom)
            WHERE a.name_key LIKE ? ESCAPE '\\'
            ORDER BY CASE WHEN a.name_key LIKE ? ESCAPE '\\' THEN 0 ELSE 1 END, a.name_key, a.id
            LIMIT ?
            """
        return try query(
            sql, [.text("%" + escaped + "%"), .text(escaped + "%"), .integer(Int64(size))]
        ) { (row: SQLiteStatement) -> ArtistRecord in
            return LibraryStore.decodeArtist(row)
        }
    }

    /// `limit` (1...5000) tracks in random order (a new draw on every call).
    public func randomTracks(limit: Int) throws -> [TrackRecord] {
        let size: Int = LibraryStore.clamp(limit, 1, 5000)
        let rows: [TrackRecord] = try query(
            "SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom) ORDER BY random() LIMIT ?",
            [.integer(Int64(size))]
        ) { (row: SQLiteStatement) -> TrackRecord in
            return LibraryStore.decodeTrack(row)
        }
        return try attachArtists(rows)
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
        (SELECT count(*) FROM track_artist ta WHERE ta.artist_id = a.id) \
        + (SELECT count(*) FROM track t JOIN album al ON al.id = t.album_id \
           WHERE al.album_artist_id = a.id \
             AND NOT EXISTS (SELECT 1 FROM track_artist c WHERE c.track_id = t.id AND c.artist_id = a.id))
        """

    static let artistFrom: String = "FROM artist a"

    static func decodeArtist(_ row: SQLiteStatement) -> ArtistRecord {
        var reader: RowReader = RowReader(statement: row)
        let id: Int64 = reader.integer()
        let name: String = reader.text()
        let mbid: String? = reader.optionalText()
        let createdAt: Int64 = reader.integer()
        let count: Int = Int(clamping: reader.integer())
        return ArtistRecord(id: id, name: name, mbid: mbid, trackCount: count, createdAt: createdAt)
    }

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
    public func setRecognition(trackID: Int64, state: RecognitionState) throws {
        let row: RecognitionRow = state.row
        let changed: Int = try run(
            """
            UPDATE track SET rec_state = ?, rec_score = ?, rec_source = ?, rec_reason = ?, updated_at = ?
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
            try self.removeOrphans(before)
        }
        guard let record: TrackRecord = try loadTrack(id: trackID) else { throw LibraryError.notFound }
        return record
    }

    /// Deletes a track, its credits (cascade) and its full-text row, then removes the albums and artists it leaves
    /// without tracks. Returns false when there was no such track. The audio file is the caller's business.
    @discardableResult
    public func deleteTrack(id: Int64) throws -> Bool {
        return try connection.transaction { () throws -> Bool in
            let before: Neighbours = try self.neighbours(ofTrack: id)
            guard before.exists else { return false }
            _ = try self.run("DELETE FROM track_search WHERE rowid = ?", [.integer(id)])
            let removed: Int = try self.run("DELETE FROM track WHERE id = ?", [.integer(id)])
            try self.removeOrphans(before)
            return removed > 0
        }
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

    /// Trims names, drops empty ones and repeated artists (first wins), keeps the order.
    static func cleanCredits(_ credits: [ArtistCredit]) -> [CleanCredit] {
        var result: [CleanCredit] = []
        var seen: Set<String> = []
        for credit: ArtistCredit in credits {
            let name: String = credit.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let key: String = SearchKey.make(name)
            if key.isEmpty || seen.contains(key) { continue }
            seen.insert(key)
            result.append(CleanCredit(name: name, key: key, role: credit.role))
        }
        return result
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
            .text(credits.first?.key ?? ""),
        ]
        _ = try run(
            """
            INSERT INTO track (
                content_hash, file_ext, byte_size, duration_ms, sample_rate, channels, codec,
                title, title_key, version, album_id, track_no, disc_no, year, genre, source_name,
                rec_state, rec_score, rec_source, rec_reason, recording_mbid,
                rg_track_gain, rg_track_peak, rg_album_gain, rg_album_peak, itunnorm_gain_db,
                added_at, updated_at, partial_key, source_folder, artist_key
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            identity + descriptive + recognition + loudness + partial
        )
        let trackID: Int64 = connection.lastInsertRowID
        try writeCredits(trackID: trackID, credits: credits, artistIDs: resolved.artistIDs)
        try refreshSearchRow(trackID: trackID)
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
                } else if let firstPrimary: Int = credits.firstIndex(where: { (c: CleanCredit) -> Bool in c.role == .primary }) {
                    // No explicit album artist: the track's first primary artist. A compilation without album-artist
                    // tags therefore splits per track artist; slice 4.2 groups it with folder / batch context.
                    albumArtistID = artistIDs[firstPrimary]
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
            "INSERT INTO artist (name, name_key, created_at) VALUES (?, ?, ?)",
            [.text(name), .text(key), .integer(now)]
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
            "INSERT INTO album (title, title_key, album_artist_id, year, created_at) VALUES (?, ?, ?, ?, ?)",
            [.text(title), .text(key), .optionalInteger(artistID), .optionalInt(year), .integer(now)]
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
    /// album can be the last reference to its artist).
    func removeOrphans(_ before: Neighbours) throws {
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

    // MARK: - Loading

    static let trackColumns: String = """
        t.id, t.content_hash, t.file_ext, t.byte_size, t.duration_ms, t.sample_rate, t.channels, t.codec, \
        t.title, t.title_key, t.version, t.album_id, al.title, t.track_no, t.disc_no, t.year, t.genre, t.source_name, \
        t.rec_state, t.rec_score, t.rec_source, t.rec_reason, t.recording_mbid, \
        t.rg_track_gain, t.rg_track_peak, t.rg_album_gain, t.rg_album_peak, t.itunnorm_gain_db, \
        t.added_at, t.updated_at, t.source_folder, al.mbid, al.cover_file, t.artist_key
        """

    static let trackFrom: String = "FROM track t LEFT JOIN album al ON al.id = t.album_id"

    /// Reads the columns of `trackColumns` in order. Credits are attached separately.
    static func decodeTrack(_ row: SQLiteStatement) -> TrackRecord {
        var reader: RowReader = RowReader(statement: row)
        let id: Int64 = reader.integer()
        let contentHash: String = reader.text()
        let fileExtension: String = reader.text()
        let byteSize: Int64 = reader.integer()
        let durationMs: Int? = reader.optionalInt()
        let sampleRate: Int? = reader.optionalInt()
        let channels: Int? = reader.optionalInt()
        let codec: String? = reader.optionalText()
        let title: String = reader.text()
        let titleKey: String = reader.text()
        let version: String? = reader.optionalText()
        let albumID: Int64? = reader.optionalInteger()
        let albumTitle: String? = reader.optionalText()
        let trackNumber: Int? = reader.optionalInt()
        let discNumber: Int? = reader.optionalInt()
        let year: Int? = reader.optionalInt()
        let genre: String? = reader.optionalText()
        let sourceName: String? = reader.optionalText()
        let state: String = reader.text()
        let score: Double? = reader.optionalReal()
        let source: String? = reader.optionalText()
        let reason: String? = reader.optionalText()
        let recordingMBID: String? = reader.optionalText()
        let replayGain: ReplayGainValues = ReplayGainValues(
            trackGainDB: reader.optionalReal(),
            trackPeak: reader.optionalReal(),
            albumGainDB: reader.optionalReal(),
            albumPeak: reader.optionalReal()
        )
        let itunnorm: Double? = reader.optionalReal()
        let addedAt: Int64 = reader.integer()
        let updatedAt: Int64 = reader.integer()
        let sourceFolder: String? = reader.optionalText()
        let releaseGroupMBID: String? = reader.optionalText()
        let coverFile: String? = reader.optionalText()
        let artistKey: String = reader.text()
        // An unknown state can only come from a damaged file (a newer app's database is refused at open):
        // surface the track in the Inbox instead of failing the whole list.
        let recognition: RecognitionState =
            RecognitionState(state: state, score: score, source: source, reason: reason)
            ?? RecognitionState.inbox(reason: .unreadable)
        return TrackRecord(
            id: id, contentHash: contentHash, fileExtension: fileExtension, byteSize: byteSize,
            durationMs: durationMs, sampleRate: sampleRate, channels: channels, codec: codec,
            title: title, titleKey: titleKey, version: version, artists: [],
            albumID: albumID, albumTitle: albumTitle, trackNumber: trackNumber, discNumber: discNumber,
            year: year, genre: genre, sourceName: sourceName, recognition: recognition,
            recordingMBID: recordingMBID, replayGain: replayGain, itunnormGainDB: itunnorm,
            addedAt: addedAt, updatedAt: updatedAt, sourceFolder: sourceFolder,
            releaseGroupMBID: releaseGroupMBID, coverFile: coverFile, artistKey: artistKey)
    }

    func trackID(contentHash: String) throws -> Int64? {
        let found: [Int64] = try query("SELECT id FROM track WHERE content_hash = ?", [.text(contentHash)]) {
            (row: SQLiteStatement) -> Int64 in
            return row.columnInt64(at: 0)
        }
        return found.first
    }

    func loadTrack(id: Int64) throws -> TrackRecord? {
        let rows: [TrackRecord] = try query(
            "SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom) WHERE t.id = ?",
            [.integer(id)]
        ) { (row: SQLiteStatement) -> TrackRecord in
            return LibraryStore.decodeTrack(row)
        }
        return try attachArtists(rows).first
    }

    /// Fills `artists` of each record (one small indexed query per track, same prepared statement).
    func attachArtists(_ rows: [TrackRecord]) throws -> [TrackRecord] {
        var result: [TrackRecord] = rows
        for index in result.indices {
            result[index].artists = try query(
                """
                SELECT ta.artist_id, a.name, ta.role, ta.position
                FROM track_artist ta JOIN artist a ON a.id = ta.artist_id
                WHERE ta.track_id = ? ORDER BY ta.position
                """,
                [.integer(result[index].id)]
            ) { (row: SQLiteStatement) -> TrackArtist in
                var reader: RowReader = RowReader(statement: row)
                let artistID: Int64 = reader.integer()
                let name: String = reader.text()
                let roleText: String = reader.text()
                let position: Int = Int(clamping: reader.integer())
                return TrackArtist(
                    artistID: artistID, name: name, role: ArtistRole(rawValue: roleText) ?? .primary, position: position)
            }
        }
        return result
    }

    // MARK: - Statement plumbing

    enum Argument {
        case integer(Int64)
        case real(Double)
        case text(String)
        case blob(Data)
        case null

        static func optionalInteger(_ value: Int64?) -> Argument {
            if let value: Int64 = value { return .integer(value) }
            return .null
        }

        static func optionalInt(_ value: Int?) -> Argument {
            if let value: Int = value { return .integer(Int64(value)) }
            return .null
        }

        static func optionalReal(_ value: Double?) -> Argument {
            if let value: Double = value, value.isFinite { return .real(value) }
            return .null
        }

        static func optionalBlob(_ value: Data?) -> Argument {
            if let value: Data = value { return .blob(value) }
            return .null
        }

        static func optionalText(_ value: String?) -> Argument {
            if let value: String = value { return .text(value) }
            return .null
        }
    }

    /// Positional reader over the columns of the current row.
    struct RowReader {
        let statement: SQLiteStatement
        var index: Int = 0

        init(statement: SQLiteStatement) {
            self.statement = statement
        }

        mutating func integer() -> Int64 {
            defer { index += 1 }
            return statement.columnInt64(at: index)
        }

        mutating func optionalInteger() -> Int64? {
            defer { index += 1 }
            return statement.isNull(at: index) ? nil : statement.columnInt64(at: index)
        }

        mutating func optionalInt() -> Int? {
            defer { index += 1 }
            return statement.isNull(at: index) ? nil : Int(clamping: statement.columnInt64(at: index))
        }

        mutating func optionalReal() -> Double? {
            defer { index += 1 }
            return statement.isNull(at: index) ? nil : statement.columnDouble(at: index)
        }

        mutating func text() -> String {
            defer { index += 1 }
            return statement.columnText(at: index) ?? ""
        }

        mutating func optionalText() -> String? {
            defer { index += 1 }
            return statement.columnText(at: index)
        }
    }

    /// The prepared statement for `sql` with `arguments` bound (1-based), reset and cleared first.
    private func bound(_ sql: String, _ arguments: [Argument]) throws -> SQLiteStatement {
        let statement: SQLiteStatement
        if let cached: SQLiteStatement = statements[sql] {
            statement = cached
            statement.reset()
            statement.clearBindings()
        } else {
            statement = try connection.prepare(sql)
            statements[sql] = statement
        }
        for (offset, argument) in arguments.enumerated() {
            let position: Int = offset + 1
            switch argument {
            case .integer(let value): try statement.bindInt64(value, at: position)
            case .real(let value): try statement.bindDouble(value, at: position)
            case .text(let value): try statement.bindText(value, at: position)
            case .blob(let value): try statement.bindBlob(value, at: position)
            case .null: try statement.bindNull(at: position)
            }
        }
        return statement
    }

    /// Runs a write to completion and returns the number of rows it changed.
    func run(_ sql: String, _ arguments: [Argument] = []) throws -> Int {
        let statement: SQLiteStatement = try bound(sql, arguments)
        defer { statement.reset() }
        while try statement.step() {}
        return connection.changes
    }

    /// Runs a read and maps every row. `map` must not run another query on the same SQL text.
    func query<T>(
        _ sql: String,
        _ arguments: [Argument] = [],
        _ map: (SQLiteStatement) throws -> T
    ) throws -> [T] {
        let statement: SQLiteStatement = try bound(sql, arguments)
        defer { statement.reset() }
        var result: [T] = []
        while try statement.step() {
            result.append(try map(statement))
        }
        return result
    }

    static func clamp(_ value: Int, _ low: Int, _ high: Int) -> Int {
        return min(max(value, low), high)
    }
}
