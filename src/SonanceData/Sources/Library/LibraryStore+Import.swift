import Foundation
import SonanceCore

/// The import queue of the library (slice 4.2, ADR 0030 #4 and #7): resumable batches of files, the partial-key
/// lookup, the Inbox of failed files and the compilation grouping at the end of a batch. Same rules as the rest of
/// the store: one writer, every write one transaction, nothing here logs or throws a path or a file name.
extension LibraryStore {
    // MARK: - Batches

    /// Creates a running batch and its items in one transaction (one prepared statement for every item, so 10,000
    /// files are a few tens of milliseconds). A repeated relative path is ignored. Items with a `failure` are stored
    /// as failed straight away. Returns the batch id.
    public func createImportBatch(
        sourceKind: ImportSourceKind,
        bookmark: Data?,
        items: [NewImportItem]
    ) throws -> Int64 {
        let now: Int64 = clock()
        return try connection.transaction { () throws -> Int64 in
            _ = try self.run(
                """
                INSERT INTO import_batch (source_kind, bookmark, state, created_at, updated_at)
                VALUES (?, ?, 'running', ?, ?)
                """,
                [.text(sourceKind.rawValue), .optionalBlob(bookmark), .integer(now), .integer(now)]
            )
            let batchID: Int64 = self.connection.lastInsertRowID
            for item: NewImportItem in items {
                let state: String = item.failure == nil ? ImportItemState.queued.rawValue : ImportItemState.failed.rawValue
                _ = try self.run(
                    """
                    INSERT OR IGNORE INTO import_item (batch_id, relative_path, byte_size, state, reason, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    [
                        .integer(batchID), .text(item.relativePath), .integer(max(0, item.byteSize)), .text(state),
                        .optionalText(item.failure?.rawValue), .integer(now),
                    ]
                )
            }
            return batchID
        }
    }

    public func setImportBatchState(batchID: Int64, _ state: ImportBatchState) throws {
        let changed: Int = try run(
            "UPDATE import_batch SET state = ?, updated_at = ? WHERE id = ?",
            [.text(state.rawValue), .integer(clock()), .integer(batchID)]
        )
        if changed == 0 { throw LibraryError.notFound }
    }

    /// Batches still marked running (also those with nothing left to process: they only need their end-of-batch
    /// work), oldest first. A batch whose stored source kind is unknown is left out.
    public func unfinishedImportBatches() throws -> [ImportBatchRecord] {
        let rows: [ImportBatchRecord?] = try query(
            """
            SELECT id, source_kind, bookmark, state, created_at, updated_at
            FROM import_batch WHERE state = 'running' ORDER BY id
            """
        ) { (row: SQLiteStatement) -> ImportBatchRecord? in
            var reader: RowReader = RowReader(statement: row)
            let id: Int64 = reader.integer()
            let kindText: String = reader.text()
            let bookmark: Data? = row.columnBlob(at: 2)
            reader.index += 1
            let stateText: String = reader.text()
            let created: Int64 = reader.integer()
            let updated: Int64 = reader.integer()
            guard let kind: ImportSourceKind = ImportSourceKind(rawValue: kindText) else { return nil }
            let state: ImportBatchState = ImportBatchState(rawValue: stateText) ?? ImportBatchState.running
            return ImportBatchRecord(
                id: id, sourceKind: kind, bookmark: bookmark, state: state, createdAt: created, updatedAt: updated)
        }
        return rows.compactMap { (record: ImportBatchRecord?) -> ImportBatchRecord? in record }
    }

    /// The items of a batch by state.
    public func importCounts(batchID: Int64) throws -> ImportCounts {
        let rows: [(String, String, Int)] = try query(
            "SELECT state, COALESCE(reason, ''), count(*) FROM import_item WHERE batch_id = ? GROUP BY state, reason",
            [.integer(batchID)]
        ) { (row: SQLiteStatement) -> (String, String, Int) in
            return (row.columnText(at: 0) ?? "", row.columnText(at: 1) ?? "", Int(clamping: row.columnInt64(at: 2)))
        }
        var counts: ImportCounts = ImportCounts()
        for (stateText, reasonText, number) in rows {
            switch ImportItemState(rawValue: stateText) ?? ImportItemState.failed {
            case .queued: counts.queued += number
            case .done: counts.done += number
            case .duplicate: counts.duplicate += number
            case .failed:
                counts.failed += number
                let reason: InboxReason = InboxReason(rawValue: reasonText) ?? InboxReason.unreadable
                counts.failedByReason[reason, default: 0] += number
            }
        }
        return counts
    }

    // MARK: - Items

    static let importItemColumns: String = """
        i.id, i.batch_id, b.source_kind, i.relative_path, i.byte_size, i.state, i.reason, i.track_id, \
        i.album_artist_tagged, i.updated_at
        """

    static let importItemFrom: String = "FROM import_item i JOIN import_batch b ON b.id = i.batch_id"

    static func decodeImportItem(_ row: SQLiteStatement) -> ImportItemRecord {
        var reader: RowReader = RowReader(statement: row)
        let id: Int64 = reader.integer()
        let batchID: Int64 = reader.integer()
        let kindText: String = reader.text()
        let path: String = reader.text()
        let size: Int64 = reader.integer()
        let stateText: String = reader.text()
        let reasonText: String? = reader.optionalText()
        let trackID: Int64? = reader.optionalInteger()
        let tagged: Int64 = reader.integer()
        let updated: Int64 = reader.integer()
        let state: ImportItemState = ImportItemState(rawValue: stateText) ?? ImportItemState.failed
        var reason: InboxReason? = nil
        if state == .failed {
            if let text: String = reasonText, let known: InboxReason = InboxReason(rawValue: text) {
                reason = known
            } else {
                reason = InboxReason.unreadable
            }
        }
        return ImportItemRecord(
            id: id, batchID: batchID, sourceKind: ImportSourceKind(rawValue: kindText), relativePath: path,
            byteSize: size, state: state, reason: reason, trackID: trackID, albumArtistTagged: tagged != 0,
            updatedAt: updated)
    }

    /// Up to `limit` (1...1000) queued items of a batch, in the order they were enqueued.
    public func nextQueuedImportItems(batchID: Int64, limit: Int) throws -> [ImportItemRecord] {
        let size: Int = LibraryStore.clamp(limit, 1, 1000)
        return try query(
            """
            SELECT \(LibraryStore.importItemColumns) \(LibraryStore.importItemFrom)
            WHERE i.batch_id = ? AND i.state = 'queued' ORDER BY i.id LIMIT ?
            """,
            [.integer(batchID), .integer(Int64(size))]
        ) { (row: SQLiteStatement) -> ImportItemRecord in
            return LibraryStore.decodeImportItem(row)
        }
    }

    /// Items of a batch in one state, in enqueue order, up to `limit` (1...100,000).
    public func importItems(batchID: Int64, state: ImportItemState, limit: Int = 100_000) throws -> [ImportItemRecord] {
        let size: Int = LibraryStore.clamp(limit, 1, 100_000)
        return try query(
            """
            SELECT \(LibraryStore.importItemColumns) \(LibraryStore.importItemFrom)
            WHERE i.batch_id = ? AND i.state = ? ORDER BY i.id LIMIT ?
            """,
            [.integer(batchID), .text(state.rawValue), .integer(Int64(size))]
        ) { (row: SQLiteStatement) -> ImportItemRecord in
            return LibraryStore.decodeImportItem(row)
        }
    }

    public func importItem(id: Int64) throws -> ImportItemRecord? {
        let rows: [ImportItemRecord] = try query(
            "SELECT \(LibraryStore.importItemColumns) \(LibraryStore.importItemFrom) WHERE i.id = ?",
            [.integer(id)]
        ) { (row: SQLiteStatement) -> ImportItemRecord in
            return LibraryStore.decodeImportItem(row)
        }
        return rows.first
    }

    /// The file is in the library as `trackID`.
    public func markImportItemDone(itemID: Int64, trackID: Int64, albumArtistTagged: Bool) throws {
        try updateImportItem(
            itemID: itemID, state: .done, reason: nil, trackID: trackID, albumArtistTagged: albumArtistTagged)
    }

    /// The file was already in the library (`trackID` is the track that holds it, when known).
    public func markImportItemDuplicate(itemID: Int64, trackID: Int64?) throws {
        try updateImportItem(itemID: itemID, state: .duplicate, reason: nil, trackID: trackID, albumArtistTagged: false)
    }

    /// The file was rejected: it appears in the Inbox with `reason`.
    public func markImportItemFailed(itemID: Int64, reason: InboxReason) throws {
        try updateImportItem(
            itemID: itemID, state: .failed, reason: reason.rawValue, trackID: nil, albumArtistTagged: false)
    }

    private func updateImportItem(
        itemID: Int64,
        state: ImportItemState,
        reason: String?,
        trackID: Int64?,
        albumArtistTagged: Bool
    ) throws {
        let changed: Int = try run(
            """
            UPDATE import_item SET state = ?, reason = ?, track_id = ?, album_artist_tagged = ?, updated_at = ?
            WHERE id = ?
            """,
            [
                .text(state.rawValue), .optionalText(reason), .optionalInteger(trackID),
                .integer(albumArtistTagged ? 1 : 0), .integer(clock()), .integer(itemID),
            ]
        )
        if changed == 0 { throw LibraryError.notFound }
    }

    // MARK: - Inbox

    /// Failed files for the Inbox, newest first.
    public func failedImportItems(limit: Int = 5000) throws -> [ImportItemRecord] {
        let size: Int = LibraryStore.clamp(limit, 1, 100_000)
        return try query(
            """
            SELECT \(LibraryStore.importItemColumns) \(LibraryStore.importItemFrom)
            WHERE i.state = 'failed' ORDER BY i.updated_at DESC, i.id DESC LIMIT ?
            """,
            [.integer(Int64(size))]
        ) { (row: SQLiteStatement) -> ImportItemRecord in
            return LibraryStore.decodeImportItem(row)
        }
    }

    /// Removes an item (the Inbox "scarta"). Returns false when there was no such item.
    @discardableResult
    public func deleteImportItem(id: Int64) throws -> Bool {
        return try run("DELETE FROM import_item WHERE id = ?", [.integer(id)]) > 0
    }

    /// Relative path to byte size of the files of `sourceKind` that are still waiting in a running batch or sit in
    /// the Inbox as failed. A rescan of the Documents inbox skips them, so a rejected file is not enqueued again
    /// every time the app returns to the foreground.
    public func pendingOrFailedImportPaths(sourceKind: ImportSourceKind) throws -> [String: Int64] {
        let rows: [(String, Int64)] = try query(
            """
            SELECT i.relative_path, i.byte_size FROM import_item i JOIN import_batch b ON b.id = i.batch_id
            WHERE b.source_kind = ? AND (i.state = 'failed' OR (i.state = 'queued' AND b.state = 'running'))
            """,
            [.text(sourceKind.rawValue)]
        ) { (row: SQLiteStatement) -> (String, Int64) in
            return (row.columnText(at: 0) ?? "", row.columnInt64(at: 1))
        }
        var result: [String: Int64] = [:]
        for (path, size) in rows {
            result[path] = size
        }
        return result
    }

    /// Drops the bookkeeping nobody needs any more: done and duplicate items of batches that are not running, the
    /// queued items of cancelled batches, then the batches left empty. Failed items stay (they are the Inbox).
    /// Returns the number of items removed.
    @discardableResult
    public func pruneImportHistory() throws -> Int {
        return try connection.transaction { () throws -> Int in
            let finishedItems: Int = try self.run(
                """
                DELETE FROM import_item WHERE state IN ('done', 'duplicate')
                AND batch_id IN (SELECT id FROM import_batch WHERE state <> 'running')
                """
            )
            let cancelledItems: Int = try self.run(
                """
                DELETE FROM import_item WHERE state = 'queued'
                AND batch_id IN (SELECT id FROM import_batch WHERE state = 'cancelled')
                """
            )
            _ = try self.run(
                """
                DELETE FROM import_batch WHERE state <> 'running'
                AND NOT EXISTS (SELECT 1 FROM import_item WHERE import_item.batch_id = import_batch.id)
                """
            )
            return finishedItems + cancelledItems
        }
    }

    // MARK: - Dedup

    /// Tracks whose partial key equals `key`, oldest first (usually none or one). A match is only a candidate: the
    /// importer confirms it with the full hash.
    public func tracks(partialKey key: PartialKey) throws -> [TrackRecord] {
        let rows: [TrackRecord] = try query(
            "SELECT \(LibraryStore.trackColumns) \(LibraryStore.trackFrom) WHERE t.partial_key = ? ORDER BY t.id",
            [.text(key.canonical)]
        ) { (row: SQLiteStatement) -> TrackRecord in
            return LibraryStore.decodeTrack(row)
        }
        return try attachArtists(rows)
    }

    // MARK: - Compilations

    /// Applies `CompilationRule` to the done items of a batch: the tracks of a compilation (same source folder, same
    /// album title, no album-artist tag, at least two primary artists) move to one album whose album artist is
    /// "Various Artists". Albums and artists that this leaves without tracks are removed, an old album's palette and
    /// year carry over, and the full-text rows are rewritten, all in one transaction. Idempotent. Returns the
    /// number of tracks that changed album.
    @discardableResult
    public func consolidateCompilations(batchID: Int64) throws -> Int {
        let candidates: [CompilationCandidate] = try query(
            """
            SELECT t.id, i.relative_path, i.album_artist_tagged, COALESCE(al.title_key, ''),
                   COALESCE((SELECT a.name_key FROM track_artist ta JOIN artist a ON a.id = ta.artist_id
                             WHERE ta.track_id = t.id AND ta.role = 'primary' ORDER BY ta.position LIMIT 1), '')
            FROM import_item i
            JOIN track t ON t.id = i.track_id
            LEFT JOIN album al ON al.id = t.album_id
            WHERE i.batch_id = ? AND i.state = 'done'
            ORDER BY i.id
            """,
            [.integer(batchID)]
        ) { (row: SQLiteStatement) -> CompilationCandidate in
            var reader: RowReader = RowReader(statement: row)
            let trackID: Int64 = reader.integer()
            let path: String = reader.text()
            let tagged: Int64 = reader.integer()
            let titleKey: String = reader.text()
            let artistKey: String = reader.text()
            return CompilationCandidate(
                id: trackID, folderKey: ImportPath.folder(of: path), albumTitleKey: titleKey,
                albumArtistTagPresent: tagged != 0, primaryArtistKey: artistKey)
        }
        let groups: [CompilationGroup] = CompilationRule.groups(in: candidates)
        if groups.isEmpty { return 0 }
        let now: Int64 = clock()
        return try connection.transaction { () throws -> Int in
            let name: String = CompilationRule.albumArtistName
            let variousID: Int64 = try self.findOrCreateArtist(name: name, key: SearchKey.make(name), now: now)
            var moved: Int = 0
            for group: CompilationGroup in groups {
                guard let firstID: Int64 = group.trackIDs.first else { continue }
                let titles: [String] = try self.query(
                    "SELECT al.title FROM track t JOIN album al ON al.id = t.album_id WHERE t.id = ?",
                    [.integer(firstID)]
                ) { (row: SQLiteStatement) -> String in
                    return row.columnText(at: 0) ?? ""
                }
                guard let title: String = titles.first, !title.isEmpty else { continue }
                let albumID: Int64 = try self.findOrCreateAlbum(
                    title: title, key: group.albumTitleKey, artistID: variousID, year: nil, now: now)
                for trackID: Int64 in group.trackIDs {
                    let before: Neighbours = try self.neighbours(ofTrack: trackID)
                    if !before.exists || before.albumID == albumID { continue }
                    if let oldAlbum: Int64 = before.albumID {
                        _ = try self.run(
                            """
                            UPDATE album SET
                                palette = COALESCE(palette, (SELECT palette FROM album WHERE id = ?)),
                                year = COALESCE(year, (SELECT year FROM album WHERE id = ?))
                            WHERE id = ?
                            """,
                            [.integer(oldAlbum), .integer(oldAlbum), .integer(albumID)]
                        )
                    }
                    _ = try self.run(
                        "UPDATE track SET album_id = ?, updated_at = ? WHERE id = ?",
                        [.integer(albumID), .integer(now), .integer(trackID)]
                    )
                    try self.refreshSearchRow(trackID: trackID)
                    try self.removeOrphans(before)
                    moved += 1
                }
            }
            return moved
        }
    }
}
