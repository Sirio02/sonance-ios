import Foundation
import XCTest
import SonanceCore
import SonanceData

/// Where the tracks added from "Scopri" come from (slice 8.3, ADR 0053). Every name here is invented.
final class TrackOriginTests: XCTestCase {
    private static let license: String = "https://creativecommons.org/licenses/by-nc/3.0/"
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonanceorigin-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func origin(_ number: Int, item: String = "porto") -> TrackOrigin {
        return TrackOrigin(
            itemID: item, fileName: "\(number).mp3", author: "Marea Alta", licenseURL: TrackOriginTests.license)
    }

    private func track(_ number: Int, origin: TrackOrigin? = nil) -> NewTrack {
        return NewTrack(
            contentHash: "origin-hash-\(number)", fileExtension: "mp3", byteSize: Int64(3000 + number),
            title: "Brano \(number)", artists: [ArtistCredit(name: "Marea Alta")],
            album: AlbumRef(title: "Porto", artist: "Marea Alta"), trackNumber: number, recognition: .tagged,
            origin: origin)
    }

    private func scalarInt(_ db: SQLiteConnection, _ sql: String) throws -> Int64 {
        let statement: SQLiteStatement = try db.prepare(sql)
        guard try statement.step() else { return -1 }
        return statement.columnInt64(at: 0)
    }

    func testATrackKeepsWhereItComesFrom() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let first: TrackRecord = try await store.insertTrack(track(1, origin: origin(1)))
        let second: TrackRecord = try await store.insertTrack(track(2, origin: origin(2)))
        let own: TrackRecord = try await store.insertTrack(track(3))

