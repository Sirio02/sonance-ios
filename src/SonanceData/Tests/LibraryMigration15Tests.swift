import Foundation
import XCTest
import SonanceCore
import SonanceData

/// Migration 15 (ADR 0049, 0050, 0067). Every title and artist here is invented.
final class LibraryMigration15Tests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonancemigration15-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func scalarInt(_ db: SQLiteConnection, _ sql: String) throws -> Int64 {
        let statement: SQLiteStatement = try db.prepare(sql)
        guard try statement.step() else { return -1 }
        return statement.columnInt64(at: 0)
    }

    func testAVersionFourteenLibraryOpensWithNothingLost() async throws {
        let url: URL = directory.appendingPathComponent("v14.sqlite")
        do {
            let old: SQLiteConnection = try SQLiteConnection(path: url.path)
            try old.configureForLibrary()
            let result: MigrationResult = try Migrator(Array(LibrarySchema.migrations.prefix(14))).migrate(old)
            XCTAssertEqual(result, MigrationResult(from: 0, to: 14))
            try old.execute(
                """
                INSERT INTO artist (id, name, name_key, created_at) VALUES (1, 'Ivy Lane', 'ivy lane', 1);
                INSERT INTO album (id, title, title_key, album_artist_id, cover_file, created_at)
                    VALUES (1, 'Quiet Hours', 'quiet hours', 1, 'cover-1.jpg', 1);
                INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, artist_key, album_id,
                                   rec_state, rg_track_gain, rg_track_peak, itunnorm_gain_db, added_at, updated_at)
                    VALUES
                    (1, 'h1', 'm4a', 10, 'One', 'one', 'ivy lane', 1, 'tagged', -7.5, 0.98, NULL, 11, 12),
                    (2, 'h2', 'mp3', 20, 'Two', 'two', '', NULL, 'pending', NULL, NULL, -2.5, 21, 22);
                INSERT INTO track_artist (track_id, artist_id, role, position) VALUES (1, 1, 'primary', 0);
                INSERT INTO play_event (track_id, started_at, heard_ms, is_listen) VALUES
                    (1, 1000, 30000, 1), (1, 2000, 31000, 1), (2, 3000, 4000, 0);
                INSERT INTO playlist (id, name, created_at, updated_at) VALUES (1, 'Evening', 5, 6);
                INSERT INTO playlist_item (playlist_id, track_id, position) VALUES (1, 2, 0), (1, 1, 1);
                """)
        }
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let check: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try check.readUserVersion(), LibrarySchema.latestVersion)
        XCTAssertEqual(try scalarInt(check, "SELECT count(*) FROM pragma_foreign_key_check"), 0)
        XCTAssertEqual(try scalarInt(check, "SELECT updated_at FROM track WHERE id = 2"), 22)

        let stats: ListeningStats = try await store.listeningStats(from: 0, to: 10_000, buckets: [0, 2000])
        XCTAssertEqual(stats.listens, 2)
        XCTAssertEqual(stats.skips, 1)
        XCTAssertEqual(stats.series, [30_000, 35_000])
        XCTAssertEqual(stats.tracks.first?.track.title, "One")
        XCTAssertEqual(stats.albums.first?.coverFile, "cover-1.jpg")
        let list: [TrackRecord] = try await store.playlistTracks(id: 1)
        XCTAssertEqual(list.map { (row: TrackRecord) -> Int64 in row.id }, [2, 1])
        XCTAssertEqual(list.last?.replayGain, ReplayGainValues(trackGainDB: -7.5, trackPeak: 0.98))
        XCTAssertEqual(list.first?.itunnormGainDB, -2.5)
    }

    /// A library of an earlier release has measures: a track that has one can still be deleted, and takes it along.
    func testAStoredMeasureGoesAwayWithItsTrack() async throws {
        let url: URL = directory.appendingPathComponent("library.sqlite")
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let track: TrackRecord = try await store.insertTrack(NewTrack(
            contentHash: "loud-hash-1", fileExtension: "m4a", byteSize: 3001, title: "Measured",
            artists: [ArtistCredit(name: "Ivy Lane", role: .primary)], addedAt: 1))
        let db: SQLiteConnection = try SQLiteConnection(path: url.path)
        try db.configureForLibrary()
        try db.execute(
            "INSERT INTO track_loudness (track_id, lufs, peak, measured_at) VALUES (\(track.id), -14, 0.9, 13);")
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM track_loudness"), 1)
        let removed: Bool = try await store.deleteTrack(id: track.id)
        XCTAssertTrue(removed)
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM track_loudness"), 0)
    }
}
