import Foundation
import SonanceCore

/// The recognition side of the library (slice 4.3b, ADR 0031 #5 and #6): the queue of tracks that wait for a lookup,
/// applying a verdict in one transaction, the candidates and aliases of the review list, and the provider response
/// cache. Same rules as the rest of the store: one writer, every write one transaction, nothing here logs or throws a
/// title, an artist or a file name.
extension LibraryStore {
    /// Candidates kept per track (the Core scorer keeps 5; this is a hard cap against a bad caller).
    static let maxStoredCandidates: Int = 20

    /// Largest response body the cache stores (a MusicBrainz page is a few tens of KiB).
    static let maxCachedBodyBytes: Int = 4 * 1024 * 1024

    // MARK: - Queue

    /// Tracks in `pending` that are due (`rec_next_at` empty or not after `now`), oldest import first, up to `limit`
    /// (1...5000).
    public func pendingRecognition(now: Int64, limit: Int) throws -> [RecognitionWorkItem] {
        let size: Int = LibraryStore.clamp(limit, 1, 5000)
        return try query(
            """
            SELECT id, source_name, duration_ms, source_folder, rec_attempts FROM track
            WHERE rec_state = 'pending' AND (rec_next_at IS NULL OR rec_next_at <= ?)
            ORDER BY added_at, id LIMIT ?
            """,
            [.integer(now), .integer(Int64(size))]
        ) { (row: SQLiteStatement) -> RecognitionWorkItem in
            var reader: RowReader = RowReader(statement: row)
            let trackID: Int64 = reader.integer()
            let sourceName: String? = reader.optionalText()
            let durationMs: Int? = reader.optionalInt()
            let sourceFolder: String? = reader.optionalText()
            let attempts: Int = Int(clamping: reader.integer())
            return RecognitionWorkItem(
                trackID: trackID, sourceName: sourceName, durationMs: durationMs, sourceFolder: sourceFolder,
                attempts: attempts)
        }
    }

    /// A provider was busy: the track stays `pending`, is skipped by `pendingRecognition` until `until` (ms) and its
    /// attempt counter goes up. Throws `LibraryError.notFound` for an unknown track.
    public func deferRecognition(trackID: Int64, until: Int64) throws {
        let changed: Int = try run(
            "UPDATE track SET rec_attempts = rec_attempts + 1, rec_next_at = ? WHERE id = ?",
            [.integer(until), .integer(trackID)]
        )
        if changed == 0 { throw LibraryError.notFound }
    }

    /// The earliest retry time (ms) of a `pending` track, or of a `tagged` track still to enrich, waiting after `now`;
    /// nil when none waits. The recognizer wakes up then instead of waiting for the next foreground.
    public func nextRecognitionDue(after now: Int64) throws -> Int64? {
        let rows: [Int64?] = try query(
            """
            SELECT min(rec_next_at) FROM track
            WHERE (rec_state = 'pending' OR (rec_state = 'tagged' AND enriched_at IS NULL)) AND rec_next_at > ?
            """,
            [.integer(now)]
        ) { (row: SQLiteStatement) -> Int64? in
            var reader: RowReader = RowReader(statement: row)
            return reader.optionalInteger()
        }
        return rows.first ?? nil
    }

    // MARK: - Enrichment (ADR 0034 #5)

