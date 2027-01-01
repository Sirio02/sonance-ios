import Foundation
import XCTest
import SonanceCore
import SonanceData

/// The statistics of the listening events (ADR 0049). Every title and artist here is invented.
final class ListeningStatsTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonancestats-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func insert(
        _ store: LibraryStore, _ number: Int, artists: [String] = ["Ivy Lane"], album: AlbumRef? = nil
    ) async throws -> TrackRecord {
        return try await store.insertTrack(NewTrack(
            contentHash: "stat-hash-\(number)",
            fileExtension: "m4a",
            byteSize: Int64(3000 + number),
            title: "Counted \(number)",
            artists: artists.map { (name: String) -> ArtistCredit in ArtistCredit(name: name, role: .primary) },
            album: album,
            addedAt: Int64(number)
        ))
    }

    private func play(
        _ store: LibraryStore, _ track: Int64, at start: Int64, heard: Int64 = 1000, listen: Bool = true
    ) async throws {
        _ = try await store.recordPlay(trackID: track, startedAt: start, heardMs: heard, isListen: listen)
    }

    private func trackIDs(_ stats: ListeningStats) -> [Int64] {
        return stats.tracks.map { (row: TrackPlays) -> Int64 in row.track.id }
    }

    private func listens(_ stats: ListeningStats, artist: String) -> Int? {
        return stats.artists.first { (row: ArtistPlays) -> Bool in row.name == artist }?.listens
    }

    // MARK: - Period and totals

    func testAnEmptyLibraryGivesZeros() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let found: ListeningStats = try await store.listeningStats(from: 0, to: 100, buckets: [0, 50])
        XCTAssertEqual(found, ListeningStats(
            listens: 0, skips: 0, heardMs: 0, distinctTracks: 0, tracks: [], artists: [], albums: [], series: [0, 0]))
        let first: Int64? = try await store.firstPlayAt()
        XCTAssertNil(first)
    }

    func testThePeriodHoldsItsStartAndNotItsEnd() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: Int64 = try await insert(store, 1).id
        try await play(store, track, at: 99, heard: 1)
        try await play(store, track, at: 100, heard: 10)
        try await play(store, track, at: 199, heard: 100)
        try await play(store, track, at: 200, heard: 1000)
        let found: ListeningStats = try await store.listeningStats(from: 100, to: 200, buckets: [])
        XCTAssertEqual(found.listens, 2)
        XCTAssertEqual(found.heardMs, 110)
        XCTAssertEqual(found.tracks.first?.listens, 2)
        XCTAssertEqual(found.tracks.first?.heardMs, 110)
        XCTAssertEqual(found.artists.first?.heardMs, 110)
        XCTAssertEqual(found.series, [])
        let always: ListeningStats = try await store.listeningStats(from: Int64.min, to: Int64.max, buckets: [])
        XCTAssertEqual(always.heardMs, 1111)
        let nothing: ListeningStats = try await store.listeningStats(from: 200, to: 100, buckets: [120])
        XCTAssertEqual(nothing.heardMs, 0)
        XCTAssertEqual(nothing.series, [0])
        let first: Int64? = try await store.firstPlayAt()
        XCTAssertEqual(first, 99)
    }

    func testSkipsCountAsTimeAndNotAsListens() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let heard: Int64 = try await insert(store, 1).id
        let skipped: Int64 = try await insert(store, 2, artists: ["Oak Street"], album: AlbumRef(title: "Left")).id
        try await play(store, heard, at: 10, heard: 30_000)
        try await play(store, heard, at: 20, heard: 5000, listen: false)
        try await play(store, skipped, at: 30, heard: 700, listen: false)
        let found: ListeningStats = try await store.listeningStats(from: 0, to: 100, buckets: [0])
        XCTAssertEqual(found.listens, 1)
        XCTAssertEqual(found.skips, 2)
        XCTAssertEqual(found.heardMs, 35_700)
        XCTAssertEqual(found.distinctTracks, 1)
        XCTAssertEqual(trackIDs(found), [heard], "a track only skipped is not ranked")
        XCTAssertEqual(found.tracks.first?.heardMs, 35_000)
        XCTAssertEqual(found.artists.count, 1)
        XCTAssertEqual(found.albums, [])
        XCTAssertEqual(found.series, [35_700])
    }

    // MARK: - Buckets

    func testAnEventIsInOneBucketOnly() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: Int64 = try await insert(store, 1).id
        let events: [(Int64, Int64)] = [
            (100, 1), (119, 2), (120, 4), (149, 8), (150, 16), (199, 32), (200, 64), (99, 128),
        ]
        for event: (Int64, Int64) in events {
            try await play(store, track, at: event.0, heard: event.1)
        }
        // 100 and 119 come before the first bucket, 120 and 150 are edges, 180 has nothing before 199.
        let found: ListeningStats = try await store.listeningStats(from: 100, to: 200, buckets: [120, 150, 180])
        XCTAssertEqual(found.series, [12, 16, 32])
        XCTAssertEqual(found.heardMs, 63)
        XCTAssertEqual(found.listens, 6)
        let single: ListeningStats = try await store.listeningStats(from: 100, to: 200, buckets: [100])
        XCTAssertEqual(single.series, [63])
        let outside: ListeningStats = try await store.listeningStats(from: 100, to: 200, buckets: [90, 150, 300])
        XCTAssertEqual(outside.series, [15, 48, 0], "a bucket never reaches out of the period")
    }

    // MARK: - Rankings

    func testTiesGoToTheTimeHeardAndThenToTheLowerID() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        var ids: [Int64] = []
        for number: Int in 1...5 {
            let record: TrackRecord = try await insert(
                store, number, artists: ["Artist \(number)"], album: AlbumRef(title: "Album \(number)"))
            ids.append(record.id)
        }
        // Newest first, so that the order of the events cannot be what decides.
        try await play(store, ids[4], at: 1, heard: 500)
        try await play(store, ids[3], at: 2, heard: 500)
        try await play(store, ids[2], at: 3, heard: 900)
        try await play(store, ids[1], at: 4, heard: 10)
        try await play(store, ids[1], at: 5, heard: 10)
        let expected: [Int64] = [ids[1], ids[2], ids[3], ids[4]]
        let found: ListeningStats = try await store.listeningStats(from: 0, to: 100, buckets: [])
        XCTAssertEqual(trackIDs(found), expected)
        let artists: [String] = found.artists.map { (row: ArtistPlays) -> String in row.name }
        XCTAssertEqual(artists, ["Artist 2", "Artist 3", "Artist 4", "Artist 5"])
        let albums: [String] = found.albums.map { (row: AlbumPlays) -> String in row.title }
        XCTAssertEqual(albums, ["Album 2", "Album 3", "Album 4", "Album 5"])
        let short: ListeningStats = try await store.listeningStats(from: 0, to: 100, buckets: [], limit: 2)
        XCTAssertEqual(trackIDs(short), Array(expected.prefix(2)))
        XCTAssertEqual(short.artists.count, 2)
        XCTAssertEqual(short.albums.count, 2)
        XCTAssertEqual(short.listens, 5, "the limit is about the rankings only")
        XCTAssertEqual(short.distinctTracks, 4)
        let least: ListeningStats = try await store.listeningStats(from: 0, to: 100, buckets: [], limit: 0)
        XCTAssertEqual(least.tracks.count, 1)
    }

    func testEveryCreditedArtistGetsTheListenOnce() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let both: Int64 = try await insert(store, 1, artists: ["Oak Street", "Ivy Lane"]).id
        let alone: Int64 = try await insert(store, 2, artists: ["Ivy Lane"]).id
        let nobody: Int64 = try await insert(store, 3, artists: []).id
        try await play(store, both, at: 1, heard: 100)
        try await play(store, both, at: 2, heard: 100)
        try await play(store, alone, at: 3, heard: 7)
        try await play(store, nobody, at: 4, heard: 7)
        let found: ListeningStats = try await store.listeningStats(from: 0, to: 100, buckets: [])
        XCTAssertEqual(found.listens, 4)
        XCTAssertEqual(found.artists.count, 2)
        XCTAssertEqual(listens(found, artist: "Ivy Lane"), 3)
        XCTAssertEqual(listens(found, artist: "Oak Street"), 2)
        XCTAssertEqual(found.artists.first?.heardMs, 207)
        XCTAssertEqual(found.tracks.count, 3)
    }

    func testAnArtistCreditedTwiceOnATrackCountsOnce() async throws {
        let url: URL = directory.appendingPathComponent("twice.sqlite")
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let record: TrackRecord = try await insert(store, 1, artists: ["Ivy Lane", "Oak Street"])
        let artist: Int64 = try XCTUnwrap(record.artists.first?.artistID)
        // Straight into the table: the store may merge repeated credits, the statistics must not depend on it.
        let db: SQLiteConnection = try SQLiteConnection(path: url.path)
        try db.execute(
            """
            INSERT INTO track_artist (track_id, artist_id, role, position)
                VALUES (\(record.id), \(artist), 'featured', 7)
            """)
        try await play(store, record.id, at: 1, heard: 100)
        try await play(store, record.id, at: 2, heard: 100)
        let found: ListeningStats = try await store.listeningStats(from: 0, to: 100, buckets: [])
        XCTAssertEqual(found.artists.count, 2)
        XCTAssertEqual(listens(found, artist: "Ivy Lane"), 2)
        XCTAssertEqual(found.artists.first?.heardMs, 200)
    }

    /// ADR 0066 #5: a producer does not perform; an artist who also produced the track gets the listen once.
    func testAProducerIsNotInTheRanking() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let record: TrackRecord = try await store.insertTrack(NewTrack(
            contentHash: "stat-hash-1", fileExtension: "m4a", byteSize: 3001, title: "Counted",
            artists: [
                ArtistCredit(name: "Ivy Lane"), ArtistCredit(name: "Oak Street", role: .producer),
                ArtistCredit(name: "Ivy Lane", role: .producer), ArtistCredit(name: "Elm Row", role: .producer),
                ArtistCredit(name: "Elm Row", role: .featured),
            ]))
        try await play(store, record.id, at: 1, heard: 100)
        let found: ListeningStats = try await store.listeningStats(from: 0, to: 100, buckets: [])
        let names: Set<String> = Set(found.artists.map { (row: ArtistPlays) -> String in row.name })
        XCTAssertEqual(names, ["Ivy Lane", "Elm Row"])
        XCTAssertEqual(found.artists.count, 2)
        XCTAssertEqual(found.artists.map { (row: ArtistPlays) -> Int in row.listens }, [1, 1], "once each")
        XCTAssertEqual(found.artists.map { (row: ArtistPlays) -> Int64 in row.heardMs }, [100, 100])
    }

    func testAlbumsCarryTheirArtistCoverAndPalette() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let album: AlbumRef = AlbumRef(title: "Quiet Hours", artist: "Ivy Lane")
        let first: TrackRecord = try await insert(store, 1, album: album)
        let second: TrackRecord = try await insert(store, 2, artists: ["Oak Street"], album: album)
        let bare: TrackRecord = try await insert(store, 3, artists: [], album: AlbumRef(title: "Nameless"))
        let loose: TrackRecord = try await insert(store, 4)
        let albumID: Int64 = try XCTUnwrap(first.albumID)
        XCTAssertEqual(second.albumID, albumID)
        try await store.setAlbumCover(albumID: albumID, fileName: "cover-1.jpg")
        try await store.setPalette(albumID: albumID, PressingPalette.classicBlack())
        try await play(store, first.id, at: 1, heard: 10)
        try await play(store, second.id, at: 2, heard: 20)
        try await play(store, bare.id, at: 3, heard: 40)
        try await play(store, loose.id, at: 4, heard: 80)
        let found: ListeningStats = try await store.listeningStats(from: 0, to: 100, buckets: [])
        XCTAssertEqual(found.albums.count, 2, "a track without an album is in no album")
        let top: AlbumPlays = try XCTUnwrap(found.albums.first)
        XCTAssertEqual(top.albumID, albumID)
        XCTAssertEqual(top.title, "Quiet Hours")
        XCTAssertEqual(top.artistName, "Ivy Lane")
        XCTAssertEqual(top.coverFile, "cover-1.jpg")
        XCTAssertEqual(top.palette?.kind, PressingPalette.Kind.classicBlack)
        XCTAssertEqual(top.listens, 2)
        XCTAssertEqual(top.heardMs, 30)
        let other: AlbumPlays = try XCTUnwrap(found.albums.last)
        XCTAssertEqual(other.title, "Nameless")
        XCTAssertNil(other.artistName)
        XCTAssertNil(other.coverFile)
        XCTAssertNil(other.palette)
        XCTAssertEqual(found.tracks.first?.track.id, loose.id)
    }

    func testADeletedTrackLeavesTheStatistics() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let gone: Int64 = try await insert(store, 1, artists: ["Oak Street"], album: AlbumRef(title: "Left")).id
        let kept: Int64 = try await insert(store, 2).id
        try await play(store, gone, at: 1, heard: 100)
        try await play(store, kept, at: 5, heard: 10)
        _ = try await store.deleteTrack(id: gone)
        let found: ListeningStats = try await store.listeningStats(from: 0, to: 100, buckets: [0, 5])
        XCTAssertEqual(found.listens, 1)
        XCTAssertEqual(found.heardMs, 10)
        XCTAssertEqual(trackIDs(found), [kept])
        XCTAssertNil(listens(found, artist: "Oak Street"))
        XCTAssertEqual(found.albums, [])
        XCTAssertEqual(found.series, [0, 10])
        let first: Int64? = try await store.firstPlayAt()
        XCTAssertEqual(first, 5)
    }

    // MARK: - Scale

    func testTenThousandTracksAndFiftyThousandEvents() async throws {
        let url: URL = directory.appendingPathComponent("bulk.sqlite")
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let db: SQLiteConnection = try SQLiteConnection(path: url.path)
        // Every track gets 5 events (7919 and 10,000 have no common factor); one track in 5 is only skipped.
        try db.execute(
            """
            BEGIN;
            WITH RECURSIVE n(i) AS (VALUES (1) UNION ALL SELECT i + 1 FROM n WHERE i < 700)
            INSERT INTO artist (id, name, name_key, created_at) SELECT i, 'Artist ' || i, 'artist ' || i, 1 FROM n;
            WITH RECURSIVE n(i) AS (VALUES (1) UNION ALL SELECT i + 1 FROM n WHERE i < 1500)
            INSERT INTO album (id, title, title_key, album_artist_id, created_at)
                SELECT i, 'Album ' || i, 'album ' || i, i % 700 + 1, 1 FROM n;
            WITH RECURSIVE n(i) AS (VALUES (1) UNION ALL SELECT i + 1 FROM n WHERE i < 10000)
            INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, album_id, rec_state, added_at,
                               updated_at)
                SELECT i, 'bulk-' || i, 'm4a', 10, 'Song ' || i, 'song ' || i, i % 1500 + 1, 'tagged', i, i FROM n;
            INSERT INTO track_artist (track_id, artist_id, role, position)
                SELECT id, id % 700 + 1, 'primary', 0 FROM track;
            INSERT INTO track_artist (track_id, artist_id, role, position)
                SELECT id, id % 699 + 1, 'featured', 1 FROM track WHERE id % 3 = 0;
            WITH RECURSIVE n(i) AS (VALUES (0) UNION ALL SELECT i + 1 FROM n WHERE i < 49999)
            INSERT INTO play_event (track_id, started_at, heard_ms, is_listen)
                SELECT (i * 7919) % 10000 + 1, i * 1000, 60000, i % 5 <> 0 FROM n;
            COMMIT;
            """)
        let buckets: [Int64] = (0..<31).map { (index: Int) -> Int64 in Int64(index) * 1_600_000 }
        let started: Date = Date()
        let found: ListeningStats = try await store.listeningStats(from: 0, to: 50_000_000, buckets: buckets)
        let seconds: Double = Date().timeIntervalSince(started)
        print("[ListeningStatsTests] 50,000 events, 31 buckets: \(Int(seconds * 1000)) ms")
        XCTAssertEqual(found.listens, 40_000)
        XCTAssertEqual(found.skips, 10_000)
        XCTAssertEqual(found.heardMs, 3_000_000_000)
        XCTAssertEqual(found.distinctTracks, 8000)
        XCTAssertEqual(found.tracks.count, 20)
        XCTAssertEqual(found.tracks.first?.listens, 5)
        XCTAssertEqual(found.artists.count, 20)
        XCTAssertEqual(found.albums.count, 20)
        XCTAssertEqual(found.series.reduce(Int64(0), +), found.heardMs)
        XCTAssertLessThan(seconds, 3, "generous bound for a busy runner: the number is printed above")
    }

    func testTheBucketsUseTheTimeIndex() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try Migrator(LibrarySchema.migrations).migrate(db)
        for sql: String in [
            "SELECT COALESCE(sum(heard_ms), 0) FROM play_event WHERE started_at >= 1 AND started_at < 2",
            "SELECT started_at FROM play_event ORDER BY started_at LIMIT 1",
        ] {
            let plan: SQLiteStatement = try db.prepare("EXPLAIN QUERY PLAN " + sql)
            var details: String = ""
            while try plan.step() {
                details += (plan.columnText(at: 3) ?? "") + "\n"
            }
            XCTAssertTrue(details.contains("play_event_by_start"), details)
            XCTAssertFalse(details.contains("TEMP B-TREE"), details)
        }
    }
}
