import Foundation
import XCTest
import SonanceCore
import SonanceData

/// A clock that advances by one millisecond on every read (the store reads it once per write).
private final class RatingClock: @unchecked Sendable {
    private let lock: NSLock = NSLock()
    private var value: Int64 = 1_700_000_000_000

    func next() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

/// Schema v6 and the rating reads and writes of the store (slice 5.3a). Every title and artist here is invented.
final class RatingTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonancerating-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func databaseURL(_ name: String = "library.sqlite") -> URL {
        return directory.appendingPathComponent(name)
    }

    private func makeTrack(_ number: Int, artist: String = "Ivy Lane", album: String? = "Quiet Hours") -> NewTrack {
        return NewTrack(
            contentHash: "rating-hash-\(number)",
            fileExtension: "m4a",
            byteSize: Int64(3000 + number),
            title: "Rated \(number)",
            artists: [ArtistCredit(name: artist, role: .primary)],
            album: album.map { (title: String) -> AlbumRef in AlbumRef(title: title) }
        )
    }

    private func openStore(_ clock: RatingClock = RatingClock()) throws -> LibraryStore {
        return try LibraryStore(databaseURL: databaseURL(), clock: { () -> Int64 in clock.next() })
    }

    private func inspector() throws -> SQLiteConnection {
        return try SQLiteConnection(path: databaseURL().path)
    }

    private func noForeignKeyViolations(_ db: SQLiteConnection) throws -> Bool {
        let statement: SQLiteStatement = try db.prepare("PRAGMA foreign_key_check")
        return try !statement.step()
    }

    // MARK: - Migration 6

