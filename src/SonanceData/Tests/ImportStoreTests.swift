import Foundation
import XCTest
import SonanceCore
import SonanceData

/// A clock the tests can advance. `@unchecked Sendable`: the only mutable state is guarded by the lock.
private final class TickClock: @unchecked Sendable {
    private let lock: NSLock = NSLock()
    private var value: Int64 = 1_700_000_000_000

    func next() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

/// Import queue, partial key and compilation grouping of the store (slice 4.2), plus migration 2 on file databases.
/// Every title, artist, album and path here is invented.
final class ImportStoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonanceimport-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func databaseURL(_ name: String = "library.sqlite") -> URL {
        return directory.appendingPathComponent(name)
    }

    private let digestA: String = String(repeating: "a1", count: 32)
    private let digestB: String = String(repeating: "b2", count: 32)

    private func key(_ size: Int64, _ digest: String) throws -> PartialKey {
        guard let made: PartialKey = PartialKey(size: size, digestHex: digest) else { throw TestFailure() }
        return made
    }

    private func newTrack(
        _ number: Int,
        artist: String? = nil,
        album: String? = nil,
        albumArtist: String? = nil,
        partial: PartialKey? = nil
    ) -> NewTrack {
        var credits: [ArtistCredit] = []
        if let artist: String = artist { credits.append(ArtistCredit(name: artist)) }
        var ref: AlbumRef? = nil
        if let album: String = album { ref = AlbumRef(title: album, artist: albumArtist) }
        return NewTrack(
            contentHash: "import-hash-\(number)", fileExtension: "m4a", byteSize: Int64(2000 + number),
            title: "Piece \(number)", artists: credits, album: ref, partialKey: partial)
    }

    // MARK: - Migration 2

