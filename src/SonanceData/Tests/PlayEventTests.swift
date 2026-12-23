import Foundation
import XCTest
import SonanceCore
import SonanceData

/// Listening events and automatic playlists in the store (ADR 0048). Every title and artist here is invented.
final class PlayEventTests: XCTestCase {
    private let now: Int64 = 1_800_000_000_000
    private let yearStart: Int64 = 1_790_000_000_000
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonanceplays-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func fileURL(_ name: String) -> URL {
        return directory.appendingPathComponent(name)
    }

    private func newTrack(_ number: Int, artists: [String] = ["Ivy Lane"], album: String? = nil) -> NewTrack {
        return NewTrack(
            contentHash: "play-hash-\(number)",
            fileExtension: "m4a",
            byteSize: Int64(3000 + number),
            title: "Played \(number)",
            artists: artists.map { (name: String) -> ArtistCredit in ArtistCredit(name: name, role: .primary) },
            album: album.map { (title: String) -> AlbumRef in AlbumRef(title: title) },
            addedAt: Int64(number)
        )
    }

    private func insert(_ store: LibraryStore, _ number: Int, album: String? = nil) async throws -> Int64 {
        let record: TrackRecord = try await store.insertTrack(newTrack(number, album: album))
        return record.id
    }

    private func ids(_ store: LibraryStore, _ playlist: AutoPlaylist) async throws -> [Int64] {
        let rows: [TrackRecord] = try await store.autoPlaylistTracks(playlist, now: now, yearStart: yearStart)
        return rows.map { (row: TrackRecord) -> Int64 in row.id }
    }

    private func scalarInt(_ db: SQLiteConnection, _ sql: String) throws -> Int64 {
        let statement: SQLiteStatement = try db.prepare(sql)
        guard try statement.step() else { return -1 }
        return statement.columnInt64(at: 0)
    }

    // MARK: - Events