    func testMigration6AddsTheColumnsAndThePartialIndex() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.configureForLibrary()
        _ = try Migrator(LibrarySchema.migrations).migrate(db)
        XCTAssertGreaterThanOrEqual(LibrarySchema.latestVersion, 6)
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM pragma_table_info('track') WHERE name = 'rating'"), 1)
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM pragma_table_info('track') WHERE name = 'rated_at'"), 1)
        XCTAssertEqual(
            try scalarInt(db, "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = 'track_rated'"), 1)
        try db.execute(
            """
            INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, rec_state, added_at, updated_at)
            VALUES (1, 'h', 'm4a', 1, 'T', 't', 'pending', 1, 1)
            """)
        XCTAssertEqual(try scalarInt(db, "SELECT rating FROM track WHERE id = 1"), 0, "the default is unrated")
        XCTAssertEqual(try scalarInt(db, "SELECT rated_at IS NULL FROM track WHERE id = 1"), 1)
    }

    func testTheCheckRefusesAValueOutsideMinusOneToOne() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.configureForLibrary()
        _ = try Migrator(LibrarySchema.migrations).migrate(db)
        try db.execute(
            """
            INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, rec_state, added_at, updated_at)
            VALUES (1, 'h', 'm4a', 1, 'T', 't', 'pending', 1, 1)
            """)
        for bad: Int in [2, -2, 100] {
            do {
                try db.execute("UPDATE track SET rating = \(bad) WHERE id = 1")
                XCTFail("rating \(bad) must be refused")
            } catch {
                XCTAssertTrue(error is SQLiteError, "\(error)")
            }
        }
        // The accepted values.
        try db.execute("UPDATE track SET rating = 1 WHERE id = 1")
        try db.execute("UPDATE track SET rating = -1 WHERE id = 1")
        try db.execute("UPDATE track SET rating = 0 WHERE id = 1")
        XCTAssertEqual(try scalarInt(db, "SELECT rating FROM track WHERE id = 1"), 0)
    }

    func testRatedRowsQueryUsesThePartialIndex() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try Migrator(LibrarySchema.migrations).migrate(db)
        let plan: SQLiteStatement = try db.prepare("EXPLAIN QUERY PLAN SELECT id, rating FROM track WHERE rating <> 0")
        var details: String = ""
        while try plan.step() {
            details += (plan.columnText(at: 3) ?? "") + "\n"
        }
        XCTAssertTrue(details.contains("track_rated"), details)
    }

    func testVersionFiveDatabaseMigratesToSixKeepingEveryRow() async throws {
        let url: URL = databaseURL("v5.sqlite")
        do {
            let old: SQLiteConnection = try SQLiteConnection(path: url.path)
            try old.configureForLibrary()
            let onlyFive: Migrator = try Migrator(Array(LibrarySchema.migrations.prefix(5)))
            XCTAssertEqual(try onlyFive.migrate(old), MigrationResult(from: 0, to: 5))
            try old.execute(
                """
                INSERT INTO artist (id, name, name_key, created_at) VALUES (1, 'Ivy Lane', 'ivy lane', 1);
                INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, artist_key, rec_state,
                                   isrc, added_at, updated_at) VALUES
                    (1, 'h1', 'm4a', 10, 'One', 'one', 'ivy lane', 'pending', NULL, 11, 12),
                    (2, 'h2', 'flac', 20, 'Two', 'two', '', 'tagged', 'XX1234500001', 21, 22),
                    (3, 'h3', 'mp3', 30, 'Three', 'three', 'ivy lane', 'pending', NULL, 31, 32);
                INSERT INTO track_artist (track_id, artist_id, role, position) VALUES (1, 1, 'primary', 0);
                """
            )
            XCTAssertEqual(try old.readUserVersion(), 5)
        }
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let check: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try check.readUserVersion(), LibrarySchema.latestVersion)
        XCTAssertTrue(try noForeignKeyViolations(check))
        XCTAssertEqual(try scalarInt(check, "SELECT count(*) FROM track"), 3)
        XCTAssertEqual(try scalarInt(check, "SELECT count(*) FROM track WHERE rating = 0 AND rated_at IS NULL"), 3)
        // Existing data is untouched.
        XCTAssertEqual(try scalarText(check, "SELECT title FROM track WHERE id = 2"), "Two")
        XCTAssertEqual(try scalarText(check, "SELECT isrc FROM track WHERE id = 2"), "XX1234500001")
        XCTAssertEqual(try scalarInt(check, "SELECT updated_at FROM track WHERE id = 3"), 32)
        XCTAssertEqual(try scalarText(check, "SELECT artist_key FROM track WHERE id = 1"), "ivy lane")
        XCTAssertEqual(try scalarInt(check, "SELECT count(*) FROM track_artist"), 1)
        let none: [Int64: TrackRating] = try await store.ratings()
        XCTAssertTrue(none.isEmpty)
        let record: TrackRecord? = try await store.track(id: 1)
        XCTAssertEqual(record?.title, "One")
        // The upgraded database takes ratings.
        try await store.setRating(trackID: 3, .liked)
        let rated: [Int64: TrackRating] = try await store.ratings()
        XCTAssertEqual(rated, [3: TrackRating.liked])
    }

    // MARK: - Set, change, clear

    func testSetChangeAndClearARating() async throws {
        let store: LibraryStore = try openStore()
        let first: TrackRecord = try await store.insertTrack(makeTrack(1))
        let second: TrackRecord = try await store.insertTrack(makeTrack(2))
        let check: SQLiteConnection = try inspector()
        XCTAssertEqual(try scalarInt(check, "SELECT rated_at IS NULL FROM track WHERE id = \(first.id)"), 1)

        try await store.setRating(trackID: first.id, .liked)
        var rated: [Int64: TrackRating] = try await store.ratings()
        XCTAssertEqual(rated, [first.id: TrackRating.liked])
        let likedAt: Int64 = try scalarInt(check, "SELECT rated_at FROM track WHERE id = \(first.id)")
        XCTAssertGreaterThan(likedAt, 0)

        try await store.setRating(trackID: first.id, .disliked)
        try await store.setRating(trackID: second.id, .liked)
        rated = try await store.ratings()
        XCTAssertEqual(rated, [first.id: TrackRating.disliked, second.id: TrackRating.liked])
        let dislikedAt: Int64 = try scalarInt(check, "SELECT rated_at FROM track WHERE id = \(first.id)")
        XCTAssertGreaterThan(dislikedAt, likedAt)

        try await store.setRating(trackID: first.id, TrackRating.none)
        rated = try await store.ratings()
        XCTAssertEqual(rated, [second.id: TrackRating.liked])
        XCTAssertEqual(try scalarInt(check, "SELECT rating FROM track WHERE id = \(first.id)"), 0)
        let clearedAt: Int64 = try scalarInt(check, "SELECT rated_at FROM track WHERE id = \(first.id)")
        XCTAssertGreaterThan(clearedAt, dislikedAt, "clearing writes the time too")

        // Setting the same value again is harmless.
        try await store.setRating(trackID: second.id, .liked)
        rated = try await store.ratings()
        XCTAssertEqual(rated, [second.id: TrackRating.liked])
    }

    func testRatingDoesNotTouchTheTrackRecordOrItsUpdateTime() async throws {
        let store: LibraryStore = try openStore()
        let before: TrackRecord = try await store.insertTrack(makeTrack(1))
        try await store.setRating(trackID: before.id, .liked)
        let after: TrackRecord? = try await store.track(id: before.id)
        XCTAssertEqual(after, before)
    }

    func testRatingsReturnsOnlyRatedRows() async throws {
        let store: LibraryStore = try openStore()
        var ids: [Int64] = []
        for number: Int in 1...5 {
            let record: TrackRecord = try await store.insertTrack(makeTrack(number))
            ids.append(record.id)
        }
        let empty: [Int64: TrackRating] = try await store.ratings()
        XCTAssertTrue(empty.isEmpty)
        try await store.setRating(trackID: ids[1], .liked)
        try await store.setRating(trackID: ids[3], .disliked)
        try await store.setRating(trackID: ids[4], .liked)
        try await store.setRating(trackID: ids[4], TrackRating.none)
        let rated: [Int64: TrackRating] = try await store.ratings()
        XCTAssertEqual(rated, [ids[1]: TrackRating.liked, ids[3]: TrackRating.disliked])
    }

    func testRatingAnUnknownTrackThrowsNotFoundAndWritesNothing() async throws {
        let store: LibraryStore = try openStore()
        let track: TrackRecord = try await store.insertTrack(makeTrack(1))
        do {
            try await store.setRating(trackID: track.id + 100, .liked)
            XCTFail("an unknown track must throw")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
        do {
            try await store.setRating(trackID: 0, TrackRating.none)
            XCTFail("an unknown track must throw")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
        let rated: [Int64: TrackRating] = try await store.ratings()
        XCTAssertTrue(rated.isEmpty)
    }

    // MARK: - Survival and removal

    func testRatingSurvivesAMetadataUpdate() async throws {
        let store: LibraryStore = try openStore()
        let track: TrackRecord = try await store.insertTrack(makeTrack(1))
        try await store.setRating(trackID: track.id, .disliked)
        _ = try await store.updateMetadata(
            trackID: track.id, title: "Renamed", version: "Live",
            artists: [ArtistCredit(name: "Other Singer")], album: AlbumRef(title: "Other Album"), year: 1999)
        let rated: [Int64: TrackRating] = try await store.ratings()
        XCTAssertEqual(rated, [track.id: TrackRating.disliked])
        let updated: TrackRecord? = try await store.track(id: track.id)
        XCTAssertEqual(updated?.title, "Renamed")
    }

    func testRatingSurvivesARecognitionApplyAndAConfirmation() async throws {
        let store: LibraryStore = try openStore()
        let raw: TrackRecord = try await store.insertTrack(makeTrack(1, artist: "Unknown Voice", album: nil))
        try await store.setRating(trackID: raw.id, .liked)
        let match: AppliedMatch = AppliedMatch(
            title: "Lantern Road", artists: [ArtistCredit(name: "Orchid Valley")], albumTitle: "Night Maps",
            albumArtist: "Orchid Valley", year: 2011, recordingMBID: "rec-1", releaseGroupMBID: "rg-1")
        let applied: TrackRecord = try await store.applyRecognition(
            trackID: raw.id, state: .autoAccepted(score: 0.92, source: "mb_s"), match: match, candidates: [])
        XCTAssertEqual(applied.title, "Lantern Road")
        var rated: [Int64: TrackRating] = try await store.ratings()
        XCTAssertEqual(rated, [raw.id: TrackRating.liked])
        _ = try await store.applyRecognition(trackID: raw.id, state: .userConfirmed, match: nil, candidates: [])
        rated = try await store.ratings()
        XCTAssertEqual(rated, [raw.id: TrackRating.liked])

        // The background path writes the same way.
        let second: TrackRecord = try await store.insertTrack(makeTrack(2, artist: "Unknown Voice", album: nil))
        try await store.setRating(trackID: second.id, .disliked)
        let wrote: Bool = try await store.applyRecognitionIfPending(
            trackID: second.id, state: .autoAccepted(score: 0.9, source: "mb_s"), match: match, candidates: [])
        XCTAssertTrue(wrote)
        rated = try await store.ratings()
        XCTAssertEqual(rated, [raw.id: TrackRating.liked, second.id: TrackRating.disliked])
    }

    func testRatingSurvivesRecognitionStateWrites() async throws {
        let store: LibraryStore = try openStore()
        let track: TrackRecord = try await store.insertTrack(makeTrack(1))
        try await store.setRating(trackID: track.id, .liked)
        try await store.setRecognition(trackID: track.id, state: .userConfirmed)
        let rated: [Int64: TrackRating] = try await store.ratings()
        XCTAssertEqual(rated, [track.id: TrackRating.liked])
    }

    func testDeletingATrackRemovesItsRating() async throws {
        let store: LibraryStore = try openStore()
        let first: TrackRecord = try await store.insertTrack(makeTrack(1))
        let second: TrackRecord = try await store.insertTrack(makeTrack(2))
        try await store.setRating(trackID: first.id, .liked)
        try await store.setRating(trackID: second.id, .disliked)
        let removed: Bool = try await store.deleteTrack(id: first.id)
        XCTAssertTrue(removed)
        let rated: [Int64: TrackRating] = try await store.ratings()
        XCTAssertEqual(rated, [second.id: TrackRating.disliked])
    }

    // MARK: - Snapshot

    func testASnapshotCarriesTheRatings() async throws {
        let store: LibraryStore = try openStore()
        let first: TrackRecord = try await store.insertTrack(makeTrack(1))
        let second: TrackRecord = try await store.insertTrack(makeTrack(2))
        _ = try await store.insertTrack(makeTrack(3))
        try await store.setRating(trackID: first.id, .liked)
        try await store.setRating(trackID: second.id, .disliked)
        let target: URL = databaseURL("copy.sqlite")
        let info: LibrarySnapshotInfo = try await store.snapshot(to: target)
        XCTAssertEqual(info.schemaVersion, LibrarySchema.latestVersion)
        // A rating written after the snapshot is not in the copy.
        try await store.setRating(trackID: first.id, TrackRating.none)

        let copy: LibraryStore = try LibraryStore(databaseURL: target)
        let copied: [Int64: TrackRating] = try await copy.ratings()
        XCTAssertEqual(copied, [first.id: TrackRating.liked, second.id: TrackRating.disliked])
        let live: [Int64: TrackRating] = try await store.ratings()
        XCTAssertEqual(live, [second.id: TrackRating.disliked])
    }
}