    /// `tagged` tracks never enriched, due now, whose album is missing or has neither a cover file nor a palette;
    /// oldest first. `coverArt` false (the Cover Art Archive switch is off) leaves out the tracks whose album already
    /// has a release group: only a cover is missing there, and they wait for the switch.
    public func pendingEnrichment(now: Int64, limit: Int, coverArt: Bool = true) throws -> [EnrichmentWorkItem] {
        let size: Int = LibraryStore.clamp(limit, 1, 5000)
        return try query(
            """
            SELECT t.id, t.title, COALESCE((
                       SELECT a.name FROM track_artist ta JOIN artist a ON a.id = ta.artist_id
                       WHERE ta.track_id = t.id ORDER BY ta.position LIMIT 1
                   ), ''),
                   al.title, al.mbid, t.duration_ms, t.recording_mbid, t.isrc, t.rec_attempts
            FROM track t LEFT JOIN album al ON al.id = t.album_id
            WHERE t.rec_state = 'tagged' AND t.enriched_at IS NULL
              AND (t.rec_next_at IS NULL OR t.rec_next_at <= ?)
              AND (t.album_id IS NULL OR (al.cover_file IS NULL AND al.palette IS NULL))
              AND (? = 1 OR al.mbid IS NULL)
            ORDER BY t.added_at, t.id LIMIT ?
            """,
            [.integer(now), .integer(coverArt ? 1 : 0), .integer(Int64(size))]
        ) { (row: SQLiteStatement) -> EnrichmentWorkItem in
            var reader: RowReader = RowReader(statement: row)
            let trackID: Int64 = reader.integer()
            let title: String = reader.text()
            let artist: String = reader.text()
            let albumTitle: String? = reader.optionalText()
            let groupID: String? = reader.optionalText()
            let durationMs: Int? = reader.optionalInt()
            let recordingMBID: String? = reader.optionalText()
            let isrc: String? = reader.optionalText()
            let attempts: Int = Int(clamping: reader.integer())
            return EnrichmentWorkItem(
                trackID: trackID, title: title, artist: artist, albumTitle: albumTitle, albumReleaseGroupMBID: groupID,
                durationMs: durationMs, recordingMBID: recordingMBID, isrc: isrc, attempts: attempts)
        }
    }

    /// Fills what a tagged track lacks from an enrichment, in one transaction: the album (title and album artist,
    /// found or created like an import) only when the track has none, `album.mbid` when the album has none, the
    /// recording ID when the track has none, the year when missing. Title, credits, version and state are kept;
    /// `enriched_at` is set and the back-off cleared. Throws `LibraryError.notFound` for an unknown track. Nil, and nothing
    /// written, when the track is no longer `tagged`: the user edited it while its lookup ran.
    @discardableResult
    public func applyEnrichment(trackID: Int64, fill: EnrichmentFill) throws -> TrackRecord? {
        guard let track: TrackRecord = try loadTrack(id: trackID) else { throw LibraryError.notFound }
        guard track.recognition == .tagged else { return nil }
        let now: Int64 = clock()
        let credits: [ArtistCredit] = track.artists.map { (artist: TrackArtist) -> ArtistCredit in
            return ArtistCredit(name: artist.name, role: artist.role)
        }
        let newAlbum: String? = track.albumID == nil ? LibraryStore.nonEmpty(fill.albumTitle) : nil
        let match: AppliedMatch = AppliedMatch(
            title: track.title, version: track.version, artists: credits, albumTitle: newAlbum,
            albumArtist: newAlbum == nil ? nil : fill.albumArtist, year: fill.year,
            recordingMBID: track.recordingMBID ?? fill.recordingMBID, releaseGroupMBID: fill.releaseGroupMBID)
        try connection.transaction { () throws -> Void in
            let before: Neighbours = try self.neighbours(ofTrack: trackID)
            guard before.exists else { throw LibraryError.notFound }
            try self.writeMatch(match, trackID: trackID, currentAlbumID: before.albumID, now: now)
            _ = try self.run(
                "UPDATE track SET enriched_at = ?, rec_next_at = NULL, updated_at = ? WHERE id = ?",
                [.integer(now), .integer(now), .integer(trackID)]
            )
            try self.refreshSearchRow(trackID: trackID)
            try self.removeOrphans(before, renamedOn: trackID)
        }
        guard let record: TrackRecord = try loadTrack(id: trackID) else { throw LibraryError.notFound }
        return record
    }

