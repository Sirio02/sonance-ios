import Foundation
import XCTest
import SonanceCore
import SonanceData

/// Migration 19 (ADR 0066): `track_artist` with producers, the roles of an alias, the guests of a candidate. Every title
/// and artist here is invented.
final class LibraryMigration19Tests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonancemigration19-\(UUID().uuidString)", isDirectory: true)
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

    private func roles(_ track: TrackRecord?) -> [ArtistRole]? {
        return track?.artists.map { (artist: TrackArtist) -> ArtistRole in artist.role }
    }

    /// A library of version 18 with two tracks, an alias and a candidate.
    private func makeOldLibrary(_ url: URL) throws {
        let old: SQLiteConnection = try SQLiteConnection(path: url.path)
        try old.configureForLibrary()
        let result: MigrationResult = try Migrator(Array(LibrarySchema.migrations.prefix(18))).migrate(old)
        XCTAssertEqual(result, MigrationResult(from: 0, to: 18))
        try old.execute(
            """
            INSERT INTO artist (id, name, name_key, created_at) VALUES
                (1, 'Ivy Lane', 'ivy lane', 1), (2, 'Oak Street', 'oak street', 1), (3, 'Elm Row', 'elm row', 1);
            INSERT INTO album (id, title, title_key, album_artist_id, created_at)
                VALUES (1, 'Quiet Hours', 'quiet hours', 1, 1);
            INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, artist_key, album_id, rec_state,
                               added_at, updated_at) VALUES
                (1, 'h1', 'm4a', 10, 'One', 'one', 'ivy lane', 1, 'tagged', 11, 12),
                (2, 'h2', 'm4a', 20, 'Two', 'two', 'oak street', NULL, 'to_verify', 21, 22);
            INSERT INTO track_artist (track_id, artist_id, role, position) VALUES
                (1, 1, 'primary', 0), (1, 2, 'featured', 1), (1, 3, 'featured', 2),
                (2, 2, 'primary', 0), (2, 1, 'featured', 1);
            INSERT INTO track_search (rowid, title, artists, album) VALUES
                (1, 'One', 'Ivy Lane Oak Street Elm Row', 'Quiet Hours'), (2, 'Two', 'Oak Street Ivy Lane', '');
            INSERT INTO name_alias (name_key, artist, all_artists, title, created_at)
                VALUES ('k', 'Ivy Lane', 'Ivy Lane' || char(31) || 'Oak Street', 'One', 5);
            INSERT INTO recognition_candidate (track_id, rank, source, title, artist, all_artists, score)
                VALUES (2, 0, 'mb_f', 'Two', 'Oak Street', 'Oak Street' || char(31) || 'Ivy Lane', 0.7);
            INSERT INTO play_event (track_id, started_at, heard_ms, is_listen) VALUES (1, 1000, 30000, 1);
            """)
    }

    func testTheCreditsOfAVersionEighteenLibraryBecomePrimary() async throws {
        let url: URL = directory.appendingPathComponent("v18.sqlite")
        try makeOldLibrary(url)
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let check: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try check.readUserVersion(), LibrarySchema.latestVersion)
        XCTAssertEqual(try scalarInt(check, "SELECT count(*) FROM pragma_foreign_key_check"), 0)
        XCTAssertEqual(try scalarInt(check, "SELECT count(*) FROM sqlite_master WHERE name = 'track_artist_new'"), 0)
        XCTAssertEqual(
            try scalarInt(
                check,
                """
                SELECT count(*) FROM sqlite_master
                WHERE type = 'index' AND name = 'track_artist_by_artist' AND tbl_name = 'track_artist'
                """), 1)
        XCTAssertEqual(try scalarInt(check, "SELECT count(*) FROM pragma_foreign_key_list('track_artist')"), 2)

        let first: TrackRecord? = try await store.track(id: 1)
        XCTAssertEqual(
            first?.artists.map { (artist: TrackArtist) -> String in artist.name }, ["Ivy Lane", "Oak Street", "Elm Row"])
        XCTAssertEqual(roles(first), [.primary, .primary, .primary])
        XCTAssertEqual(first?.artistKey, "ivy lane")
        XCTAssertEqual(first?.updatedAt, 12)
        let artists: [ArtistRecord] = try await store.artists()
        XCTAssertEqual(artists.map { (artist: ArtistRecord) -> Int in artist.trackCount }, [1, 2, 2])
        let plays: ListeningStats = try await store.listeningStats(from: 0, to: 5000, buckets: [])
        XCTAssertEqual(plays.artists.count, 3)

        // An alias and a candidate of before: everybody is a main artist.
        let read: NameAlias? = try await store.alias(nameKey: "k")
        let alias: NameAlias = try XCTUnwrap(read)
        XCTAssertEqual(alias.allArtists, ["Ivy Lane", "Oak Street"])
        XCTAssertEqual(alias.roles, [])
        XCTAssertEqual(AppliedMatch(alias).artists, [ArtistCredit(name: "Ivy Lane"), ArtistCredit(name: "Oak Street")])
        let candidates: [StoredCandidate] = try await store.recognitionCandidates(trackID: 2)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.allArtists, ["Oak Street", "Ivy Lane"])
        XCTAssertEqual(candidates.first?.guests, [])
    }

    func testTheNewTableTakesProducersAndStillCascades() async throws {
        let url: URL = directory.appendingPathComponent("v18.sqlite")
        try makeOldLibrary(url)
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let db: SQLiteConnection = try SQLiteConnection(path: url.path)
        try db.configureForLibrary()
        for refused: String in [
            "(2, 3, 'composer', 5)",  // no such role
            "(2, 3, 'producer', 1)",  // the position is taken
            "(99, 3, 'producer', 5)",  // no such track
        ] {
            do {
                try db.execute("INSERT INTO track_artist (track_id, artist_id, role, position) VALUES \(refused)")
                XCTFail("must be refused: \(refused)")
            } catch {
                XCTAssertTrue(error is SQLiteError)
            }
        }
        let done: TrackRecord = try await store.updateMetadata(
            trackID: 1, title: "One", version: nil,
            artists: [ArtistCredit(name: "Ivy Lane"), ArtistCredit(name: "Elm Row", role: .producer)], album: nil, year: nil)
        XCTAssertEqual(roles(done), [.primary, .producer])
        let removed: Bool = try await store.deleteTrack(id: 1)
        XCTAssertTrue(removed)
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM track_artist WHERE track_id = 1"), 0)
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM artist WHERE id = 3"), 0, "nobody uses Elm Row now")
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM track_artist"), 2)
    }
}
