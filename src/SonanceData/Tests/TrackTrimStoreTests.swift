import Foundation
import XCTest
import SonanceCore
import SonanceData

/// A clock that advances by one millisecond on every read (the store reads it once per write).
private final class TrimClock: @unchecked Sendable {
    private let lock: NSLock = NSLock()
    private var value: Int64 = 1_700_000_000_000

    func next() -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

/// The cut of a track in the store: schema v18, `setTrim`, the played length (ADR 0064). Every name here is invented.
final class TrackTrimStoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonancetrim-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func openStore() throws -> LibraryStore {
        let clock: TrimClock = TrimClock()
        return try LibraryStore.inMemory(clock: { () -> Int64 in clock.next() })
    }

    private func makeTrack(_ number: Int, durationMs: Int? = 200_000) -> NewTrack {
        return NewTrack(
            contentHash: "trim-hash-\(number)",
            fileExtension: "m4a",
            byteSize: Int64(3000 + number),
            title: "Cut \(number)",
            artists: [ArtistCredit(name: "Ivy Lane", role: .primary)],
            album: AlbumRef(title: "Quiet Hours"),
            durationMs: durationMs
        )
    }

    private func record(_ store: LibraryStore, _ id: Int64) async throws -> TrackRecord {
        let found: TrackRecord? = try await store.track(id: id)
        return try XCTUnwrap(found)
    }

    private func total(_ store: LibraryStore, _ playlist: Int64) async throws -> Int64 {
        let found: PlaylistRecord? = try await store.playlist(id: playlist)
        return try XCTUnwrap(found).durationMs
    }

    // MARK: - Migration 18

    func testAVersionSeventeenLibraryOpensWithEveryTrackWhole() async throws {
        let url: URL = directory.appendingPathComponent("v17.sqlite")
        do {
            let old: SQLiteConnection = try SQLiteConnection(path: url.path)
            try old.configureForLibrary()
            let result: MigrationResult = try Migrator(Array(LibrarySchema.migrations.prefix(17))).migrate(old)
            XCTAssertEqual(result, MigrationResult(from: 0, to: 17))
            try old.execute(
                """
                INSERT INTO track (id, content_hash, file_ext, byte_size, duration_ms, title, title_key, rec_state,
                                   rating, added_at, updated_at) VALUES
                    (1, 'h1', 'm4a', 10, 200000, 'One', 'one', 'tagged', 1, 11, 12),
                    (2, 'h2', 'mp3', 20, NULL, 'Two', 'two', 'pending', 0, 21, 22);
                INSERT INTO playlist (id, name, created_at, updated_at) VALUES (1, 'Evening', 5, 6);
                INSERT INTO playlist_item (playlist_id, track_id, position) VALUES (1, 2, 0), (1, 1, 1);
                """)
        }
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let check: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try check.readUserVersion(), LibrarySchema.latestVersion)
        XCTAssertEqual(try scalarInt(check, "SELECT count(*) FROM track"), 2)
        XCTAssertEqual(
            try scalarInt(check, "SELECT count(*) FROM track WHERE trim_start_ms IS NULL AND trim_end_ms IS NULL"), 2)
        XCTAssertEqual(try scalarInt(check, "SELECT rating FROM track WHERE id = 1"), 1)

        let first: TrackRecord = try await record(store, 1)
        XCTAssertEqual(first.title, "One")
        XCTAssertEqual(first.updatedAt, 12)
        XCTAssertEqual(first.trim, TrackTrim.whole)
        XCTAssertEqual(first.playedMs, 200_000)
        let second: TrackRecord = try await record(store, 2)
        XCTAssertNil(second.playedMs)
        let before: Int64 = try await total(store, 1)
        XCTAssertEqual(before, 200_000)

