import Foundation
import XCTest
import SonanceCore
import SonanceData

/// Measured loudness in the store (ADR 0050). Every title and artist here is invented.
final class LoudnessStoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonanceloudness-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func insert(
        _ store: LibraryStore, _ number: Int, addedAt: Int64? = nil, gain: Double? = nil, peak: Double? = nil,
        itunnorm: Double? = nil
    ) async throws -> Int64 {
        let record: TrackRecord = try await store.insertTrack(NewTrack(
            contentHash: "loud-hash-\(number)",
            fileExtension: number % 2 == 0 ? "mp3" : "m4a",
            byteSize: Int64(3000 + number),
            title: "Measured \(number)",
            artists: [ArtistCredit(name: "Ivy Lane", role: .primary)],
            replayGain: ReplayGainValues(trackGainDB: gain, trackPeak: peak),
            itunnormGainDB: itunnorm,
            addedAt: addedAt ?? Int64(number)
        ))
        return record.id
    }

    private func jobIDs(_ store: LibraryStore, limit: Int = 100) async throws -> [Int64] {
        let jobs: [LoudnessJob] = try await store.loudnessJobs(limit: limit)
        return jobs.map { (job: LoudnessJob) -> Int64 in job.trackID }
    }

    private func scalarInt(_ db: SQLiteConnection, _ sql: String) throws -> Int64 {
        let statement: SQLiteStatement = try db.prepare(sql)
        guard try statement.step() else { return -1 }
        return statement.columnInt64(at: 0)
    }

    // MARK: - Jobs

    func testAnEmptyLibraryHasNothingToMeasure() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let jobs: [LoudnessJob] = try await store.loudnessJobs(limit: 10)
        XCTAssertEqual(jobs, [])
        let pending: Int = try await store.pendingLoudnessCount()
        XCTAssertEqual(pending, 0)
        let facts: [Int64: LoudnessFacts] = try await store.loudnessFacts(ids: [])
        XCTAssertEqual(facts, [:])
    }

    func testTheJobsAreTheTracksWithoutATagNewestFirst() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let old: Int64 = try await insert(store, 1, addedAt: 10)
        _ = try await insert(store, 2, addedAt: 50, gain: -6, peak: 0.9)
        let new: Int64 = try await insert(store, 3, addedAt: 40)
        let apple: Int64 = try await insert(store, 4, addedAt: 30, itunnorm: -3)
        let twin: Int64 = try await insert(store, 5, addedAt: 30)
        let peakOnly: Int64 = try await insert(store, 6, addedAt: 20, peak: 0.9)
        _ = try await insert(store, 7, addedAt: 60, gain: 0)
        let found: [Int64] = try await jobIDs(store)
        XCTAssertEqual(found, [new, twin, apple, peakOnly, old])
        let jobs: [LoudnessJob] = try await store.loudnessJobs(limit: 1)
        XCTAssertEqual(jobs, [LoudnessJob(trackID: new, contentHash: "loud-hash-3", fileExtension: "m4a")])
        let pending: Int = try await store.pendingLoudnessCount()
        XCTAssertEqual(pending, 5)
    }

    /// The gain rule ignores such a tag, so without a measure the track would never be evened out.
    func testTheJobsOfGivenTracksComeInTheOrderAsked() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let a: Int64 = try await insert(store, 1)
        let tagged: Int64 = try await insert(store, 2, gain: -3)
        let c: Int64 = try await insert(store, 3)
        let measured: Int64 = try await insert(store, 4)
        try await store.saveLoudness(trackID: measured, lufs: -9, peak: 0.9)
        let jobs: [LoudnessJob] = try await store.loudnessJobs(ids: [c, 9_999, tagged, a, measured, c])
        XCTAssertEqual(jobs.map { (job: LoudnessJob) -> Int64 in job.trackID }, [c, a])
        XCTAssertEqual(jobs.first?.contentHash, "loud-hash-3")
        let none: [LoudnessJob] = try await store.loudnessJobs(ids: [])
        XCTAssertTrue(none.isEmpty)
    }

    func testATrackWithADamagedTagIsMeasured() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let damaged: Int64 = try await insert(store, 1, gain: -900)
        _ = try await insert(store, 2, gain: 60)
        let found: [Int64] = try await jobIDs(store)
        XCTAssertEqual(found, [damaged])
    }

    func testTheListShrinksAsMeasuresAreSaved() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        var ids: [Int64] = []
        for number: Int in 1...4 {
            let id: Int64 = try await insert(store, number)
            ids.append(id)
        }
        let lufs: [Double?] = [-9.5, nil, Double.nan, -20]
        var left: [Int64] = Array(ids.reversed())
        for value: Double? in lufs {
            let before: [Int64] = try await jobIDs(store)
            XCTAssertEqual(before, left)
            let pending: Int = try await store.pendingLoudnessCount()
            XCTAssertEqual(pending, left.count)
            let next: Int64 = left.removeFirst()
            try await store.saveLoudness(trackID: next, lufs: value, peak: 0.5)
        }
        let last: [Int64] = try await jobIDs(store)
        XCTAssertEqual(last, [], "a measure with nothing to say is not asked again")
        let late: Int64 = try await insert(store, 9)
        let after: [Int64] = try await jobIDs(store)
        XCTAssertEqual(after, [late])
    }

    // MARK: - Facts

    func testTheFactsHoldTagsAndMeasure() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let tagged: Int64 = try await insert(store, 1, gain: -6.5, peak: 0.9, itunnorm: -3)
        let measured: Int64 = try await insert(store, 2, itunnorm: 1.5)
        let silent: Int64 = try await insert(store, 3)
        let unknown: Int64 = try await insert(store, 4)
        try await store.saveLoudness(trackID: measured, lufs: -9.25, peak: 1.1)
        try await store.saveLoudness(trackID: silent, lufs: nil, peak: 0)
        let found: [Int64: LoudnessFacts] = try await store.loudnessFacts(
            ids: [tagged, measured, silent, unknown, tagged, 999])
        XCTAssertEqual(found.count, 4)
        XCTAssertEqual(found[tagged], LoudnessFacts(replayGainDB: -6.5, replayPeak: 0.9, itunnormDB: -3))
        XCTAssertEqual(found[measured], LoudnessFacts(measuredLUFS: -9.25, measuredPeak: 1.1, itunnormDB: 1.5))
        XCTAssertEqual(found[silent], LoudnessFacts(measuredPeak: 0))
        XCTAssertEqual(found[unknown], LoudnessFacts())
        XCTAssertNil(found[999])
    }

    func testTheFactsOfMoreTracksThanABlock() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        var ids: [Int64] = []
        for number: Int in 1...501 {
            let id: Int64 = try await insert(store, number, gain: Double(number) / 100)
            ids.append(id)
        }
        let found: [Int64: LoudnessFacts] = try await store.loudnessFacts(ids: ids)
        XCTAssertEqual(found.count, 501)
        XCTAssertEqual(found[ids[0]]?.replayGainDB, 0.01)
        XCTAssertEqual(found[ids[500]]?.replayGainDB, 5.01)
    }

    // MARK: - Saving

    func testANewMeasureTakesThePlaceOfTheOldOne() async throws {
        let url: URL = directory.appendingPathComponent("library.sqlite")
        let store: LibraryStore = try LibraryStore(databaseURL: url, clock: { () -> Int64 in 4242 })
        let track: Int64 = try await insert(store, 1)
        try await store.saveLoudness(trackID: track, lufs: -9, peak: 0.5)
        try await store.saveLoudness(trackID: track, lufs: -12, peak: Double.infinity)
        let found: [Int64: LoudnessFacts] = try await store.loudnessFacts(ids: [track])
        XCTAssertEqual(found[track], LoudnessFacts(measuredLUFS: -12), "a peak that is not finite is unknown")
        let db: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM track_loudness"), 1)
        XCTAssertEqual(try scalarInt(db, "SELECT measured_at FROM track_loudness"), 4242)
    }

    func testAMeasureLivesAndDiesWithItsTrack() async throws {
        let url: URL = directory.appendingPathComponent("library.sqlite")
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let track: Int64 = try await insert(store, 1)
        try await store.saveLoudness(trackID: track, lufs: -9, peak: 0.5)
        _ = try await store.deleteTrack(id: track)
        let db: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM track_loudness"), 0)
        do {
            try await store.saveLoudness(trackID: track, lufs: -9, peak: 0.5)
            XCTFail("an unknown track must throw")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM track_loudness"), 0)
    }

    // MARK: - Migration 15, plan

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

        let jobs: [Int64] = try await jobIDs(store)
        XCTAssertEqual(jobs, [2])
        try await store.saveLoudness(trackID: 2, lufs: -11, peak: 0.7)
        let facts: [Int64: LoudnessFacts] = try await store.loudnessFacts(ids: [1, 2])
        XCTAssertEqual(facts[1], LoudnessFacts(replayGainDB: -7.5, replayPeak: 0.98))
        XCTAssertEqual(facts[2], LoudnessFacts(measuredLUFS: -11, measuredPeak: 0.7, itunnormDB: -2.5))
    }

    func testTheJobsAreReadWithoutASort() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try Migrator(LibrarySchema.migrations).migrate(db)
        let plan: SQLiteStatement = try db.prepare(
            """
            EXPLAIN QUERY PLAN SELECT t.id, t.content_hash, t.file_ext FROM track t
            WHERE (t.rg_track_gain IS NULL OR abs(t.rg_track_gain) > 60)
            AND NOT EXISTS (SELECT 1 FROM track_loudness m WHERE m.track_id = t.id)
            ORDER BY t.added_at DESC, t.id DESC LIMIT 10
            """)
        var details: String = ""
        while try plan.step() {
            details += (plan.columnText(at: 3) ?? "") + "\n"
        }
        XCTAssertTrue(details.contains("track_by_added"), details)
        XCTAssertFalse(details.contains("TEMP B-TREE"), details)
    }
}