    /// A provider was busy during the enrichment of a tagged track (the search, or the cover after an applied fill):
    /// the track is open again (`enriched_at` NULL), skipped until `until` (ms), and its attempt counter goes up.
    /// Throws `LibraryError.notFound` for an unknown track.
    public func deferEnrichment(trackID: Int64, until: Int64) throws {
        let changed: Int = try run(
            "UPDATE track SET enriched_at = NULL, rec_attempts = rec_attempts + 1, rec_next_at = ? WHERE id = ?",
            [.integer(until), .integer(trackID)]
        )
        if changed == 0 { throw LibraryError.notFound }
    }

    /// The run left the foreground while the cover of an enriched track was loading: the track is open again
    /// (`enriched_at` NULL) with no attempt counted and no wait. No-op for an unknown track.
    public func reopenEnrichment(trackID: Int64) throws {
        _ = try run("UPDATE track SET enriched_at = NULL WHERE id = ?", [.integer(trackID)])
    }

    /// The lookup of a tagged track is over without anything to fill (not found, nothing to choose, given up).
    /// Throws `LibraryError.notFound` for an unknown track.
    public func markEnriched(trackID: Int64) throws {
        let changed: Int = try run(
            "UPDATE track SET enriched_at = ?, rec_next_at = NULL WHERE id = ?", [.integer(clock()), .integer(trackID)])
        if changed == 0 { throw LibraryError.notFound }
    }

    // MARK: - Apply

    /// Writes a recognition verdict in one transaction and returns the updated track.
    ///
    /// With a `match`: the title (kept when the match title is empty), version and recording id are replaced (a nil
    /// version or id clears the old value, it described the previous reading); the credits are replaced (kept when
    /// the match has none); the album is found or created by (album title, album artist or first artist)
    /// and kept when `albumTitle` is nil; `album.mbid` takes `releaseGroupMBID` when the album has none; the year
    /// fills a missing year (a tagged year is never overwritten). Albums and artists the track leaves are removed
    /// when nothing else uses them, and the full-text row is rewritten.
    ///
    /// Always: `rec_state`, score, source and reason come from `state`, `rec_next_at` is cleared and the stored
    /// candidates are replaced by `candidates` (at most 20, by rank). `confirmation` is kept for `userConfirmed` only. Throws `LibraryError.notFound` for an unknown
    /// track (nothing is written).
    ///
    @discardableResult
    public func applyRecognition(
        trackID: Int64,
        state: RecognitionState,
        match: AppliedMatch?,
        candidates: [StoredCandidate],
        confirmation: RecognitionConfirmation? = nil
    ) throws -> TrackRecord {
        let stored: TrackRecord? = try apply(
            trackID: trackID, state: state, match: match, candidates: candidates, confirmation: confirmation,
            onlyIfPending: false)
        guard let record: TrackRecord = stored else { throw LibraryError.notFound }
        return record
    }

    /// The background recognizer's write: same as `applyRecognition`, but nothing is written, and the result is
    /// false, when the track is no longer `pending` (the user confirmed it while its lookup ran).
    @discardableResult
    public func applyRecognitionIfPending(
        trackID: Int64,
        state: RecognitionState,
        match: AppliedMatch?,
        candidates: [StoredCandidate],
        confirmation: RecognitionConfirmation? = nil
    ) throws -> Bool {
        return try apply(
            trackID: trackID, state: state, match: match, candidates: candidates, confirmation: confirmation,
            onlyIfPending: true) != nil
    }