    func testMigrationFromZeroCreatesTheImportTables() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.configureForLibrary()
        let result: MigrationResult = try Migrator(LibrarySchema.migrations).migrate(db)
        XCTAssertEqual(result, MigrationResult(from: 0, to: LibrarySchema.latestVersion))
        for table: String in ["import_batch", "import_item"] {
            XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM sqlite_master WHERE name = '\(table)'"), 1, table)
        }
        for index: String in ["track_by_partial_key", "import_item_by_state", "import_batch_by_state"] {
            XCTAssertEqual(
                try scalarInt(db, "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = '\(index)'"), 1, index)
        }
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM pragma_table_info('track') WHERE name = 'partial_key'"), 1)
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM pragma_table_info('import_item') WHERE name = 'reason'"), 1)
        // The item state is constrained, and the path is unique within a batch.
        try db.execute("INSERT INTO import_batch (source_kind, state, created_at, updated_at) VALUES ('folder', 'running', 1, 1)")
        XCTAssertThrowsError(
            try db.execute("INSERT INTO import_item (batch_id, relative_path, byte_size, state, updated_at) VALUES (1, 'a', 1, 'bogus', 1)"))
        try db.execute("INSERT INTO import_item (batch_id, relative_path, byte_size, state, updated_at) VALUES (1, 'a', 1, 'queued', 1)")
        XCTAssertThrowsError(
            try db.execute("INSERT INTO import_item (batch_id, relative_path, byte_size, state, updated_at) VALUES (1, 'a', 2, 'queued', 1)"))
        // Deleting a batch removes its items.
        try db.execute("DELETE FROM import_batch WHERE id = 1")
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM import_item"), 0)
    }

    func testFileDatabaseOpensFromZeroAtTheLatestVersion() async throws {
        let url: URL = databaseURL()
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let count: Int = try await store.trackCount()
        XCTAssertEqual(count, 0)
        let inspector: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try inspector.readUserVersion(), LibrarySchema.latestVersion)
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM sqlite_master WHERE name = 'import_item'"), 1)
    }

    func testVersionOneDatabaseWithDataMigratesToTwoAndKeepsEverything() async throws {
        let url: URL = databaseURL("v1.sqlite")
        do {
            let old: SQLiteConnection = try SQLiteConnection(path: url.path)
            try old.configureForLibrary()
            let onlyFirst: Migrator = try Migrator([LibrarySchema.migrations[0]])
            XCTAssertEqual(try onlyFirst.migrate(old), MigrationResult(from: 0, to: 1))
            try old.execute(
                """
                INSERT INTO artist (id, name, name_key, created_at) VALUES (1, 'Legacy Band', 'legacy band', 5);
                INSERT INTO album (id, title, title_key, album_artist_id, created_at) VALUES (1, 'Old Record', 'old record', 1, 5);
                INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, album_id, rec_state, added_at, updated_at)
                VALUES (1, 'legacy-hash', 'mp3', 4096, 'Legacy Song', 'legacy song', 1, 'tagged', 5, 5);
                INSERT INTO track_artist (track_id, artist_id, role, position) VALUES (1, 1, 'primary', 0);
                INSERT INTO track_search (rowid, title, artists, album) VALUES (1, 'Legacy Song', 'Legacy Band', 'Old Record');
                """
            )
            XCTAssertEqual(try old.readUserVersion(), 1)
        }
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let inspector: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try inspector.readUserVersion(), LibrarySchema.latestVersion)
        let count: Int = try await store.trackCount()
        XCTAssertEqual(count, 1)
        let legacy: TrackRecord? = try await store.track(contentHash: "legacy-hash")
        XCTAssertEqual(legacy?.title, "Legacy Song")
        XCTAssertEqual(legacy?.artists.first?.name, "Legacy Band")
        XCTAssertEqual(legacy?.albumTitle, "Old Record")
        let hits: [TrackRecord] = try await store.search("legacy", limit: 5)
        XCTAssertEqual(hits.count, 1)
        // No partial key for the old track, and a new one works next to it.
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM track WHERE partial_key IS NULL"), 1)
        let fresh: TrackRecord = try await store.insertTrack(newTrack(2, partial: try key(4096, digestA)))
        XCTAssertGreaterThan(fresh.id, 1)
        let found: [TrackRecord] = try await store.tracks(partialKey: try key(4096, digestA))
        XCTAssertEqual(found.map { (row: TrackRecord) -> Int64 in row.id }, [fresh.id])
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil, items: [NewImportItem(relativePath: "x/y.m4a", byteSize: 10)])
        XCTAssertGreaterThan(batch, 0)
    }

    // MARK: - Batches and items

    func testCreateBatchStoresItemsAndTheBookmarkAndIgnoresRepeatedPaths() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let bookmark: Data = Data([1, 2, 3, 0, 255])
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: bookmark,
            items: [
                NewImportItem(relativePath: "A/one.m4a", byteSize: 100),
                NewImportItem(relativePath: "A/two.mp3", byteSize: 200),
                NewImportItem(relativePath: "A/one.m4a", byteSize: 999),
                NewImportItem(relativePath: "A/notes.txt", byteSize: 5, failure: .unsupported),
                NewImportItem(relativePath: "B/neg.m4a", byteSize: -4),
            ])
        let unfinished: [ImportBatchRecord] = try await store.unfinishedImportBatches()
        XCTAssertEqual(unfinished.count, 1)
        XCTAssertEqual(unfinished.first?.id, batch)
        XCTAssertEqual(unfinished.first?.sourceKind, .folder)
        XCTAssertEqual(unfinished.first?.bookmark, bookmark)
        XCTAssertEqual(unfinished.first?.state, .running)

        let counts: ImportCounts = try await store.importCounts(batchID: batch)
        XCTAssertEqual(counts, ImportCounts(queued: 3, done: 0, duplicate: 0, failed: 1, failedByReason: [.unsupported: 1]))
        XCTAssertEqual(counts.total, 4)
        XCTAssertEqual(counts.processed, 1)
        let queued: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: batch, limit: 10)
        XCTAssertEqual(queued.map { (item: ImportItemRecord) -> String in item.relativePath }, ["A/one.m4a", "A/two.mp3", "B/neg.m4a"])
        XCTAssertEqual(queued.first?.byteSize, 100)
        XCTAssertEqual(queued.last?.byteSize, 0)
        XCTAssertEqual(queued.first?.sourceKind, .folder)
        XCTAssertEqual(queued.first?.state, .queued)
        XCTAssertNil(queued.first?.reason)
        let limited: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: batch, limit: 2)
        XCTAssertEqual(limited.count, 2)
    }

    func testADuplicateStaysADuplicateWhenMarkedAgain() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil,
            items: [NewImportItem(relativePath: "a.m4a", byteSize: 1), NewImportItem(relativePath: "b.m4a", byteSize: 1)])
        let items: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: batch, limit: 10)
        let track: TrackRecord = try await store.insertTrack(newTrack(80, artist: "Alpha Trio", album: "Atomic"))
        try await store.markImportItemDuplicate(itemID: items[0].id, trackID: track.id)
        // Decided again for the same track (a resumed run): still a duplicate, never turned into done.
        try await store.markImportItemDuplicate(itemID: items[0].id, trackID: track.id)
        let stored: ImportItemRecord? = try await store.importItem(id: items[0].id)
        XCTAssertEqual(stored?.state, .duplicate)
        XCTAssertEqual(stored?.trackID, track.id)
        // No track known: a plain duplicate.
        try await store.markImportItemDuplicate(itemID: items[1].id, trackID: nil)
        let unknown: ImportItemRecord? = try await store.importItem(id: items[1].id)
        XCTAssertEqual(unknown?.state, .duplicate)
        XCTAssertNil(unknown?.trackID)
    }

    func testMarkingItemsMovesThemOutOfTheQueue() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .files, bookmark: nil,
            items: (0..<5).map { (number: Int) -> NewImportItem in
                NewImportItem(relativePath: "\(number)/f\(number).m4a", byteSize: Int64(number))
            })
        let items: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: batch, limit: 10)
        XCTAssertEqual(items.count, 5)
        let track: TrackRecord = try await store.insertTrack(newTrack(1))
        try await store.markImportItemDone(itemID: items[0].id, trackID: track.id, albumArtistTagged: true)
        try await store.markImportItemDuplicate(itemID: items[1].id, trackID: track.id)
        try await store.markImportItemDuplicate(itemID: items[2].id, trackID: nil)
        try await store.markImportItemFailed(itemID: items[3].id, reason: .truncated)

        let counts: ImportCounts = try await store.importCounts(batchID: batch)
        XCTAssertEqual(counts.queued, 1)
        XCTAssertEqual(counts.done, 1)
        XCTAssertEqual(counts.duplicate, 2)
        XCTAssertEqual(counts.failed, 1)
        XCTAssertEqual(counts.failedByReason, [.truncated: 1])
        let remaining: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: batch, limit: 10)
        XCTAssertEqual(remaining.map { (item: ImportItemRecord) -> Int64 in item.id }, [items[4].id])

        let done: [ImportItemRecord] = try await store.importItems(batchID: batch, state: .done)
        XCTAssertEqual(done.first?.trackID, track.id)
        XCTAssertEqual(done.first?.albumArtistTagged, true)
        let failed: ImportItemRecord? = try await store.importItem(id: items[3].id)
        XCTAssertEqual(failed?.state, .failed)
        XCTAssertEqual(failed?.reason, .truncated)

        do {
            try await store.markImportItemFailed(itemID: 99_999, reason: .empty)
            XCTFail("unknown item")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
        do {
            try await store.setImportBatchState(batchID: 99_999, .finished)
            XCTFail("unknown batch")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
    }

    func testDeletingATrackKeepsItsImportItem() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil, items: [NewImportItem(relativePath: "a.m4a", byteSize: 1)])
        let item: ImportItemRecord? = try await store.nextQueuedImportItems(batchID: batch, limit: 1).first
        let track: TrackRecord = try await store.insertTrack(newTrack(1))
        try await store.markImportItemDone(itemID: item?.id ?? 0, trackID: track.id, albumArtistTagged: false)
        try await store.deleteTrack(id: track.id)
        let after: ImportItemRecord? = try await store.importItem(id: item?.id ?? 0)
        XCTAssertEqual(after?.state, .done)
        XCTAssertNil(after?.trackID)
    }

    func testBatchStateAndUnfinishedBatches() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let first: Int64 = try await store.createImportBatch(sourceKind: .folder, bookmark: Data(), items: [])
        let second: Int64 = try await store.createImportBatch(sourceKind: .documentsInbox, bookmark: nil, items: [])
        var unfinished: [ImportBatchRecord] = try await store.unfinishedImportBatches()
        XCTAssertEqual(unfinished.map { (batch: ImportBatchRecord) -> Int64 in batch.id }, [first, second])
        XCTAssertEqual(unfinished.first?.bookmark, Data())
        XCTAssertNil(unfinished.last?.bookmark)
        try await store.setImportBatchState(batchID: first, .finished)
        try await store.setImportBatchState(batchID: second, .cancelled)
        unfinished = try await store.unfinishedImportBatches()
        XCTAssertEqual(unfinished, [])
    }

    func testABatchIDIsNeverGivenAgain() async throws {
        // The clock stands still: two batches in the same millisecond, and a launch that pruned the first ones.
        let store: LibraryStore = try LibraryStore.inMemory(clock: { 1_700_000_000_000 })
        let first: Int64 = try await store.createImportBatch(sourceKind: .folder, bookmark: nil, items: [])
        let second: Int64 = try await store.createImportBatch(sourceKind: .folder, bookmark: nil, items: [])
        XCTAssertEqual(first, 1_700_000_000_000, "above every small ID of the old batches")
        XCTAssertEqual(second, first + 1)
        try await store.setImportBatchState(batchID: first, .finished)
        try await store.setImportBatchState(batchID: second, .finished)
        try await store.pruneImportHistory()
        let third: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil, items: [NewImportItem(relativePath: "Album/a.m4a", byteSize: 1)])
        XCTAssertEqual(third, second + 1, "both rows are gone, their IDs are not free")
        // The large ID goes through the items unchanged.
        let item: ImportItemRecord? = try await store.nextQueuedImportItems(batchID: third, limit: 1).first
        XCTAssertEqual(item?.batchID, third)
    }

    func testABatchIDIsNotGivenAgainWhenTheClockGoesBack() async throws {
        let url: URL = databaseURL()
        var used: Set<Int64> = []
        for time: Int64 in [1_700_000_000_000, 5, 1_600_000_000_000] {
            let store: LibraryStore = try LibraryStore(databaseURL: url, clock: { time })
            let batch: Int64 = try await store.createImportBatch(sourceKind: .folder, bookmark: nil, items: [])
            XCTAssertFalse(used.contains(batch), "\(batch)")
            used.insert(batch)
            try await store.setImportBatchState(batchID: batch, .finished)
            try await store.pruneImportHistory()
        }
    }

    func testACheckpointEmptiesTheWriteAheadLogIntoTheDatabase() async throws {
        let url: URL = databaseURL()
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        _ = try await store.insertTrack(newTrack(1, artist: "Alpha Trio"))
        try await store.checkpoint()
        // The database file alone holds the track.
        let copy: URL = databaseURL("copy.sqlite")
        try FileManager.default.copyItem(at: url, to: copy)
        let alone: SQLiteConnection = try SQLiteConnection(path: copy.path)
        XCTAssertEqual(try scalarInt(alone, "SELECT count(*) FROM track"), 1)
        let memory: LibraryStore = try LibraryStore.inMemory()
        try await memory.checkpoint()
    }

    // MARK: - Inbox

    func testFailedItemsListNewestFirstAndCanBeDeleted() async throws {
        let ticks: TickClock = TickClock()
        let store: LibraryStore = try LibraryStore.inMemory(clock: { ticks.next() })
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .documentsInbox, bookmark: nil,
            items: [
                NewImportItem(relativePath: "one.m4a", byteSize: 1),
                NewImportItem(relativePath: "two.m4a", byteSize: 2),
                NewImportItem(relativePath: "three.ogg", byteSize: 3),
                NewImportItem(relativePath: "four.m4a", byteSize: 4),
            ])
        let items: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: batch, limit: 10)
        XCTAssertEqual(items.count, 4)
        try await store.markImportItemFailed(itemID: items[1].id, reason: .empty)
        try await store.markImportItemFailed(itemID: items[0].id, reason: .drm)
        try await store.markImportItemFailed(itemID: items[3].id, reason: .unreadable)
        let failed: [ImportItemRecord] = try await store.failedImportItems()
        XCTAssertEqual(failed.map { (item: ImportItemRecord) -> String in item.relativePath }, ["four.m4a", "one.m4a", "two.m4a"])
        XCTAssertEqual(failed.map { (item: ImportItemRecord) -> InboxReason? in item.reason }, [.unreadable, .drm, .empty])
        XCTAssertEqual(failed.first?.sourceKind, .documentsInbox)

        let removed: Bool = try await store.deleteImportItem(id: items[0].id)
        XCTAssertTrue(removed)
        let again: Bool = try await store.deleteImportItem(id: items[0].id)
        XCTAssertFalse(again)
        let rest: [ImportItemRecord] = try await store.failedImportItems(limit: 1)
        XCTAssertEqual(rest.count, 1)
        XCTAssertEqual(rest.first?.relativePath, "four.m4a")
    }

    func testEveryInboxReasonRoundTripsThroughAFailedItem() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        var items: [NewImportItem] = []
        for (offset, reason) in InboxReason.allCases.enumerated() {
            items.append(NewImportItem(relativePath: "r\(offset).bin", byteSize: 1, failure: reason))
        }
        let batch: Int64 = try await store.createImportBatch(sourceKind: .files, bookmark: nil, items: items)
        let counts: ImportCounts = try await store.importCounts(batchID: batch)
        XCTAssertEqual(counts.failed, InboxReason.allCases.count)
        for reason: InboxReason in InboxReason.allCases {
            XCTAssertEqual(counts.failedByReason[reason], 1, reason.rawValue)
        }
        XCTAssertTrue(InboxReason.allCases.contains(.unsupported))
    }

    func testPendingOrFailedPathsFollowTheSourceKind() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let inbox: Int64 = try await store.createImportBatch(
            sourceKind: .documentsInbox, bookmark: nil,
            items: [
                NewImportItem(relativePath: "wait.m4a", byteSize: 11),
                NewImportItem(relativePath: "bad.m4a", byteSize: 22),
                NewImportItem(relativePath: "ok.m4a", byteSize: 33),
            ])
        _ = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil, items: [NewImportItem(relativePath: "other.m4a", byteSize: 44)])
        let items: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: inbox, limit: 10)
        try await store.markImportItemFailed(itemID: items[1].id, reason: .truncated)
        try await store.markImportItemDuplicate(itemID: items[2].id, trackID: nil)
        let known: [String: Int64] = try await store.pendingOrFailedImportPaths(sourceKind: .documentsInbox)
        XCTAssertEqual(known, ["wait.m4a": 11, "bad.m4a": 22])
        // A cancelled Documents batch is remembered (its queued files are not queued again until they change);
        // so are failed files.
        try await store.setImportBatchState(batchID: inbox, .cancelled)
        let afterCancel: [String: Int64] = try await store.pendingOrFailedImportPaths(sourceKind: .documentsInbox)
        XCTAssertEqual(afterCancel, ["wait.m4a": 11, "bad.m4a": 22])
        let remembered: [ImportItemRecord] = try await store.cancelledQueuedImportItems(sourceKind: .documentsInbox)
        XCTAssertEqual(remembered.map { (item: ImportItemRecord) -> String in item.relativePath }, ["wait.m4a"])
        try await store.pruneImportHistory()
        let afterPrune: [String: Int64] = try await store.pendingOrFailedImportPaths(sourceKind: .documentsInbox)
        XCTAssertEqual(afterPrune, ["wait.m4a": 11, "bad.m4a": 22], "prune keeps what a cancelled Documents batch left")
        try await store.deleteImportItem(id: remembered[0].id)
        let forgotten: [String: Int64] = try await store.pendingOrFailedImportPaths(sourceKind: .documentsInbox)
        XCTAssertEqual(forgotten, ["bad.m4a": 22])
    }

    func testPruneKeepsTheInboxAndRunningBatches() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let finished: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil,
            items: [
                NewImportItem(relativePath: "a.m4a", byteSize: 1), NewImportItem(relativePath: "b.m4a", byteSize: 1),
                NewImportItem(relativePath: "c.m4a", byteSize: 1),
            ])
        let items: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: finished, limit: 10)
        let inserted: TrackRecord = try await store.insertTrack(newTrack(1))
        try await store.markImportItemDone(itemID: items[0].id, trackID: inserted.id, albumArtistTagged: false)
        try await store.markImportItemDuplicate(itemID: items[1].id, trackID: nil)
        try await store.markImportItemFailed(itemID: items[2].id, reason: .empty)
        try await store.setImportBatchState(batchID: finished, .finished)

        let emptied: Int64 = try await store.createImportBatch(
            sourceKind: .files, bookmark: nil, items: [NewImportItem(relativePath: "0/x.m4a", byteSize: 1)])
        let emptiedItem: ImportItemRecord? = try await store.nextQueuedImportItems(batchID: emptied, limit: 1).first
        try await store.markImportItemDuplicate(itemID: emptiedItem?.id ?? 0, trackID: nil)
        try await store.setImportBatchState(batchID: emptied, .finished)

        let running: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil, items: [NewImportItem(relativePath: "q.m4a", byteSize: 1)])
        let cancelled: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil, items: [NewImportItem(relativePath: "left.m4a", byteSize: 1)])
        try await store.setImportBatchState(batchID: cancelled, .cancelled)

        let removed: Int = try await store.pruneImportHistory()
        XCTAssertEqual(removed, 4)  // done + duplicate of two batches + the cancelled batch's queued item
        let keptFailed: [ImportItemRecord] = try await store.failedImportItems()
        XCTAssertEqual(keptFailed.count, 1)
        let runningCounts: ImportCounts = try await store.importCounts(batchID: running)
        XCTAssertEqual(runningCounts.queued, 1)
        let emptiedCounts: ImportCounts = try await store.importCounts(batchID: emptied)
        XCTAssertEqual(emptiedCounts.total, 0)
        let batches: [ImportBatchRecord] = try await store.unfinishedImportBatches()
        XCTAssertEqual(batches.map { (batch: ImportBatchRecord) -> Int64 in batch.id }, [running])
        let again: Int = try await store.pruneImportHistory()
        XCTAssertEqual(again, 0)
    }

    // MARK: - Partial key

    func testPartialKeyLookupFindsCandidatesAndPersistsAcrossReopen() async throws {
        let url: URL = databaseURL("partial.sqlite")
        let keyA: PartialKey = try key(5000, digestA)
        let keyB: PartialKey = try key(5000, digestB)
        do {
            let store: LibraryStore = try LibraryStore(databaseURL: url)
            _ = try await store.insertTrack(newTrack(1, partial: keyA))
            _ = try await store.insertTrack(newTrack(2, partial: keyB))
            _ = try await store.insertTrack(newTrack(3, partial: keyA))  // same sample, different bytes elsewhere
            _ = try await store.insertTrack(newTrack(4))
        }
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let hitsA: [TrackRecord] = try await store.tracks(partialKey: keyA)
        XCTAssertEqual(hitsA.map { (row: TrackRecord) -> String in row.contentHash }, ["import-hash-1", "import-hash-3"])
        let hitsB: [TrackRecord] = try await store.tracks(partialKey: keyB)
        XCTAssertEqual(hitsB.count, 1)
        let none: [TrackRecord] = try await store.tracks(partialKey: try key(5001, digestA))
        XCTAssertEqual(none, [])
        // A second insert of the same bytes is still refused by the full hash.
        do {
            _ = try await store.insertTrack(newTrack(1, partial: keyA))
            XCTFail("duplicate expected")
        } catch let error as LibraryError {
            guard case .duplicate = error else { return XCTFail("wrong error \(error)") }
        }
    }

    // MARK: - Compilations

    private func importDone(
        _ store: LibraryStore,
        batch: Int64,
        path: String,
        track: NewTrack,
        tagged: Bool
    ) async throws -> Int64 {
        let record: TrackRecord = try await store.insertTrack(track)
        let item: ImportItemRecord? = try await store.importItems(batchID: batch, state: .queued).first {
            (candidate: ImportItemRecord) -> Bool in candidate.relativePath == path
        }
        try await store.markImportItemDone(itemID: item?.id ?? 0, trackID: record.id, albumArtistTagged: tagged)
        return record.id
    }

    func testConsolidationMergesACompilationAndLeavesOtherAlbumsAlone() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let paths: [String] = [
            "Mix/01.m4a", "Mix/02.m4a", "Mix/03.m4a", "Mix/04.m4a",
            "Solo/01.m4a", "Solo/02.m4a",
            "Tagged/01.m4a", "Tagged/02.m4a",
            "Loose.m4a",
        ]
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil,
            items: paths.map { (path: String) -> NewImportItem in NewImportItem(relativePath: path, byteSize: 1) })
        var ids: [Int64] = []
        let artists: [String] = ["Alpha Trio", "Beta Quartet", "Gamma Duo", "Alpha Trio"]
        for (offset, artist) in artists.enumerated() {
            ids.append(try await importDone(
                store, batch: batch, path: paths[offset],
                track: newTrack(10 + offset, artist: artist, album: "Summer Mix"), tagged: false))
        }
        // Give one of the per-artist albums a palette and a year: they must carry over.
        let before: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(before.filter { (album: AlbumRecord) -> Bool in album.title == "Summer Mix" }.count, 3)
        let alphaAlbum: AlbumRecord? = before.first { (album: AlbumRecord) -> Bool in album.albumArtistName == "Alpha Trio" }
        let palette: PressingPalette = PaletteExtractor().extract(PressingFixture.vivid.image())
        try await store.setPalette(albumID: alphaAlbum?.id ?? 0, palette)

        // A single-artist album in its own folder, an album with album-artist tags, a file outside any folder.
        ids.append(try await importDone(
            store, batch: batch, path: paths[4], track: newTrack(20, artist: "Delta Band", album: "Solo Record"), tagged: false))
        ids.append(try await importDone(
            store, batch: batch, path: paths[5], track: newTrack(21, artist: "Delta Band", album: "Solo Record"), tagged: false))
        ids.append(try await importDone(
            store, batch: batch, path: paths[6],
            track: newTrack(30, artist: "Eps One", album: "Tagged Mix", albumArtist: "Curator"), tagged: true))
        ids.append(try await importDone(
            store, batch: batch, path: paths[7],
            track: newTrack(31, artist: "Eps Two", album: "Tagged Mix", albumArtist: "Curator"), tagged: true))
        ids.append(try await importDone(
            store, batch: batch, path: paths[8], track: newTrack(40, artist: "Zeta One", album: "Loose Mix"), tagged: false))

        let moved: Int = try await store.consolidateCompilations(batchID: batch)
        XCTAssertEqual(moved, 4)

        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.map { (album: AlbumRecord) -> String in album.title }, ["Loose Mix", "Solo Record", "Summer Mix", "Tagged Mix"])
        let merged: AlbumRecord? = albums.first { (album: AlbumRecord) -> Bool in album.title == "Summer Mix" }
        XCTAssertEqual(merged?.albumArtistName, "Various Artists")
        XCTAssertEqual(merged?.trackCount, 4)
        XCTAssertNotNil(merged?.palette, "the palette of an old per-artist album carries over")
        XCTAssertEqual(albums.first { (album: AlbumRecord) -> Bool in album.title == "Solo Record" }?.albumArtistName, "Delta Band")
        XCTAssertEqual(albums.first { (album: AlbumRecord) -> Bool in album.title == "Tagged Mix" }?.albumArtistName, "Curator")
        XCTAssertEqual(albums.first { (album: AlbumRecord) -> Bool in album.title == "Loose Mix" }?.albumArtistName, "Zeta One")

        let artistRecords: [ArtistRecord] = try await store.artists()
        XCTAssertEqual(artistRecords.count, 9)  // seven credited artists + Curator + Various Artists
        XCTAssertEqual(artistRecords.first { (artist: ArtistRecord) -> Bool in artist.name == "Various Artists" }?.trackCount, 4)
        XCTAssertEqual(artistRecords.first { (artist: ArtistRecord) -> Bool in artist.name == "Alpha Trio" }?.trackCount, 2)

        // Credits stay, the search row still finds the album, and the other tracks did not change album.
        let hits: [TrackRecord] = try await store.search("summer mix", limit: 20)
        XCTAssertEqual(hits.count, 4)
        let first: TrackRecord? = try await store.track(id: ids[1])
        XCTAssertEqual(first?.artists.first?.name, "Beta Quartet")
        XCTAssertEqual(first?.albumID, merged?.id)
        let solo: TrackRecord? = try await store.track(id: ids[4])
        XCTAssertNotEqual(solo?.albumID, merged?.id)

        // Idempotent.
        let again: Int = try await store.consolidateCompilations(batchID: batch)
        XCTAssertEqual(again, 0)
        let albumsAgain: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albumsAgain, albums)
    }

    func testAnOneArtistFolderAndPickedFilesAreNeverMerged() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        // Picked files carry "<index>/<name>" paths, so every file is in a folder of its own.
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .files, bookmark: nil,
            items: [
                NewImportItem(relativePath: "0/a.m4a", byteSize: 1), NewImportItem(relativePath: "1/b.m4a", byteSize: 1),
                NewImportItem(relativePath: "top1.m4a", byteSize: 1), NewImportItem(relativePath: "top2.m4a", byteSize: 1),
            ])
        _ = try await importDone(
            store, batch: batch, path: "0/a.m4a", track: newTrack(1, artist: "Alpha Trio", album: "Greatest Hits"), tagged: false)
        _ = try await importDone(
            store, batch: batch, path: "1/b.m4a", track: newTrack(2, artist: "Beta Quartet", album: "Greatest Hits"), tagged: false)
        _ = try await importDone(
            store, batch: batch, path: "top1.m4a", track: newTrack(3, artist: "Gamma Duo", album: "Hits Too"), tagged: false)
        _ = try await importDone(
            store, batch: batch, path: "top2.m4a", track: newTrack(4, artist: "Delta Band", album: "Hits Too"), tagged: false)
        let moved: Int = try await store.consolidateCompilations(batchID: batch)
        XCTAssertEqual(moved, 0)
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.count, 4)
    }

    func testALaterBatchGetsItsOwnCompilationAlbum() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let first: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil,
            items: [NewImportItem(relativePath: "Mix/1.m4a", byteSize: 1), NewImportItem(relativePath: "Mix/2.m4a", byteSize: 1)])
        _ = try await importDone(
            store, batch: first, path: "Mix/1.m4a", track: newTrack(1, artist: "Alpha Trio", album: "Night Mix"), tagged: false)
        _ = try await importDone(
            store, batch: first, path: "Mix/2.m4a", track: newTrack(2, artist: "Beta Quartet", album: "Night Mix"), tagged: false)
        let firstMoved: Int = try await store.consolidateCompilations(batchID: first)
        XCTAssertEqual(firstMoved, 2)

        let second: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil,
            items: [NewImportItem(relativePath: "Mix/3.m4a", byteSize: 1), NewImportItem(relativePath: "Mix/4.m4a", byteSize: 1)])
        _ = try await importDone(
            store, batch: second, path: "Mix/3.m4a", track: newTrack(3, artist: "Gamma Duo", album: "Night Mix"), tagged: false)
        _ = try await importDone(
            store, batch: second, path: "Mix/4.m4a", track: newTrack(4, artist: "Delta Band", album: "Night Mix"), tagged: false)
        let secondMoved: Int = try await store.consolidateCompilations(batchID: second)
        XCTAssertEqual(secondMoved, 2)
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.count, 2, "a compilation is only matched within its own batch and folder")
        XCTAssertEqual(albums.map { (album: AlbumRecord) -> Int in album.trackCount }, [2, 2])
        XCTAssertEqual(albums.map { (album: AlbumRecord) -> String in album.title }, ["Night Mix", "Night Mix"])
        XCTAssertEqual(albums.map { (album: AlbumRecord) -> String? in album.albumArtistName }, ["Various Artists", "Various Artists"])
    }

    func testTwoFoldersWithTheSameCompilationTitleStayApart() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let paths: [String] = ["Hits A/1.m4a", "Hits A/2.m4a", "Hits B/1.m4a", "Hits B/2.m4a"]
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil,
            items: paths.map { (path: String) -> NewImportItem in NewImportItem(relativePath: path, byteSize: 1) })
        let artists: [String] = ["Alpha Trio", "Beta Quartet", "Gamma Duo", "Delta Band"]
        var ids: [Int64] = []
        for (offset, path) in paths.enumerated() {
            ids.append(try await importDone(
                store, batch: batch, path: path,
                track: newTrack(60 + offset, artist: artists[offset], album: "Greatest Hits"), tagged: false))
        }
        let moved: Int = try await store.consolidateCompilations(batchID: batch)
        XCTAssertEqual(moved, 4)
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.count, 2)
        XCTAssertEqual(albums.map { (album: AlbumRecord) -> Int in album.trackCount }, [2, 2])
        XCTAssertEqual(albums.map { (album: AlbumRecord) -> String in album.title }, ["Greatest Hits", "Greatest Hits"])
        let first: TrackRecord? = try await store.track(id: ids[0])
        let second: TrackRecord? = try await store.track(id: ids[1])
        let third: TrackRecord? = try await store.track(id: ids[2])
        XCTAssertEqual(first?.albumID, second?.albumID)
        XCTAssertNotEqual(first?.albumID, third?.albumID)
        // Idempotent, and the search still finds all four through the shared display title.
        let again: Int = try await store.consolidateCompilations(batchID: batch)
        XCTAssertEqual(again, 0)
        let hits: [TrackRecord] = try await store.search("greatest hits", limit: 10)
        XCTAssertEqual(hits.count, 4)
    }

    // MARK: - Skipping active paths, atomic insert, counts

    func testCreatingADocumentsBatchSkipsPathsAlreadyQueuedInARunningBatch() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let items: [NewImportItem] = [
            NewImportItem(relativePath: "a.m4a", byteSize: 1), NewImportItem(relativePath: "b.m4a", byteSize: 2),
        ]
        let first: ImportBatchCreation = try await store.createImportBatchSkippingActive(
            sourceKind: .documentsInbox, bookmark: nil, items: items)
        XCTAssertNotNil(first.batchID)
        XCTAssertEqual(first.skipped, 0)
        let second: ImportBatchCreation = try await store.createImportBatchSkippingActive(
            sourceKind: .documentsInbox, bookmark: nil, items: items)
        XCTAssertNil(second.batchID, "nothing left, no empty batch")
        XCTAssertEqual(second.skipped, 2)
        let partial: ImportBatchCreation = try await store.createImportBatchSkippingActive(
            sourceKind: .documentsInbox, bookmark: nil, items: items + [NewImportItem(relativePath: "c.m4a", byteSize: 3)])
        XCTAssertEqual(partial.skipped, 2)
        guard let batchID: Int64 = partial.batchID else { return XCTFail("batch expected") }
        let counts: ImportCounts = try await store.importCounts(batchID: batchID)
        XCTAssertEqual(counts.queued, 1)
        // Other kinds are never filtered.
        let folder: ImportBatchCreation = try await store.createImportBatchSkippingActive(
            sourceKind: .folder, bookmark: nil, items: items)
        XCTAssertNotNil(folder.batchID)
        XCTAssertEqual(folder.skipped, 0)
        // A finished batch no longer blocks its paths.
        try await store.setImportBatchState(batchID: first.batchID ?? 0, .finished)
        try await store.setImportBatchState(batchID: batchID, .finished)
        let after: ImportBatchCreation = try await store.createImportBatchSkippingActive(
            sourceKind: .documentsInbox, bookmark: nil, items: items)
        XCTAssertNotNil(after.batchID)
    }

    func testImportTrackStoresTheTrackAndMarksTheItemDoneInOneTransaction() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil, items: [NewImportItem(relativePath: "x.m4a", byteSize: 7)])
        guard let item: ImportItemRecord = try await store.nextQueuedImportItems(batchID: batch, limit: 1).first else {
            return XCTFail("item expected")
        }
        let record: TrackRecord = try await store.importTrack(
            newTrack(70, artist: "Alpha Trio", album: "Atomic"), itemID: item.id, albumArtistTagged: true)
        let stored: ImportItemRecord? = try await store.importItem(id: item.id)
        XCTAssertEqual(stored?.state, .done)
        XCTAssertEqual(stored?.trackID, record.id)
        XCTAssertEqual(stored?.albumArtistTagged, true)

        // The same content again: duplicate, nothing written.
        do {
            _ = try await store.importTrack(newTrack(70), itemID: item.id, albumArtistTagged: false)
            XCTFail("duplicate expected")
        } catch let error as LibraryError {
            guard case .duplicate(let existing) = error else { return XCTFail("wrong error \(error)") }
            XCTAssertEqual(existing, record.id)
        }
        // An unknown item rolls the track back: no track, no album, no artist is left behind.
        do {
            _ = try await store.importTrack(newTrack(71, artist: "Beta Quartet", album: "Rolled Back"), itemID: 99_999, albumArtistTagged: false)
            XCTFail("notFound expected")
        } catch let error as LibraryError {
            XCTAssertEqual(error, LibraryError.notFound)
        }
        let count: Int = try await store.trackCount()
        XCTAssertEqual(count, 1)
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.map { (album: AlbumRecord) -> String in album.title }, ["Atomic"])
        let artists: [ArtistRecord] = try await store.artists()
        XCTAssertEqual(artists.map { (artist: ArtistRecord) -> String in artist.name }, ["Alpha Trio"])
        let missing: [TrackRecord] = try await store.search("rolled", limit: 5)
        XCTAssertEqual(missing.count, 0)
    }

    func testFailedItemCountHasNoCap() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let items: [NewImportItem] = (0..<1200).map { (number: Int) -> NewImportItem in
            NewImportItem(relativePath: "f\(number).bin", byteSize: 1, failure: .unsupported)
        } + [NewImportItem(relativePath: "ok.m4a", byteSize: 1)]
        _ = try await store.createImportBatch(sourceKind: .folder, bookmark: nil, items: items)
        let count: Int = try await store.failedImportItemCount()
        XCTAssertEqual(count, 1200)
        let listed: [ImportItemRecord] = try await store.failedImportItems(limit: 1000)
        XCTAssertEqual(listed.count, 1000)
    }

    // MARK: - Scale

    func testTenThousandItemsCreateAndPage() async throws {
        let store: LibraryStore = try LibraryStore(databaseURL: databaseURL("items.sqlite"))
        let items: [NewImportItem] = (0..<10_000).map { (number: Int) -> NewImportItem in
            NewImportItem(relativePath: "Folder \(number % 400)/Track \(number).m4a", byteSize: Int64(1000 + number))
        }
        let started: Date = Date()
        let batch: Int64 = try await store.createImportBatch(sourceKind: .folder, bookmark: Data([9]), items: items)
        let created: Date = Date()
        var seen: Int = 0
        while true {
            let page: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: batch, limit: 500)
            if page.isEmpty { break }
            for item: ImportItemRecord in page {
                try await store.markImportItemDuplicate(itemID: item.id, trackID: nil)
            }
            seen += page.count
        }
        let counts: ImportCounts = try await store.importCounts(batchID: batch)
        XCTAssertEqual(seen, 10_000)
        XCTAssertEqual(counts, ImportCounts(queued: 0, done: 0, duplicate: 10_000, failed: 0, failedByReason: [:]))
        print("[ImportStoreTests] 10,000 items: create \(Int(created.timeIntervalSince(started) * 1000)) ms, "
            + "mark all duplicate \(Int(Date().timeIntervalSince(created) * 1000)) ms")
    }
}