    func testListensAndSkipsAreCounted() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: Int64 = try await insert(store, 1)
        let before: (listens: Int, skips: Int) = try await store.playEventCounts()
        XCTAssertEqual(before.listens, 0)
        XCTAssertEqual(before.skips, 0)
        let first: Int64 = try await store.recordPlay(trackID: track, startedAt: 10, heardMs: 30_000, isListen: true)
        let second: Int64 = try await store.recordPlay(trackID: track, startedAt: 20, heardMs: 30_000, isListen: true)
        _ = try await store.recordPlay(trackID: track, startedAt: 30, heardMs: 4_000, isListen: false)
        XCTAssertNotEqual(first, second)
        let after: (listens: Int, skips: Int) = try await store.playEventCounts()
        XCTAssertEqual(after.listens, 2)
        XCTAssertEqual(after.skips, 1)
    }

    func testListensOfOneTrackLeaveOutSkipsAndOtherTracks() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let one: Int64 = try await insert(store, 1)
        let two: Int64 = try await insert(store, 2)
        for start: Int64 in 1...3 {
            _ = try await store.recordPlay(trackID: one, startedAt: start, heardMs: 30_000, isListen: true)
        }
        _ = try await store.recordPlay(trackID: one, startedAt: 9, heardMs: 2_000, isListen: false)
        _ = try await store.recordPlay(trackID: two, startedAt: 10, heardMs: 30_000, isListen: true)
        let first: Int = try await store.listenCount(trackID: one)
        let second: Int = try await store.listenCount(trackID: two)
        let unknown: Int = try await store.listenCount(trackID: 999)
        XCTAssertEqual(first, 3)
        XCTAssertEqual(second, 1)
        XCTAssertEqual(unknown, 0)
    }

    func testAnUnknownTrackThrowsNotFoundAndWritesNothing() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        do {
            _ = try await store.recordPlay(trackID: 77, startedAt: 10, heardMs: 30_000, isListen: true)
            XCTFail("an unknown track must throw")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
        let counts: (listens: Int, skips: Int) = try await store.playEventCounts()
        XCTAssertEqual(counts.listens, 0)
    }

    func testTheTimeHeardNeverGoesDown() async throws {
        let url: URL = fileURL("library.sqlite")
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let track: Int64 = try await insert(store, 1)
        let event: Int64 = try await store.recordPlay(trackID: track, startedAt: 10, heardMs: 30_000, isListen: true)
        let negative: Int64 = try await store.recordPlay(trackID: track, startedAt: 20, heardMs: -5, isListen: false)
        let db: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try scalarInt(db, "SELECT heard_ms FROM play_event WHERE id = \(negative)"), 0)

        try await store.updatePlay(id: event, heardMs: 180_000)
        XCTAssertEqual(try scalarInt(db, "SELECT heard_ms FROM play_event WHERE id = \(event)"), 180_000)
        try await store.updatePlay(id: event, heardMs: 90_000)
        try await store.updatePlay(id: event, heardMs: -1)
        XCTAssertEqual(try scalarInt(db, "SELECT heard_ms FROM play_event WHERE id = \(event)"), 180_000)
        try await store.updatePlay(id: event + 100, heardMs: 1)  // unknown: nothing happens
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM play_event"), 2)
        XCTAssertEqual(try scalarInt(db, "SELECT started_at FROM play_event WHERE id = \(event)"), 10)
    }

    func testTheEventsGoAwayWithTheTrack() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let gone: Int64 = try await insert(store, 1)
        let kept: Int64 = try await insert(store, 2)
        _ = try await store.recordPlay(trackID: gone, startedAt: 10, heardMs: 30_000, isListen: true)
        _ = try await store.recordPlay(trackID: kept, startedAt: 20, heardMs: 30_000, isListen: true)
        _ = try await store.deleteTrack(id: gone)
        let counts: (listens: Int, skips: Int) = try await store.playEventCounts()
        XCTAssertEqual(counts.listens, 1)
        let played: [Int64] = try await ids(store, .recentlyPlayed)
        XCTAssertEqual(played, [kept])
    }

    // MARK: - Automatic playlists

    func testTheListsFollowEventsAndRatings() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let one: Int64 = try await insert(store, 1)
        let two: Int64 = try await insert(store, 2)
        let three: Int64 = try await insert(store, 3)
        _ = try await store.recordPlay(trackID: one, startedAt: yearStart - 5, heardMs: 30_000, isListen: true)
        _ = try await store.recordPlay(trackID: one, startedAt: yearStart - 4, heardMs: 30_000, isListen: true)
        _ = try await store.recordPlay(trackID: two, startedAt: yearStart, heardMs: 30_000, isListen: true)
        _ = try await store.recordPlay(trackID: three, startedAt: yearStart, heardMs: 3_000, isListen: false)
        try await store.setRating(trackID: three, .liked)

        let expected: [(AutoPlaylist, [Int64])] = [
            (.recentlyPlayed, [two, one]), (.mostPlayed, [one, two]), (.favorites, [three]), (.thisYear, [two]),
            (.favoriteArtists, [one, two, three]), (.recentlyAdded, [three, two, one]), (.neverPlayed, [three]),
        ]
        for entry: (AutoPlaylist, [Int64]) in expected {
            let found: [Int64] = try await ids(store, entry.0)
            XCTAssertEqual(found, entry.1, entry.0.rawValue)
        }
    }

    func testTheMainArtistIsTheFirstCredit() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let both: TrackRecord = try await store.insertTrack(newTrack(1, artists: ["Oak Street", "Ivy Lane"]))
        let main: TrackRecord = try await store.insertTrack(newTrack(2, artists: ["Oak Street"]))
        _ = try await store.insertTrack(newTrack(3, artists: ["Ivy Lane"]))
        _ = try await store.insertTrack(newTrack(4, artists: []))
        _ = try await store.recordPlay(trackID: both.id, startedAt: now, heardMs: 30_000, isListen: true)
        let found: [Int64] = try await ids(store, .favoriteArtists)
        XCTAssertEqual(found, [both.id, main.id], "the guest gets nothing from it")
    }

    func testTheSummariesHoldEveryListWithItsFirstFourCovers() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        // Newest first: 7 (E), 6 (no cover), 5 (D), 4 (C), 3 (B), 2 (B), 1 (A).
        let albums: [String?] = ["A", "B", "B", "C", "D", nil, "E"]
        for (index, album) in albums.enumerated() {
            let record: TrackRecord = try await store.insertTrack(newTrack(index + 1, album: album))
            if let albumID: Int64 = record.albumID, let title: String = album {
                try await store.setAlbumCover(albumID: albumID, fileName: "cover-\(title).jpg")
            }
        }
        let found: [AutoPlaylistSummary] = try await store.autoPlaylistSummaries(now: now, yearStart: yearStart)
        let order: [AutoPlaylist] = found.map { (summary: AutoPlaylistSummary) -> AutoPlaylist in summary.playlist }
        XCTAssertEqual(order, AutoPlaylist.allCases)
        let covers: [String] = ["cover-E.jpg", "cover-D.jpg", "cover-C.jpg", "cover-B.jpg"]
        for summary: AutoPlaylistSummary in found {
            let full: Bool = summary.playlist == .recentlyAdded || summary.playlist == .neverPlayed
            XCTAssertEqual(summary.trackCount, full ? 7 : 0, summary.playlist.rawValue)
            XCTAssertEqual(summary.coverFiles, full ? covers : [], summary.playlist.rawValue)
        }
    }

    // MARK: - Migrations 13 and 14, backup

    func testAVersionTwelveLibraryOpensWithNothingLost() async throws {
        let url: URL = fileURL("v12.sqlite")
        do {
            let old: SQLiteConnection = try SQLiteConnection(path: url.path)
            try old.configureForLibrary()
            let result: MigrationResult = try Migrator(Array(LibrarySchema.migrations.prefix(12))).migrate(old)
            XCTAssertEqual(result, MigrationResult(from: 0, to: 12))
            try old.execute(
                """
                INSERT INTO artist (id, name, name_key, created_at) VALUES (1, 'Ivy Lane', 'ivy lane', 1);
                INSERT INTO album (id, title, title_key, album_artist_id, cover_file, created_at)
                    VALUES (1, 'Quiet Hours', 'quiet hours', 1, 'cover-1.jpg', 1);
                INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, artist_key, album_id, rec_state,
                                   rating, rated_at, added_at, updated_at) VALUES
                    (1, 'h1', 'm4a', 10, 'One', 'one', 'ivy lane', 1, 'tagged', 1, 50, 11, 12),
                    (2, 'h2', 'mp3', 20, 'Two', 'two', '', NULL, 'pending', 0, NULL, 21, 22);
                INSERT INTO track_artist (track_id, artist_id, role, position) VALUES (1, 1, 'primary', 0);
                INSERT INTO track_lyrics (track_id, kind, plain, offset_ms, asked_at, song)
                    VALUES (1, 1, 'la la', 0, 500, 'one');
                """)
        }
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let check: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try check.readUserVersion(), LibrarySchema.latestVersion)
        XCTAssertEqual(try scalarInt(check, "SELECT count(*) FROM pragma_foreign_key_check"), 0)
        XCTAssertEqual(try scalarInt(check, "SELECT updated_at FROM track WHERE id = 2"), 22)
        XCTAssertEqual(try scalarInt(check, "SELECT asked_at FROM track_lyrics WHERE track_id = 1"), 500)
        let first: TrackRecord? = try await store.track(id: 1)
        XCTAssertEqual(first?.title, "One")
        XCTAssertEqual(first?.albumTitle, "Quiet Hours")
        XCTAssertEqual(first?.coverFile, "cover-1.jpg")
        XCTAssertEqual(first?.artists.first?.name, "Ivy Lane")
        let favorites: [Int64] = try await ids(store, .favorites)
        XCTAssertEqual(favorites, [1])
        let unheard: [Int64] = try await ids(store, .neverPlayed)
        XCTAssertEqual(unheard, [2, 1])

        _ = try await store.recordPlay(trackID: 2, startedAt: now, heardMs: 30_000, isListen: true)
        let made: PlaylistRecord = try await store.createPlaylist(name: "Evening", trackIDs: [2, 1])
        XCTAssertEqual(made.trackCount, 2)
        XCTAssertEqual(made.collage, ["cover-1.jpg"])
    }

    func testTheSnapshotCarriesTheEvents() async throws {
        let store: LibraryStore = try LibraryStore(databaseURL: fileURL("live.sqlite"))
        let track: Int64 = try await insert(store, 1)
        _ = try await store.recordPlay(trackID: track, startedAt: now, heardMs: 30_000, isListen: true)
        _ = try await store.recordPlay(trackID: track, startedAt: now, heardMs: 3_000, isListen: false)
        try await store.snapshot(to: fileURL("copy.sqlite"))
        let copy: LibraryStore = try LibraryStore(databaseURL: fileURL("copy.sqlite"))
        let counts: (listens: Int, skips: Int) = try await copy.playEventCounts()
        XCTAssertEqual(counts.listens, 1)
        XCTAssertEqual(counts.skips, 1)
        let played: [Int64] = try await ids(copy, .mostPlayed)
        XCTAssertEqual(played, [track])
    }

    func testDeletingATrackUsesTheIndexes() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try Migrator(LibrarySchema.migrations).migrate(db)
        for (sql, index): (String, String) in [
            ("SELECT id FROM play_event WHERE track_id = 1", "play_event_by_track"),
            ("SELECT count(*) FROM play_event WHERE track_id = 1 AND is_listen = 1", "play_event_by_track"),
            ("SELECT position FROM playlist_item WHERE track_id = 1", "playlist_item_by_track"),
            (
                "SELECT track_id FROM playlist_item WHERE playlist_id = 1 ORDER BY position, track_id",
                "playlist_item_by_position"
            ),
        ] {
            let plan: SQLiteStatement = try db.prepare("EXPLAIN QUERY PLAN " + sql)
            var details: String = ""
            while try plan.step() {
                details += (plan.columnText(at: 3) ?? "") + "\n"
            }
            XCTAssertTrue(details.contains(index), details)
            XCTAssertFalse(details.contains("TEMP B-TREE"), details)
        }
    }
}