    private func apply(
        trackID: Int64,
        state: RecognitionState,
        match: AppliedMatch?,
        candidates: [StoredCandidate],
        confirmation: RecognitionConfirmation?,
        onlyIfPending: Bool
    ) throws -> TrackRecord? {
        let now: Int64 = clock()
        let row: RecognitionRow = state.row
        var skipped: Bool = false
        try connection.transaction { () throws -> Void in
            let before: Neighbours = try self.neighbours(ofTrack: trackID)
            guard before.exists else { throw LibraryError.notFound }
            if onlyIfPending {
                let states: [String] = try self.query(
                    "SELECT rec_state FROM track WHERE id = ?", [.integer(trackID)]
                ) { (row: SQLiteStatement) -> String in
                    var reader: RowReader = RowReader(statement: row)
                    return reader.text()
                }
                if states.first != "pending" {
                    skipped = true
                    return
                }
            }
            if let applied: AppliedMatch = match {
                try self.writeMatch(applied, trackID: trackID, currentAlbumID: before.albumID, now: now)
            }
            _ = try self.run(
                """
                UPDATE track SET rec_state = ?, rec_score = ?, rec_source = ?, rec_reason = ?, rec_next_at = NULL,
                    confirmed_by = ?, updated_at = ?
                WHERE id = ?
                """,
                [
                    .text(row.state), .optionalReal(row.score), .optionalText(row.source), .optionalText(row.reason),
                    .optionalText(state.kind == .userConfirmed ? confirmation?.rawValue : nil),
                    .integer(now), .integer(trackID),
                ]
            )
            try self.replaceCandidates(trackID: trackID, candidates: candidates)
            if match != nil {
                try self.refreshSearchRow(trackID: trackID)
                try self.removeOrphans(before, renamedOn: trackID)
            }
        }
        if skipped { return nil }
        guard let record: TrackRecord = try loadTrack(id: trackID) else { throw LibraryError.notFound }
        return record
    }