        // The upgraded database takes cuts.
        try await store.setTrim(trackID: 1, TrackTrim(startMs: 5_000, endMs: 150_000))
        let after: Int64 = try await total(store, 1)
        XCTAssertEqual(after, 145_000)
    }

    func testTheChecksRefuseWhatACutNeverHolds() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.configureForLibrary()
        _ = try Migrator(LibrarySchema.migrations).migrate(db)
        try db.execute(
            """
            INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, rec_state, added_at, updated_at)
            VALUES (1, 'h', 'm4a', 1, 'T', 't', 'pending', 1, 1)
            """)
        let refused: [String] = [
            "trim_start_ms = 0", "trim_start_ms = -1", "trim_end_ms = 0", "trim_end_ms = -1",
            "trim_start_ms = 500, trim_end_ms = 500", "trim_start_ms = 500, trim_end_ms = 400", "trim_start_ms = 'x'",
        ]
        for values: String in refused {
            do {
                try db.execute("UPDATE track SET \(values) WHERE id = 1")
                XCTFail("must be refused: \(values)")
            } catch {
                XCTAssertTrue(error is SQLiteError, "\(error)")
            }
        }
        let accepted: [String] = [
            "trim_start_ms = 500", "trim_end_ms = 501", "trim_start_ms = NULL", "trim_end_ms = 1",
            "trim_start_ms = 900, trim_end_ms = 901", "trim_start_ms = NULL, trim_end_ms = NULL",
        ]
        for values: String in accepted {
            try db.execute("UPDATE track SET \(values) WHERE id = 1")
        }
    }

    // MARK: - Set, change, take away

    func testACutGoesInAndComesOut() async throws {
        let store: LibraryStore = try openStore()
        let before: TrackRecord = try await store.insertTrack(makeTrack(1))
        let other: TrackRecord = try await store.insertTrack(makeTrack(2))
        XCTAssertEqual(before.trim, TrackTrim.whole)
        XCTAssertEqual(before.playedMs, 200_000)

        let cases: [(TrackTrim, Int)] = [
            (TrackTrim(startMs: 12_300, endMs: 180_000), 167_700),
            (TrackTrim(startMs: 12_300, endMs: nil), 187_700),
            (TrackTrim(startMs: nil, endMs: 180_000), 180_000),
        ]
        for (cut, played): (TrackTrim, Int) in cases {
            try await store.setTrim(trackID: before.id, cut)
            let found: TrackRecord = try await record(store, before.id)
            XCTAssertEqual(found.trim, cut)
            XCTAssertEqual(found.playedMs, played)
            XCTAssertEqual(found.durationMs, 200_000, "the length of the file does not change")
            XCTAssertEqual(found.updatedAt, before.updatedAt, "a cut is not a metadata edit")
        }

        try await store.setTrim(trackID: before.id, TrackTrim.whole)
        let whole: TrackRecord = try await record(store, before.id)
        XCTAssertEqual(whole, before)
        let untouched: TrackRecord = try await record(store, other.id)
        XCTAssertEqual(untouched, other)
    }

    func testTheWholeTrackIsStoredAsNulls() async throws {
        let url: URL = directory.appendingPathComponent("library.sqlite")
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let track: TrackRecord = try await store.insertTrack(makeTrack(1))
        let check: SQLiteConnection = try SQLiteConnection(path: url.path)
        let stored: String = "SELECT count(*) FROM track WHERE trim_start_ms = 1000 AND trim_end_ms = 90000"
        let empty: String = "SELECT count(*) FROM track WHERE trim_start_ms IS NULL AND trim_end_ms IS NULL"
        try await store.setTrim(trackID: track.id, TrackTrim(startMs: 1_000, endMs: 90_000))
        XCTAssertEqual(try scalarInt(check, stored), 1)
        try await store.setTrim(trackID: track.id, TrackTrim.whole)
        XCTAssertEqual(try scalarInt(check, empty), 1)
    }

    func testCuttingAnUnknownTrackThrowsNotFound() async throws {
        let store: LibraryStore = try openStore()
        let track: TrackRecord = try await store.insertTrack(makeTrack(1))
        for cut: TrackTrim in [TrackTrim(startMs: 1_000, endMs: nil), TrackTrim.whole] {
            do {
                try await store.setTrim(trackID: track.id + 100, cut)
                XCTFail("an unknown track must throw")
            } catch {
                XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
            }
        }
        let after: TrackRecord = try await record(store, track.id)
        XCTAssertEqual(after, track)
    }

    func testEveryListReadsTheCut() async throws {
        let store: LibraryStore = try openStore()
        let track: TrackRecord = try await store.insertTrack(makeTrack(1))
        let cut: TrackTrim = TrackTrim(startMs: 2_000, endMs: 100_000)
        try await store.setTrim(trackID: track.id, cut)
        let list: PlaylistRecord = try await store.createPlaylist(name: "Evening", trackIDs: [track.id])
        let paged: TrackPage = try await store.tracks(sort: .artist, after: nil, limit: 10)
        let found: [TrackRecord] = try await store.search("cut", limit: 10)
        let listed: [TrackRecord] = try await store.playlistTracks(id: list.id)
        for rows: [TrackRecord] in [paged.rows, found, listed] {
            XCTAssertEqual(rows.map { (row: TrackRecord) -> TrackTrim in row.trim }, [cut])
        }
    }

    // MARK: - Survival and removal

    func testTheCutSurvivesEditsAndRecognition() async throws {
        let store: LibraryStore = try openStore()
        let track: TrackRecord = try await store.insertTrack(makeTrack(1))
        let cut: TrackTrim = TrackTrim(startMs: 3_000, endMs: 190_000)
        try await store.setTrim(trackID: track.id, cut)

        let match: AppliedMatch = AppliedMatch(
            title: "Lantern Road", artists: [ArtistCredit(name: "Orchid Valley")], albumTitle: "Night Maps",
            albumArtist: "Orchid Valley", year: 2011, recordingMBID: "rec-1", releaseGroupMBID: "rg-1")
        let background: Bool = try await store.applyRecognitionIfPending(
            trackID: track.id, state: .autoAccepted(score: 0.9, source: "mb_s"), match: match, candidates: [])
        XCTAssertTrue(background)
        var after: TrackRecord = try await record(store, track.id)
        XCTAssertEqual(after.title, "Lantern Road")
        XCTAssertEqual(after.trim, cut)

        after = try await store.applyRecognition(trackID: track.id, state: .userConfirmed, match: match, candidates: [])
        XCTAssertEqual(after.trim, cut)

        after = try await store.correctTrack(
            trackID: track.id, TrackCorrection(title: "Molo", version: "Live", artists: ["Orsa"], album: "Riva"))
        XCTAssertEqual(after.title, "Molo")
        XCTAssertEqual(after.trim, cut)
        XCTAssertEqual(after.durationMs, 200_000)

        after = try await store.updateMetadata(
            trackID: track.id, title: "Renamed", version: nil, artists: [ArtistCredit(name: "Other Singer")],
            album: AlbumRef(title: "Other Album"), year: 1999)
        XCTAssertEqual(after.trim, cut)
    }

    func testTheSameFileImportedAgainKeepsTheCut() async throws {
        let store: LibraryStore = try openStore()
        let batch: Int64 = try await store.createImportBatch(
            sourceKind: .folder, bookmark: nil, items: [NewImportItem(relativePath: "x.m4a", byteSize: 7)])
        let items: [ImportItemRecord] = try await store.nextQueuedImportItems(batchID: batch, limit: 1)
        let item: ImportItemRecord = try XCTUnwrap(items.first)
        let track: TrackRecord = try await store.importTrack(makeTrack(1), itemID: item.id, albumArtistTagged: false)
        let cut: TrackTrim = TrackTrim(startMs: 3_000, endMs: nil)
        try await store.setTrim(trackID: track.id, cut)
        do {
            _ = try await store.importTrack(makeTrack(1), itemID: item.id, albumArtistTagged: false)
            XCTFail("duplicate expected")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.duplicate(existingID: track.id))
        }
        let after: TrackRecord = try await record(store, track.id)
        XCTAssertEqual(after.trim, cut)

        // Deleted and imported again it is a new track, and whole.
        let removed: Bool = try await store.deleteTrack(id: track.id)
        XCTAssertTrue(removed)
        let again: TrackRecord = try await store.insertTrack(makeTrack(1))
        XCTAssertEqual(again.trim, TrackTrim.whole)
    }

    func testASnapshotCarriesTheCut() async throws {
        let store: LibraryStore = try LibraryStore(databaseURL: directory.appendingPathComponent("library.sqlite"))
        let track: TrackRecord = try await store.insertTrack(makeTrack(1))
        let cut: TrackTrim = TrackTrim(startMs: 3_000, endMs: 90_000)
        try await store.setTrim(trackID: track.id, cut)
        let target: URL = directory.appendingPathComponent("copy.sqlite")
        try await store.snapshot(to: target)
        let copy: LibraryStore = try LibraryStore(databaseURL: target)
        let copied: TrackRecord = try await record(copy, track.id)
        XCTAssertEqual(copied.trim, cut)
    }

    // MARK: - The playlists' total

    func testThePlaylistCountsWhatPlays() async throws {
        let store: LibraryStore = try openStore()
        let cases: [(durationMs: Int?, cut: TrackTrim, played: Int64)] = [
            (200_000, TrackTrim.whole, 200_000),
            (100_000, TrackTrim(startMs: 10_000, endMs: 60_000), 50_000),
            (50_000, TrackTrim(startMs: 5_000, endMs: 999_000), 45_000),
            (30_000, TrackTrim(startMs: 40_000, endMs: nil), 30_000),
            (20_000, TrackTrim(startMs: 40_000, endMs: 50_000), 20_000),
            (nil, TrackTrim(startMs: 1_000, endMs: 90_000), 0),
        ]
        var ids: [Int64] = []
        var expected: Int64 = 0
        for (number, item) in cases.enumerated() {
            let track: TrackRecord = try await store.insertTrack(makeTrack(number, durationMs: item.durationMs))
            try await store.setTrim(trackID: track.id, item.cut)
            ids.append(track.id)
            expected += item.played
        }
        let made: PlaylistRecord = try await store.createPlaylist(name: "Mix", trackIDs: ids)
        XCTAssertEqual(made.durationMs, expected)
        XCTAssertEqual(made.trackCount, cases.count)

        // The cut of a track is not an edit of the playlist, but its total follows.
        try await store.setTrim(trackID: ids[0], TrackTrim(startMs: 20_000, endMs: nil))
        let after: PlaylistRecord? = try await store.playlist(id: made.id)
        XCTAssertEqual(after?.durationMs, expected - 20_000)
        XCTAssertEqual(after?.updatedAt, made.updatedAt)
    }

    /// The rule is written twice, in SQL and in `TrackTrim`.
    func testTheSQLAndTheRulesAgree() async throws {
        let store: LibraryStore = try openStore()
        let lengths: [Int?] = [nil, 0, 1, 15_000, 60_000]
        let sides: [Int?] = [nil, 1, 14_999, 15_000, 15_001, 60_000, 60_001, Int.max]
        for (number, length) in lengths.enumerated() {
            let track: TrackRecord = try await store.insertTrack(makeTrack(number, durationMs: length))
            let list: PlaylistRecord = try await store.createPlaylist(name: "One", trackIDs: [track.id])
            for start: Int? in sides {
                for end: Int? in sides {
                    let cut: TrackTrim = TrackTrim(startMs: start, endMs: end)
                    try await store.setTrim(trackID: track.id, cut)
                    let found: TrackRecord = try await record(store, track.id)
                    let sum: Int64 = try await total(store, list.id)
                    XCTAssertEqual(sum, Int64(found.playedMs ?? 0), "file \(String(describing: length)), \(cut)")
                }
            }
        }
    }
}
