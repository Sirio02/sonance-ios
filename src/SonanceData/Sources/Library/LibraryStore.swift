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
    var statements: [String: SQLiteStatement] = [:]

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
        return try trackRows(sql, [.text(match), .integer(Int64(size))])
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
        return try trackRows(sql, [.integer(Int64(size))])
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

    // MARK: - Loading

    static let trackColumns: String = """
        t.id, t.content_hash, t.file_ext, t.byte_size, t.duration_ms, t.sample_rate, t.channels, t.codec, \
        t.title, t.title_key, t.version, t.album_id, al.title, t.track_no, t.disc_no, t.year, t.genre, t.source_name, \
        t.rec_state, t.rec_score, t.rec_source, t.rec_reason, t.recording_mbid, \
        t.rg_track_gain, t.rg_track_peak, t.rg_album_gain, t.rg_album_peak, t.itunnorm_gain_db, \
        t.added_at, t.updated_at, t.source_folder, al.mbid, al.cover_file, t.artist_key, al.palette, \
        t.trim_start_ms, t.trim_end_ms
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
        let albumPalette: PressingPalette? = reader.optionalText().flatMap { (text: String) -> PressingPalette? in
            PaletteCodec.decode(text)
        }
        let trimStartMs: Int? = reader.optionalInt()
        let trimEndMs: Int? = reader.optionalInt()
        // An unknown state can only come from a damaged file (a newer app's database is refused at open):
        // surface the track in the Inbox instead of failing the whole list.
        let recognition: RecognitionState =
            RecognitionState(state: state, score: score, source: source, reason: reason)
            ?? RecognitionState.inbox(reason: .unreadable)
        return TrackRecord(
            id: id, contentHash: contentHash, fileExtension: fileExtension, byteSize: byteSize,
            durationMs: durationMs, trim: TrackTrim(startMs: trimStartMs, endMs: trimEndMs),
            sampleRate: sampleRate, channels: channels, codec: codec,
            title: title, titleKey: titleKey, version: version, artists: [],
            albumID: albumID, albumTitle: albumTitle, trackNumber: trackNumber, discNumber: discNumber,
            year: year, genre: genre, sourceName: sourceName, recognition: recognition,
            recordingMBID: recordingMBID, replayGain: replayGain, itunnormGainDB: itunnorm,
            addedAt: addedAt, updatedAt: updatedAt, sourceFolder: sourceFolder,
            releaseGroupMBID: releaseGroupMBID, coverFile: coverFile, artistKey: artistKey,
            albumPalette: albumPalette)
    }

    func trackID(contentHash: String) throws -> Int64? {
        let found: [Int64] = try query("SELECT id FROM track WHERE content_hash = ?", [.text(contentHash)]) {
            (row: SQLiteStatement) -> Int64 in
            return row.columnInt64(at: 0)
        }
        return found.first
    }

    func loadTrack(id: Int64) throws -> TrackRecord? {
        return try trackRows(
            "SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom) WHERE t.id = ?", [.integer(id)]
        ).first
    }

    /// The tracks a query over `trackColumns` returns, with their credits attached (the query is a read of
    /// `trackColumns` + `trackFrom`, ordered as the caller needs).
    func trackRows(_ sql: String, _ arguments: [Argument] = []) throws -> [TrackRecord] {
        let rows: [TrackRecord] = try query(sql, arguments) { (row: SQLiteStatement) -> TrackRecord in
            return LibraryStore.decodeTrack(row)
        }
        return try attachArtists(rows)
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
}