    static func nonEmpty(_ text: String?) -> String? {
        guard let value: String = text?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    func writeMatch(_ match: AppliedMatch, trackID: Int64, currentAlbumID: Int64?, now: Int64) throws {
        let title: String = match.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let credits: [CleanCredit] = LibraryStore.cleanCredits(match.artists)
        var albumRef: AlbumRef? = nil
        if let albumTitle: String = LibraryStore.nonEmpty(match.albumTitle), !SearchKey.make(albumTitle).isEmpty {
            albumRef = AlbumRef(title: albumTitle, artist: match.albumArtist)
        }
        let resolved: Resolved = try resolve(credits: credits, album: albumRef, year: match.year, now: now)
        if !title.isEmpty {
            _ = try run(
                "UPDATE track SET title = ?, title_key = ? WHERE id = ?",
                [.text(title), .text(SearchKey.make(title)), .integer(trackID)]
            )
        }
        _ = try run(
            "UPDATE track SET version = ?, recording_mbid = ?, year = COALESCE(year, ?), updated_at = ? WHERE id = ?",
            [
                .optionalText(LibraryStore.nonEmpty(match.version)),
                .optionalText(LibraryStore.nonEmpty(match.recordingMBID)),
                .optionalInt(match.year), .integer(now), .integer(trackID),
            ]
        )
        if let albumID: Int64 = resolved.albumID {
            _ = try run("UPDATE track SET album_id = ? WHERE id = ?", [.integer(albumID), .integer(trackID)])
        }
        if !credits.isEmpty {
            _ = try run("DELETE FROM track_artist WHERE track_id = ?", [.integer(trackID)])
            try writeCredits(trackID: trackID, credits: credits, artistIDs: resolved.artistIDs)
            try writeArtistKey(trackID: trackID, credits: credits)
        }
        if let albumID: Int64 = resolved.albumID ?? currentAlbumID {
            if let groupID: String = LibraryStore.nonEmpty(match.releaseGroupMBID) {
                _ = try run(
                    "UPDATE album SET mbid = ? WHERE id = ? AND mbid IS NULL", [.text(groupID), .integer(albumID)])
            }
            if let year: Int = match.year {
                _ = try run(
                    "UPDATE album SET year = ? WHERE id = ? AND year IS NULL", [.integer(Int64(year)), .integer(albumID)])
            }
        }
    }

    private func replaceCandidates(trackID: Int64, candidates: [StoredCandidate]) throws {
        _ = try run("DELETE FROM recognition_candidate WHERE track_id = ?", [.integer(trackID)])
        // The first candidate of a repeated rank wins; then rank order, capped.
        var seenRanks: Set<Int> = []
        var unique: [StoredCandidate] = []
        for candidate: StoredCandidate in candidates where !seenRanks.contains(candidate.rank) {
            seenRanks.insert(candidate.rank)
            unique.append(candidate)
        }
        let ordered: [StoredCandidate] = unique.sorted(by: { (a: StoredCandidate, b: StoredCandidate) -> Bool in
            return a.rank < b.rank
        })
        var written: Int = 0
        for candidate: StoredCandidate in ordered {
            if written >= LibraryStore.maxStoredCandidates { break }
            _ = try run(
                """
                INSERT OR REPLACE INTO recognition_candidate (
                    track_id, rank, source, title, artist, all_artists, album, album_artist, year,
                    recording_mbid, release_group_mbid, length_ms, score, guests
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                [
                    .integer(trackID), .integer(Int64(candidate.rank)), .text(candidate.source), .text(candidate.title),
                    .text(candidate.artist), .text(ArtistListCodec.join(candidate.allArtists)),
                    .optionalText(candidate.album), .optionalText(candidate.albumArtist), .optionalInt(candidate.year),
                    .optionalText(candidate.recordingMBID), .optionalText(candidate.releaseGroupMBID),
                    .optionalInt(candidate.lengthMs), .real(candidate.score.isFinite ? candidate.score : 0),
                    .optionalText(candidate.guests.isEmpty ? nil : ArtistListCodec.join(candidate.guests)),
                ]
            )
            written += 1
        }
    }

    /// The stored candidates of a track, best (rank 0) first.
    public func recognitionCandidates(trackID: Int64) throws -> [StoredCandidate] {
        return try query(
            """
            SELECT rank, source, title, artist, all_artists, album, album_artist, year, recording_mbid,
                   release_group_mbid, length_ms, score, guests
            FROM recognition_candidate WHERE track_id = ? ORDER BY rank
            """,
            [.integer(trackID)]
        ) { (row: SQLiteStatement) -> StoredCandidate in
            var reader: RowReader = RowReader(statement: row)
            let rank: Int = Int(clamping: reader.integer())
            let source: String = reader.text()
            let title: String = reader.text()
            let artist: String = reader.text()
            let allArtists: [String] = ArtistListCodec.split(reader.text())
            let album: String? = reader.optionalText()
            let albumArtist: String? = reader.optionalText()
            let year: Int? = reader.optionalInt()
            let recordingMBID: String? = reader.optionalText()
            let releaseGroupMBID: String? = reader.optionalText()
            let lengthMs: Int? = reader.optionalInt()
            let score: Double = reader.optionalReal() ?? 0
            let guests: [String] = ArtistListCodec.split(reader.optionalText() ?? "")
            return StoredCandidate(
                rank: rank, source: source, title: title, artist: artist, allArtists: allArtists, album: album,
                albumArtist: albumArtist, year: year, recordingMBID: recordingMBID,
                releaseGroupMBID: releaseGroupMBID, lengthMs: lengthMs, score: score, guests: guests)
        }
    }

    // MARK: - Review lists

    /// One page of the tracks that need a look ("Da rivedere": `inbox` and `to_verify`), newest import first.
    /// `cursor` comes from a previous page (nil: from the start); `limit` is 1...5000.
    public func reviewTracks(after cursor: TrackPageCursor?, limit: Int) throws -> TrackPage {
        let size: Int = LibraryStore.clamp(limit, 1, 5000)
        var sql: String = "SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom) WHERE t.rec_state IN ('inbox', 'to_verify')"
        var arguments: [Argument] = []
        if let position: TrackPageCursor = cursor {
            guard position.sort == .recentlyAdded else { throw LibraryError.invalidCursor }
            sql += " AND (t.added_at, t.id) < (?, ?)"
            arguments = [.integer(position.number), .integer(position.id)]
        }
        sql += " ORDER BY t.added_at DESC, t.id DESC LIMIT ?"
        arguments.append(.integer(Int64(size) + 1))  // one extra row tells whether another page exists
        var rows: [TrackRecord] = try query(sql, arguments) { (row: SQLiteStatement) -> TrackRecord in
            return LibraryStore.decodeTrack(row)
        }
        var next: TrackPageCursor? = nil
        if rows.count > size {
            rows.removeLast(rows.count - size)
            if let last: TrackRecord = rows.last {
                next = TrackPageCursor(sort: .recentlyAdded, textKey: last.titleKey, number: last.addedAt, id: last.id)
            }
        }
        return TrackPage(rows: try attachArtists(rows), next: next)
    }

    /// Tracks imported from `folder` ("" is the top level of a source) whose state is one of `states`, oldest import
    /// first, up to `limit` (1...100,000). Used by "applica alla cartella".
    public func tracks(inSourceFolder folder: String, states: [RecognitionKind], limit: Int = 5000) throws -> [TrackRecord] {
        var unique: [RecognitionKind] = []
        for kind: RecognitionKind in states where !unique.contains(kind) {
            unique.append(kind)
        }
        if unique.isEmpty { return [] }
        let size: Int = LibraryStore.clamp(limit, 1, 100_000)
        let list: String = unique.map { (kind: RecognitionKind) -> String in
            return "'\(kind.rawValue)'"
        }.joined(separator: ", ")
        return try trackRows(
            """
            SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom)
            WHERE t.source_folder = ? AND t.rec_state IN (\(list))
            ORDER BY t.added_at, t.id LIMIT ?
            """,
            [.text(folder), .integer(Int64(size))]
        )
    }

    // MARK: - Aliases

    /// The remembered choice for a name key, nil when none.
    public func alias(nameKey: String) throws -> NameAlias? {
        let rows: [NameAlias] = try query(
            """
            SELECT name_key, artist, all_artists, title, version, album, album_artist, recording_mbid,
                   release_group_mbid, created_at, roles
            FROM name_alias WHERE name_key = ?
            """,
            [.text(nameKey)]
        ) { (row: SQLiteStatement) -> NameAlias in
            var reader: RowReader = RowReader(statement: row)
            let key: String = reader.text()
            let artist: String = reader.text()
            let allArtists: [String] = ArtistListCodec.split(reader.text())
            let title: String = reader.text()
            let version: String? = reader.optionalText()
            let album: String? = reader.optionalText()
            let albumArtist: String? = reader.optionalText()
            let recordingMBID: String? = reader.optionalText()
            let releaseGroupMBID: String? = reader.optionalText()
            let createdAt: Int64 = reader.integer()
            let roles: [ArtistRole] = ArtistListCodec.split(reader.optionalText() ?? "").map {
                (text: String) -> ArtistRole in ArtistRole(rawValue: text) ?? ArtistRole.primary
            }
            return NameAlias(
                nameKey: key, artist: artist, allArtists: allArtists, title: title, version: version, album: album,
                albumArtist: albumArtist, recordingMBID: recordingMBID, releaseGroupMBID: releaseGroupMBID,
                createdAt: createdAt, roles: roles)
        }
        return rows.first
    }

    /// Inserts or replaces the choice stored under `alias.nameKey` ("ricorda questa scelta"); `createdAt` is the
    /// store clock. An alias with an empty key or an empty title or artist is refused: returns false, nothing stored.
    @discardableResult
    public func saveAlias(_ alias: NameAlias) throws -> Bool {
        let title: String = alias.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let artist: String = alias.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if alias.nameKey.isEmpty || title.isEmpty || artist.isEmpty { return false }
        // The blank names are not stored: neither are their roles, or the others would move by one.
        var names: [String] = []
        var roles: [String] = []
        for (index, name) in alias.allArtists.enumerated() where !ArtistListCodec.join([name]).isEmpty {
            names.append(name)
            let known: Bool = !roles.isEmpty && alias.roles.indices.contains(index)
            roles.append(known ? alias.roles[index].rawValue : ArtistRole.primary.rawValue)
        }
        if names.isEmpty { names = [artist] }
        let hasRoles: Bool = !alias.roles.isEmpty && !roles.isEmpty
        _ = try run(
            """
            INSERT OR REPLACE INTO name_alias (
                name_key, artist, all_artists, title, version, album, album_artist, recording_mbid,
                release_group_mbid, created_at, roles
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(alias.nameKey), .text(artist), .text(ArtistListCodec.join(names)), .text(title),
                .optionalText(alias.version), .optionalText(alias.album), .optionalText(alias.albumArtist),
                .optionalText(alias.recordingMBID), .optionalText(alias.releaseGroupMBID), .integer(clock()),
                .optionalText(hasRoles ? ArtistListCodec.join(roles) : nil),
            ]
        )
        return true
    }

    /// Forgets a remembered choice. Returns false when there was none.
    /// Test support.
    @discardableResult
    public func deleteAlias(nameKey: String) throws -> Bool {
        return try run("DELETE FROM name_alias WHERE name_key = ?", [.text(nameKey)]) > 0
    }

    // MARK: - Metadata cache

    /// The cached answer for a request, nil when absent or expired (`expires_at <= now`).
    public func cachedResponse(provider: String, requestKey: String, now: Int64) throws -> CachedResponse? {
        let rows: [CachedResponse?] = try query(
            """
            SELECT status, body, expires_at FROM metadata_cache
            WHERE provider = ? AND request_key = ? AND expires_at > ?
            """,
            [.text(provider), .text(requestKey), .integer(now)]
        ) { (row: SQLiteStatement) -> CachedResponse? in
            let statusText: String = row.columnText(at: 0) ?? ""
            let body: Data? = row.columnBlob(at: 1)
            let expires: Int64 = row.columnInt64(at: 2)
            guard let status: MetadataCacheStatus = MetadataCacheStatus(rawValue: statusText) else { return nil }
            return CachedResponse(status: status, body: status == .hit ? body : nil, expiresAt: expires)
        }
        for entry: CachedResponse? in rows {
            if let found: CachedResponse = entry { return found }
        }
        return nil
    }

    /// Stores (replacing any older row) the answer of a request until `now + ttlMs`. A miss stores no body. Returns
    /// false, storing nothing, for an empty provider or key or a body over 4 MiB.
    @discardableResult
    public func storeResponse(
        provider: String,
        requestKey: String,
        status: MetadataCacheStatus,
        body: Data?,
        now: Int64,
        ttlMs: Int64
    ) throws -> Bool {
        if provider.isEmpty || requestKey.isEmpty { return false }
        if let data: Data = body, data.count > LibraryStore.maxCachedBodyBytes { return false }
        let sum: (partialValue: Int64, overflow: Bool) = now.addingReportingOverflow(max(0, ttlMs))
        let expiresAt: Int64 = sum.overflow ? Int64.max : sum.partialValue
        let stored: Data? = status == .hit ? body : nil
        _ = try run(
            """
            INSERT OR REPLACE INTO metadata_cache (provider, request_key, status, body, fetched_at, expires_at)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            [
                .text(provider), .text(requestKey), .text(status.rawValue), .optionalBlob(stored), .integer(now),
                .integer(expiresAt),
            ]
        )
        return true
    }

    /// Deletes the rows that expired at or before `now`. Returns how many.
    @discardableResult
    public func pruneMetadataCache(now: Int64) throws -> Int {
        return try run("DELETE FROM metadata_cache WHERE expires_at <= ?", [.integer(now)])
    }

    // MARK: - Covers

    /// Sets (or, with nil, clears) the cover file name of an album. Throws `LibraryError.notFound` for an unknown album.
    public func setAlbumCover(albumID: Int64, fileName: String?) throws {
        let changed: Int = try run(
            "UPDATE album SET cover_file = ? WHERE id = ?", [.optionalText(fileName), .integer(albumID)])
        if changed == 0 { throw LibraryError.notFound }
    }

    /// Gives an album a downloaded cover and, when there is one, its palette, only while its cover is still `current` (nil:
    /// none): one the user chose during the download stays. False, with nothing written, otherwise.
    public func setDownloadedCover(
        albumID: Int64, fileName: String, palette: PressingPalette?, replacing current: String?
    ) throws -> Bool {
        let encoded: String? = palette.map { (palette: PressingPalette) -> String in PaletteCodec.encode(palette) }
        let changed: Int = try run(
            "UPDATE album SET cover_file = ?, palette = COALESCE(?, palette) WHERE id = ? AND cover_file IS ?",
            [.text(fileName), .optionalText(encoded), .integer(albumID), .optionalText(current)])
        return changed > 0
    }

    /// Every cover file name an album still points at (the app deletes the other files in `Covers/`).
    public func albumCoverFiles() throws -> Set<String> {
        let names: [String] = try query("SELECT cover_file FROM album WHERE cover_file IS NOT NULL") {
            (row: SQLiteStatement) -> String in
            var reader: RowReader = RowReader(statement: row)
            return reader.text()
        }
        return Set(names)
    }

    /// What the cover and palette steps need to know about an album; nil for an unknown album.
    public func albumCoverInfo(albumID: Int64) throws -> AlbumCoverInfo? {
        let rows: [AlbumCoverInfo] = try query(
            "SELECT mbid, cover_file, palette IS NOT NULL FROM album WHERE id = ?",
            [.integer(albumID)]
        ) { (row: SQLiteStatement) -> AlbumCoverInfo in
            var reader: RowReader = RowReader(statement: row)
            let groupID: String? = reader.optionalText()
            let file: String? = reader.optionalText()
            let hasPalette: Bool = reader.integer() != 0
            return AlbumCoverInfo(releaseGroupMBID: groupID, coverFile: file, hasPalette: hasPalette)
        }
        return rows.first
    }

    // MARK: - Counts

    /// Tracks per recognition state (Diagnostics). `now` splits `pending` into due and waiting for a busy provider.
    /// A row with an unknown state is not counted.
    public func recognitionCounts(now: Int64) throws -> RecognitionCounts {
        let rows: [(String, Int64, Int)] = try query(
            """
            SELECT rec_state, waiting, count(*) FROM (
                SELECT rec_state,
                       CASE WHEN rec_next_at IS NOT NULL AND rec_next_at > ? THEN 1 ELSE 0 END AS waiting
                FROM track
            ) GROUP BY rec_state, waiting
            """,
            [.integer(now)]
        ) { (row: SQLiteStatement) -> (String, Int64, Int) in
            return (row.columnText(at: 0) ?? "", row.columnInt64(at: 1), Int(clamping: row.columnInt64(at: 2)))
        }
        var counts: RecognitionCounts = RecognitionCounts()
        for (stateText, waiting, number) in rows {
            guard let kind: RecognitionKind = RecognitionKind(rawValue: stateText) else { continue }
            switch kind {
            case .pending:
                if waiting != 0 {
                    counts.pendingWaiting += number
                } else {
                    counts.pendingReady += number
                }
            case .tagged: counts.tagged += number
            case .autoAccepted: counts.autoAccepted += number
            case .toVerify: counts.toVerify += number
            case .inbox: counts.inbox += number
            case .userConfirmed: counts.userConfirmed += number
            }
        }
        let confirmed: [(String, Int)] = try query(
            """
            SELECT confirmed_by, count(*) FROM track
            WHERE rec_state = 'user_confirmed' AND confirmed_by IS NOT NULL GROUP BY confirmed_by
            """
        ) { (row: SQLiteStatement) -> (String, Int) in
            return (row.columnText(at: 0) ?? "", Int(clamping: row.columnInt64(at: 1)))
        }
        for (text, number) in confirmed {
            guard let kind: RecognitionConfirmation = RecognitionConfirmation(rawValue: text) else { continue }
            counts.confirmedBy[kind] = number
        }
        return counts
    }
}