        let found: TrackOrigin? = try await store.origin(trackID: first.id)
        XCTAssertEqual(found, origin(1))
        let none: TrackOrigin? = try await store.origin(trackID: own.id)
        XCTAssertNil(none)
        let owned: [String: Int64] = try await store.ownedTracks(itemID: "porto")
        XCTAssertEqual(owned, ["1.mp3": first.id, "2.mp3": second.id])
        let other: [String: Int64] = try await store.ownedTracks(itemID: "faro")
        XCTAssertEqual(other, [:])
        let album: Int64 = try XCTUnwrap(first.albumID)
        let records: [AlbumOrigin] = try await store.origins(albumID: album)
        XCTAssertEqual(records.map(\.itemID), ["porto"])
        XCTAssertEqual(records.first?.trackCount, 2)
        XCTAssertEqual(records.first?.licenseURL, TrackOriginTests.license)
    }

    /// A search by name could only bring the cover of another record.
    func testNothingIsLookedUpForIt() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await store.insertTrack(track(1, origin: origin(1)))
        var waiting: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: Int64.max, limit: 10)
        XCTAssertEqual(waiting.count, 0)
        let own: TrackRecord = try await store.insertTrack(track(2))
        waiting = try await store.pendingEnrichment(now: Int64.max, limit: 10)
        XCTAssertEqual(waiting.map(\.trackID), [own.id])
    }

    func testAFileTheLibraryAlreadyHadLearnsItsOriginOnce() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let own: TrackRecord = try await store.insertTrack(track(1))
        let sources: [TrackOrigin] = [origin(1), origin(1), origin(7, item: "raccolta")]
        for source: TrackOrigin in sources {
            let stored: Bool = try await importAgain(store, trackID: own.id, source)
            XCTAssertTrue(stored)
        }
        let owned: [String: Int64] = try await store.ownedTracks(itemID: "porto")
        XCTAssertEqual(owned, ["1.mp3": own.id])
        let again: [String: Int64] = try await store.ownedTracks(itemID: "raccolta")
        XCTAssertEqual(again, ["7.mp3": own.id], "the same bytes in two records")
        let count: Int = try await store.trackCount()
        XCTAssertEqual(count, 1)
    }

    /// Deleted while its file was imported again (ADR 0056): the file waits in the queue, to come in as a new track.
    func testAFileWhoseTrackIsGoneStaysInTheQueue() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let own: TrackRecord = try await store.insertTrack(track(1))
        _ = try await store.deleteTracks(ids: [own.id])
        let stored: Bool = try await importAgain(store, trackID: own.id, origin(1))
        XCTAssertFalse(stored)
        let batches: [ImportBatchRecord] = try await store.unfinishedImportBatches()
        let batch: ImportBatchRecord = try XCTUnwrap(batches.first)
        let queued: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: batch.id, limit: 10)
        XCTAssertEqual(queued.map(\.state), [.queued])
        let owned: [String: Int64] = try await store.ownedTracks(itemID: "porto")
        XCTAssertEqual(owned, [:])
    }

    /// As the importer does with a file the library has.
    private func importAgain(_ store: LibraryStore, trackID: Int64, _ origin: TrackOrigin) async throws -> Bool {
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .files, bookmark: nil, items: [NewImportItem(relativePath: "0/a.mp3", byteSize: 1)])
        let items: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: batch, limit: 1)
        let item: ImportItemRecord = try XCTUnwrap(items.first)
        return try await store.markImportItemDuplicate(itemID: item.id, trackID: trackID, origin: origin)
    }

    func testTheOriginGoesAwayWithTheTrack() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let record: TrackRecord = try await store.insertTrack(track(1, origin: origin(1)))
        try await store.deleteTrack(id: record.id)
        let owned: [String: Int64] = try await store.ownedTracks(itemID: "porto")
        XCTAssertEqual(owned, [:])
    }

    func testTheSnapshotOfABackupCarriesIt() async throws {
        let store: LibraryStore = try LibraryStore(databaseURL: directory.appendingPathComponent("live.sqlite"))
        let record: TrackRecord = try await store.insertTrack(track(1, origin: origin(1)))
        let copy: URL = directory.appendingPathComponent("copy.sqlite")
        try await store.snapshot(to: copy)
        let restored: LibraryStore = try LibraryStore(databaseURL: copy)
        let found: TrackOrigin? = try await restored.origin(trackID: record.id)
        XCTAssertEqual(found, origin(1))
    }

    func testAVersionFifteenLibraryOpensWithNothingLost() async throws {
        let url: URL = directory.appendingPathComponent("v15.sqlite")
        do {
            let old: SQLiteConnection = try SQLiteConnection(path: url.path)
            try old.configureForLibrary()
            let result: MigrationResult = try Migrator(Array(LibrarySchema.migrations.prefix(15))).migrate(old)
            XCTAssertEqual(result, MigrationResult(from: 0, to: 15))
            try old.execute(
                """
                INSERT INTO artist (id, name, name_key, created_at) VALUES (1, 'Ivy Lane', 'ivy lane', 1);
                INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, artist_key,
                                   rec_state, rating, added_at, updated_at)
                    VALUES (1, 'h1', 'm4a', 10, 'One', 'one', 'ivy lane', 'tagged', 1, 11, 12);
                INSERT INTO track_artist (track_id, artist_id, role, position) VALUES (1, 1, 'primary', 0);
                INSERT INTO track_loudness (track_id, lufs, peak, measured_at) VALUES (1, -14, 0.9, 13);
                """)
        }
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let check: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try check.readUserVersion(), LibrarySchema.latestVersion)
        XCTAssertEqual(try scalarInt(check, "SELECT count(*) FROM pragma_foreign_key_check"), 0)
        XCTAssertEqual(try scalarInt(check, "SELECT rating FROM track WHERE id = 1"), 1)
        XCTAssertEqual(try scalarInt(check, "SELECT count(*) FROM track_loudness"), 1)
        let none: TrackOrigin? = try await store.origin(trackID: 1)
        XCTAssertNil(none)
        let stored: Bool = try await importAgain(store, trackID: 1, origin(1))
        XCTAssertTrue(stored)
        let found: TrackOrigin? = try await store.origin(trackID: 1)
        XCTAssertEqual(found, origin(1))
    }
}
