import Foundation
import XCTest
import SonanceCore
import SonanceData

/// Schema v3 and the recognition side of the store (slice 4.3b, ADR 0031 #5). Every title, artist, album and path
/// here is invented.
final class RecognitionStoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonancerecognition-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func databaseURL(_ name: String = "library.sqlite") -> URL {
        return directory.appendingPathComponent(name)
    }

    private func newTrack(
        _ number: Int,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        year: Int? = nil,
        recognition: RecognitionState = .pending,
        sourceName: String? = nil,
        sourceFolder: String? = nil,
        durationMs: Int? = nil,
        addedAt: Int64? = nil
    ) -> NewTrack {
        var credits: [ArtistCredit] = []
        if let artist: String = artist { credits.append(ArtistCredit(name: artist)) }
        var ref: AlbumRef? = nil
        if let album: String = album { ref = AlbumRef(title: album) }
        return NewTrack(
            contentHash: "rec-hash-\(number)", fileExtension: "m4a", byteSize: Int64(3000 + number),
            title: title ?? "Raw Name \(number)", artists: credits, album: ref, durationMs: durationMs, year: year,
            sourceName: sourceName, recognition: recognition, addedAt: addedAt, sourceFolder: sourceFolder)
    }

    private func artistNames(_ record: TrackRecord) -> [String] {
        return record.artists.map { (artist: TrackArtist) -> String in artist.name }
    }

    private func candidate(_ rank: Int, title: String, artist: String, score: Double) -> StoredCandidate {
        return StoredCandidate(
            rank: rank, source: "mb_s", title: title, artist: artist, allArtists: [artist], album: "Some Album",
            year: 2000, recordingMBID: "rec-\(rank)", releaseGroupMBID: "rg-\(rank)", lengthMs: 200_000, score: score)
    }

    private func noForeignKeyViolations(_ db: SQLiteConnection) throws -> Bool {
        let statement: SQLiteStatement = try db.prepare("PRAGMA foreign_key_check")
        return try !statement.step()
    }

    // MARK: - Migration 3

    func testMigration3CreatesColumnsTablesAndIndexes() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.configureForLibrary()
        let result: MigrationResult = try Migrator(LibrarySchema.migrations).migrate(db)
        XCTAssertEqual(result.to, LibrarySchema.latestVersion)
        for (table, column) in [
            ("track", "source_folder"), ("track", "rec_attempts"), ("track", "rec_next_at"), ("album", "cover_file"),
        ] {
            XCTAssertEqual(
                try scalarInt(db, "SELECT count(*) FROM pragma_table_info('\(table)') WHERE name = '\(column)'"), 1,
                "\(table).\(column)")
        }
        for table: String in ["metadata_cache", "recognition_candidate", "name_alias"] {
            XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM sqlite_master WHERE name = '\(table)'"), 1, table)
        }
        for index: String in ["track_rec_queue", "track_by_source_folder", "metadata_cache_by_expiry"] {
            XCTAssertEqual(
                try scalarInt(db, "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = '\(index)'"), 1, index)
        }
        // The attempt counter defaults to 0 and the status of a cache row is constrained.
        try db.execute(
            """
            INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, rec_state, added_at, updated_at)
            VALUES (1, 'h', 'm4a', 1, 'T', 't', 'pending', 1, 1)
            """)
        XCTAssertEqual(try scalarInt(db, "SELECT rec_attempts FROM track WHERE id = 1"), 0)
        XCTAssertThrowsError(
            try db.execute(
                "INSERT INTO metadata_cache (provider, request_key, status, fetched_at, expires_at) VALUES ('p', 'k', 'bogus', 1, 2)"))
        try db.execute(
            "INSERT INTO metadata_cache (provider, request_key, status, fetched_at, expires_at) VALUES ('p', 'k', 'miss', 1, 2)")
        XCTAssertThrowsError(
            try db.execute(
                "INSERT INTO metadata_cache (provider, request_key, status, fetched_at, expires_at) VALUES ('p', 'k', 'hit', 1, 2)"))
        XCTAssertTrue(try noForeignKeyViolations(db))
    }

    func testVersionTwoDatabaseMigratesToThreeAndBackfillsTheSourceFolder() async throws {
        let url: URL = databaseURL("v2.sqlite")
        do {
            let old: SQLiteConnection = try SQLiteConnection(path: url.path)
            try old.configureForLibrary()
            let onlyTwo: Migrator = try Migrator(Array(LibrarySchema.migrations.prefix(2)))
            XCTAssertEqual(try onlyTwo.migrate(old), MigrationResult(from: 0, to: 2))
            try old.execute(
                """
                INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, rec_state, added_at, updated_at) VALUES
                    (1, 'h1', 'm4a', 10, 'One', 'one', 'pending', 1, 1),
                    (2, 'h2', 'm4a', 10, 'Two', 'two', 'pending', 2, 2),
                    (3, 'h3', 'mp3', 10, 'Three', 'three', 'pending', 3, 3),
                    (4, 'h4', 'mp3', 10, 'Four', 'four', 'pending', 4, 4),
                    (5, 'h5', 'mp3', 10, 'Five', 'five', 'pending', 5, 5);
                INSERT INTO import_batch (id, source_kind, state, created_at, updated_at) VALUES
                    (1, 'folder', 'finished', 1, 1), (2, 'files', 'finished', 1, 1), (3, 'inbox', 'finished', 1, 1);
                INSERT INTO import_item (batch_id, relative_path, byte_size, state, track_id, updated_at) VALUES
                    (1, 'Album One/01 intro.m4a', 10, 'done', 1, 1),
                    (1, 'top level.m4a', 10, 'done', 2, 1),
                    (2, 'Elsewhere/picked.mp3', 10, 'done', 3, 1),
                    (3, 'Disc 1/Side A/track.mp3', 10, 'done', 5, 1);
                """
            )
            XCTAssertEqual(try old.readUserVersion(), 2)
        }
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let inspector: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try inspector.readUserVersion(), LibrarySchema.latestVersion)
        XCTAssertTrue(try noForeignKeyViolations(inspector))
        var folders: [String?] = []
        for id: Int64 in 1...5 {
            let record: TrackRecord? = try await store.track(id: id)
            XCTAssertNotNil(record)
            folders.append(record?.sourceFolder)
        }
        // Same format as the importer: "<batch id>/" + folder, so equal folder names of two imports stay apart.
        XCTAssertEqual(folders[0], "1/Album One")
        XCTAssertEqual(folders[1], "1/")
        XCTAssertNil(folders[2], "picked files have no folder")
        XCTAssertNil(folders[3], "no import item")
        XCTAssertEqual(folders[4], "3/Disc 1/Side A")
        // Existing rows keep working and are due for recognition.
        let due: [RecognitionWorkItem] = try await store.pendingRecognition(now: 100, limit: 10)
        XCTAssertEqual(due.count, 5)
        XCTAssertEqual(due.map { (item: RecognitionWorkItem) -> Int in item.attempts }, [0, 0, 0, 0, 0])
    }

    func testNewTrackStoresItsSourceFolder() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let inRoot: TrackRecord = try await store.insertTrack(newTrack(1, sourceFolder: ""))
        let inFolder: TrackRecord = try await store.insertTrack(newTrack(2, sourceFolder: "Some/Folder"))
        let none: TrackRecord = try await store.insertTrack(newTrack(3))
        XCTAssertEqual(inRoot.sourceFolder, "")
        XCTAssertEqual(inFolder.sourceFolder, "Some/Folder")
        XCTAssertNil(none.sourceFolder)
    }

    // MARK: - Queue

    func testPendingQueueIsOldestFirstSkipsDeferredAndComesBack() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let late: TrackRecord = try await store.insertTrack(
            newTrack(1, sourceName: "late.m4a", sourceFolder: "F", durationMs: 123_000, addedAt: 300))
        let early: TrackRecord = try await store.insertTrack(newTrack(2, sourceName: "early.m4a", addedAt: 100))
        let middle: TrackRecord = try await store.insertTrack(newTrack(3, addedAt: 200))
        _ = try await store.insertTrack(newTrack(4, recognition: .tagged, addedAt: 50))
        _ = try await store.insertTrack(newTrack(5, recognition: .inbox(reason: .noMatch), addedAt: 60))

        let all: [RecognitionWorkItem] = try await store.pendingRecognition(now: 1000, limit: 10)
        XCTAssertEqual(all.map { (item: RecognitionWorkItem) -> Int64 in item.trackID }, [early.id, middle.id, late.id])
        XCTAssertEqual(all[0].sourceName, "early.m4a")
        XCTAssertEqual(all[2].sourceFolder, "F")
        XCTAssertEqual(all[2].durationMs, 123_000)
        let limited: [RecognitionWorkItem] = try await store.pendingRecognition(now: 1000, limit: 2)
        XCTAssertEqual(limited.count, 2)

        try await store.deferRecognition(trackID: early.id, until: 5000)
        let afterDefer: [RecognitionWorkItem] = try await store.pendingRecognition(now: 1000, limit: 10)
        XCTAssertEqual(afterDefer.map { (item: RecognitionWorkItem) -> Int64 in item.trackID }, [middle.id, late.id])
        let comeBack: [RecognitionWorkItem] = try await store.pendingRecognition(now: 5000, limit: 10)
        XCTAssertEqual(comeBack.first?.trackID, early.id)
        XCTAssertEqual(comeBack.first?.attempts, 1)
        try await store.deferRecognition(trackID: early.id, until: 9000)
        let again: [RecognitionWorkItem] = try await store.pendingRecognition(now: 9000, limit: 10)
        XCTAssertEqual(again.first?.attempts, 2)

        // The next wake-up: the earliest retry time after now, only among pending tracks.
        let nextBefore: Int64? = try await store.nextRecognitionDue(after: 1000)
        XCTAssertEqual(nextBefore, 9000)
        try await store.deferRecognition(trackID: middle.id, until: 7000)
        let nextEarlier: Int64? = try await store.nextRecognitionDue(after: 1000)
        XCTAssertEqual(nextEarlier, 7000)
        let nextLater: Int64? = try await store.nextRecognitionDue(after: 7000)
        XCTAssertEqual(nextLater, 9000, "a time already due is not a wake-up")
        _ = try await store.applyRecognition(trackID: early.id, state: .userConfirmed, match: nil, candidates: [])
        let nextAfterConfirm: Int64? = try await store.nextRecognitionDue(after: 7000)
        XCTAssertNil(nextAfterConfirm, "a confirmed track no longer waits")

        do {
            try await store.deferRecognition(trackID: 9999, until: 1)
            XCTFail("an unknown track must throw")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
    }

    // MARK: - Apply

    func testApplyMovesTheTrackToANewAlbumRemovesOrphansRefreshesSearchAndReplacesCandidates() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let raw: TrackRecord = try await store.insertTrack(
            newTrack(1, title: "rough cut", artist: "Placeholder Name", album: "Temp Album"))
        try await store.deferRecognition(trackID: raw.id, until: 77)
        let before: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(before.map { (album: AlbumRecord) -> String in album.title }, ["Temp Album"])

        let match: AppliedMatch = AppliedMatch(
            title: "Lantern Road", version: "Live",
            artists: [ArtistCredit(name: "Orchid Valley"), ArtistCredit(name: "Moss Choir", role: .featured)],
            albumTitle: "Harbor Lights", year: 2001, recordingMBID: "rec-1", releaseGroupMBID: "rg-1")
        let updated: TrackRecord = try await store.applyRecognition(
            trackID: raw.id, state: .autoAccepted(score: 0.92, source: "mb_s"), match: match,
            candidates: [
                candidate(1, title: "Lantern Road (alt)", artist: "Orchid Valley", score: 0.7),
                candidate(0, title: "Lantern Road", artist: "Orchid Valley", score: 0.92),
            ])
        XCTAssertEqual(updated.title, "Lantern Road")
        XCTAssertEqual(updated.titleKey, "lantern road")
        XCTAssertEqual(updated.version, "Live")
        XCTAssertEqual(artistNames(updated), ["Orchid Valley", "Moss Choir"])
        XCTAssertEqual(updated.artists.map { (artist: TrackArtist) -> ArtistRole in artist.role }, [.primary, .featured])
        XCTAssertEqual(updated.albumTitle, "Harbor Lights")
        XCTAssertEqual(updated.year, 2001)
        XCTAssertEqual(updated.recordingMBID, "rec-1")
        XCTAssertEqual(updated.releaseGroupMBID, "rg-1")
        XCTAssertNil(updated.coverFile)
        XCTAssertEqual(updated.recognition, RecognitionState.autoAccepted(score: 0.92, source: "mb_s"))

        // The old album and the placeholder artist are gone; the new ones exist.
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.map { (album: AlbumRecord) -> String in album.title }, ["Harbor Lights"])
        XCTAssertEqual(albums.first?.albumArtistName, "Orchid Valley")
        XCTAssertEqual(albums.first?.mbid, "rg-1")
        XCTAssertEqual(albums.first?.year, 2001)
        let artists: [ArtistRecord] = try await store.artists()
        XCTAssertEqual(artists.map { (artist: ArtistRecord) -> String in artist.name }, ["Moss Choir", "Orchid Valley"])

        // Full-text row follows the new metadata.
        let found: [TrackRecord] = try await store.search("lantern", limit: 5)
        XCTAssertEqual(found.map { (row: TrackRecord) -> Int64 in row.id }, [raw.id])
        let foundByAlbum: [TrackRecord] = try await store.search("harbor", limit: 5)
        XCTAssertEqual(foundByAlbum.count, 1)
        let stale: [TrackRecord] = try await store.search("rough", limit: 5)
        XCTAssertTrue(stale.isEmpty)
        let staleArtist: [TrackRecord] = try await store.search("placeholder", limit: 5)
        XCTAssertTrue(staleArtist.isEmpty)

        // The track left the pending queue.
        let due: [RecognitionWorkItem] = try await store.pendingRecognition(now: 10_000, limit: 10)
        XCTAssertTrue(due.isEmpty)

        // Candidates are stored by rank, then replaced as a whole.
        let stored: [StoredCandidate] = try await store.recognitionCandidates(trackID: raw.id)
        XCTAssertEqual(stored.map { (c: StoredCandidate) -> Int in c.rank }, [0, 1])
        XCTAssertEqual(stored.first?.title, "Lantern Road")
        XCTAssertEqual(stored.first?.allArtists, ["Orchid Valley"])
        XCTAssertEqual(stored.first?.releaseGroupMBID, "rg-0")
        XCTAssertEqual(stored.first?.score ?? 0, 0.92, accuracy: 1e-9)
        XCTAssertEqual(stored.first?.catalogSource, CatalogSource.musicBrainzSplitFree)
        try await store.applyRecognition(
            trackID: raw.id, state: .userConfirmed, match: nil,
            candidates: [candidate(0, title: "Only One", artist: "Someone", score: 0.5)])
        let replaced: [StoredCandidate] = try await store.recognitionCandidates(trackID: raw.id)
        XCTAssertEqual(replaced.map { (c: StoredCandidate) -> String in c.title }, ["Only One"])
        let unchanged: TrackRecord? = try await store.track(id: raw.id)
        XCTAssertEqual(unchanged?.title, "Lantern Road", "no match: metadata untouched")
        XCTAssertEqual(unchanged?.recognition, RecognitionState.userConfirmed)
    }

    func testApplyKeepsTheAlbumWhenNoAlbumTitleFillsMissingMbidAndNeverOverwritesAYear() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let raw: TrackRecord = try await store.insertTrack(
            newTrack(1, title: "x", artist: "Solo One", album: "Kept Album", year: 1999))
        guard let albumID: Int64 = raw.albumID else { throw TestFailure() }
        var info: AlbumCoverInfo? = try await store.albumCoverInfo(albumID: albumID)
        XCTAssertNil(info?.releaseGroupMBID)

        let first: TrackRecord = try await store.applyRecognition(
            trackID: raw.id, state: .toVerify(score: 0.7, source: "mb_f"),
            match: AppliedMatch(
                title: "New Title", artists: [ArtistCredit(name: "Solo One")], year: 2005, releaseGroupMBID: "rg-keep"),
            candidates: [])
        XCTAssertEqual(first.albumID, albumID)
        XCTAssertEqual(first.albumTitle, "Kept Album")
        XCTAssertEqual(first.year, 1999, "a known year is not overwritten")
        XCTAssertEqual(first.releaseGroupMBID, "rg-keep")
        XCTAssertEqual(first.recognition, RecognitionState.toVerify(score: 0.7, source: "mb_f"))
        XCTAssertNil(first.version)

        let second: TrackRecord = try await store.applyRecognition(
            trackID: raw.id, state: .userConfirmed,
            match: AppliedMatch(title: "Other", artists: [], releaseGroupMBID: "rg-later"), candidates: [])
        XCTAssertEqual(second.releaseGroupMBID, "rg-keep", "an album keeps the group id it already has")
        XCTAssertEqual(artistNames(second), ["Solo One"], "a match without credits keeps the credits")
        XCTAssertEqual(second.title, "Other")
        info = try await store.albumCoverInfo(albumID: albumID)
        XCTAssertEqual(info?.releaseGroupMBID, "rg-keep")

        // An empty match title keeps the current one.
        let third: TrackRecord = try await store.applyRecognition(
            trackID: raw.id, state: .userConfirmed, match: AppliedMatch(title: "   "), candidates: [])
        XCTAssertEqual(third.title, "Other")
    }

    func testApplyWithAnExplicitAlbumArtistGroupsTracksOfACompilation() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let one: TrackRecord = try await store.insertTrack(newTrack(1))
        let two: TrackRecord = try await store.insertTrack(newTrack(2))
        for (record, name) in [(one, "First Singer"), (two, "Second Singer")] {
            try await store.applyRecognition(
                trackID: record.id, state: .autoAccepted(score: 0.9, source: "mb_s"),
                match: AppliedMatch(
                    title: "Song of \(name)", artists: [ArtistCredit(name: name)], albumTitle: "Mixed Bag",
                    albumArtist: "Various Artists"),
                candidates: [])
        }
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.albumArtistName, "Various Artists")
        XCTAssertEqual(albums.first?.trackCount, 2)
    }

    func testTheRecognizerWriteSkipsATrackTheUserConfirmedMeanwhile() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let pending: TrackRecord = try await store.insertTrack(newTrack(1))
        let confirmed: TrackRecord = try await store.insertTrack(newTrack(2))
        try await store.applyRecognition(
            trackID: confirmed.id, state: .userConfirmed,
            match: AppliedMatch(title: "Chosen", artists: [ArtistCredit(name: "User Pick")]), candidates: [])
        let automatic: AppliedMatch = AppliedMatch(title: "Guess", artists: [ArtistCredit(name: "Machine")])

        let wroteConfirmed: Bool = try await store.applyRecognitionIfPending(
            trackID: confirmed.id, state: .toVerify(score: 0.7, source: "mb_s"), match: automatic, candidates: [])
        XCTAssertFalse(wroteConfirmed)
        let kept: TrackRecord? = try await store.track(id: confirmed.id)
        XCTAssertEqual(kept?.title, "Chosen")
        XCTAssertEqual(kept?.recognition, .userConfirmed)

        let wrotePending: Bool = try await store.applyRecognitionIfPending(
            trackID: pending.id, state: .toVerify(score: 0.7, source: "mb_s"), match: automatic, candidates: [])
        XCTAssertTrue(wrotePending)
        let updated: TrackRecord? = try await store.track(id: pending.id)
        XCTAssertEqual(updated?.title, "Guess")
        XCTAssertEqual(updated?.recognition, .toVerify(score: 0.7, source: "mb_s"))
    }

    func testApplyToAnUnknownTrackThrowsAndWritesNothing() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        do {
            try await store.applyRecognition(
                trackID: 42, state: .userConfirmed,
                match: AppliedMatch(title: "Ghost", artists: [ArtistCredit(name: "Nobody")], albumTitle: "Void"),
                candidates: [])
            XCTFail("an unknown track must throw")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
        let albums: [AlbumRecord] = try await store.albums()
        let artists: [ArtistRecord] = try await store.artists()
        XCTAssertTrue(albums.isEmpty)
        XCTAssertTrue(artists.isEmpty)
    }

    func testCandidatesCascadeWithTheTrackAndAreCappedAtTwenty() async throws {
        let url: URL = databaseURL("cascade.sqlite")
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let raw: TrackRecord = try await store.insertTrack(newTrack(1))
        var many: [StoredCandidate] = []
        for rank in 0..<30 {
            many.append(candidate(rank, title: "Title \(rank)", artist: "Band", score: 0.5))
        }
        // A repeated rank replaces instead of failing.
        many.append(candidate(3, title: "Duplicate Rank", artist: "Band", score: 0.4))
        try await store.applyRecognition(trackID: raw.id, state: .inbox(reason: .lowConfidence), match: nil, candidates: many)
        let stored: [StoredCandidate] = try await store.recognitionCandidates(trackID: raw.id)
        XCTAssertEqual(stored.count, 20)
        XCTAssertEqual(stored.map { (c: StoredCandidate) -> Int in c.rank }, Array(0..<20))
        XCTAssertEqual(stored[3].title, "Title 3", "the first candidate of a repeated rank wins")
        let inspector: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM recognition_candidate"), 20)
        _ = try await store.deleteTrack(id: raw.id)
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM recognition_candidate"), 0)
    }

    func testStoredCandidateAndAppliedMatchBuildFromTheCoreTypes() async throws {
        let entry: CatalogEntry = CatalogEntry(
            source: .musicBrainzFielded, title: "Quiet Harbor", primaryArtist: "Lena Fox",
            artistVariants: ["Lena Fox"], allArtists: ["Lena Fox", "Tom Reed"], lengthMs: 201_000, prior: 1.0,
            albumTitle: "Salt Air", recordingID: "rec-x", releaseGroupID: "rg-x", albumArtist: nil, year: 1987)
        let scored: ScoredCandidate = ScoredCandidate(
            entry: entry, score: 0.874, titleCoverage: 1, artistCoverage: 1, explained: 1, durationFactor: 1,
            prior: 1, songKey: "quiet harbor|lena fox")
        let stored: StoredCandidate = StoredCandidate(scored, rank: 2)
        XCTAssertEqual(stored.rank, 2)
        XCTAssertEqual(stored.source, "mb_f")
        XCTAssertEqual(stored.catalogSource, CatalogSource.musicBrainzFielded)
        XCTAssertEqual(stored.artist, "Lena Fox")
        XCTAssertEqual(stored.allArtists, ["Lena Fox", "Tom Reed"])
        XCTAssertEqual(stored.album, "Salt Air")
        XCTAssertEqual(stored.recordingMBID, "rec-x")
        XCTAssertEqual(stored.releaseGroupMBID, "rg-x")
        XCTAssertEqual(stored.lengthMs, 201_000)
        XCTAssertEqual(stored.year, 1987)
        XCTAssertEqual(stored.score, 0.874, accuracy: 1e-12)

        let match: AppliedMatch = AppliedMatch(stored, version: "Live")
        XCTAssertEqual(match.title, "Quiet Harbor")
        XCTAssertEqual(match.version, "Live")
        XCTAssertEqual(match.artists, [ArtistCredit(name: "Lena Fox"), ArtistCredit(name: "Tom Reed")])
        XCTAssertEqual(match.albumTitle, "Salt Air")
        XCTAssertEqual(match.releaseGroupMBID, "rg-x")

        // The whole round trip through the store.
        let store: LibraryStore = try LibraryStore.inMemory()
        let raw: TrackRecord = try await store.insertTrack(newTrack(1))
        try await store.applyRecognition(
            trackID: raw.id, state: .toVerify(score: scored.score, source: stored.source), match: match,
            candidates: [stored])
        let back: [StoredCandidate] = try await store.recognitionCandidates(trackID: raw.id)
        XCTAssertEqual(back, [stored])

        // The guests too (ADR 0066).
        var withGuests: CatalogEntry = entry
        withGuests.guests = ["Tom Reed"]
        let second: StoredCandidate = StoredCandidate(
            ScoredCandidate(
                entry: withGuests, score: 0.8, titleCoverage: 1, artistCoverage: 1, explained: 1, durationFactor: 1,
                prior: 1, songKey: "quiet harbor|lena fox"),
            rank: 0)
        XCTAssertEqual(second.guests, ["Tom Reed"])
        try await store.applyRecognition(
            trackID: raw.id, state: .userConfirmed, match: AppliedMatch(second), candidates: [second])
        let again: [StoredCandidate] = try await store.recognitionCandidates(trackID: raw.id)
        XCTAssertEqual(again, [second])
        let track: TrackRecord? = try await store.track(id: raw.id)
        XCTAssertEqual(track?.artists.map { (artist: TrackArtist) -> ArtistRole in artist.role }, [.primary, .featured])
    }

    // MARK: - Review lists

    func testReviewTracksPageNewestFirstAndOnlyInboxAndToVerify() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let a: TrackRecord = try await store.insertTrack(newTrack(1, recognition: .inbox(reason: .noMatch), addedAt: 100))
        let b: TrackRecord = try await store.insertTrack(
            newTrack(2, recognition: .toVerify(score: 0.7, source: "mb_s"), addedAt: 200))
        _ = try await store.insertTrack(newTrack(3, recognition: .pending, addedAt: 250))
        let c: TrackRecord = try await store.insertTrack(newTrack(4, recognition: .inbox(reason: .conflict), addedAt: 300))
        _ = try await store.insertTrack(newTrack(5, recognition: .autoAccepted(score: 0.9, source: "mb_s"), addedAt: 400))
        _ = try await store.insertTrack(newTrack(6, recognition: .userConfirmed, addedAt: 500))
        let d: TrackRecord = try await store.insertTrack(newTrack(7, recognition: .inbox(reason: .lowConfidence), addedAt: 300))

        let first: TrackPage = try await store.reviewTracks(after: nil, limit: 2)
        XCTAssertEqual(first.rows.map { (row: TrackRecord) -> Int64 in row.id }, [d.id, c.id])
        XCTAssertNotNil(first.next)
        let second: TrackPage = try await store.reviewTracks(after: first.next, limit: 2)
        XCTAssertEqual(second.rows.map { (row: TrackRecord) -> Int64 in row.id }, [b.id, a.id])
        XCTAssertNil(second.next)
        let everything: TrackPage = try await store.reviewTracks(after: nil, limit: 100)
        XCTAssertEqual(everything.rows.count, 4)
        XCTAssertNil(everything.next)
        // A cursor of the other sort order is refused.
        let titlePage: TrackPage = try await store.tracks(sort: .title, after: nil, limit: 1)
        if let titleCursor: TrackPageCursor = titlePage.next {
            do {
                _ = try await store.reviewTracks(after: titleCursor, limit: 2)
                XCTFail("a title cursor must be refused")
            } catch {
                XCTAssertEqual(error as? LibraryError, LibraryError.invalidCursor)
            }
        } else {
            XCTFail("expected a next cursor")
        }
    }

    func testTracksInSourceFolderFilterByFolderAndState() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let p1: TrackRecord = try await store.insertTrack(newTrack(1, sourceFolder: "Disc A", addedAt: 10))
        let i1: TrackRecord = try await store.insertTrack(
            newTrack(2, recognition: .inbox(reason: .noMatch), sourceFolder: "Disc A", addedAt: 20))
        _ = try await store.insertTrack(newTrack(3, recognition: .userConfirmed, sourceFolder: "Disc A", addedAt: 30))
        _ = try await store.insertTrack(newTrack(4, sourceFolder: "Disc B", addedAt: 40))
        let root: TrackRecord = try await store.insertTrack(newTrack(5, sourceFolder: "", addedAt: 50))
        _ = try await store.insertTrack(newTrack(6, addedAt: 60))

        let pendingAndInbox: [TrackRecord] = try await store.tracks(inSourceFolder: "Disc A", states: [.pending, .inbox])
        XCTAssertEqual(pendingAndInbox.map { (row: TrackRecord) -> Int64 in row.id }, [p1.id, i1.id])
        let onlyPending: [TrackRecord] = try await store.tracks(inSourceFolder: "Disc A", states: [.pending, .pending])
        XCTAssertEqual(onlyPending.map { (row: TrackRecord) -> Int64 in row.id }, [p1.id])
        let top: [TrackRecord] = try await store.tracks(inSourceFolder: "", states: [.pending])
        XCTAssertEqual(top.map { (row: TrackRecord) -> Int64 in row.id }, [root.id])
        let none: [TrackRecord] = try await store.tracks(inSourceFolder: "Disc A", states: [])
        XCTAssertTrue(none.isEmpty)
        let missing: [TrackRecord] = try await store.tracks(inSourceFolder: "Nowhere", states: [.pending])
        XCTAssertTrue(missing.isEmpty)
    }

    // MARK: - Aliases

    func testAnAliasKeepsTheRoleOfEveryName() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        try await store.saveAlias(
            NameAlias(
                nameKey: "k", artist: "Orchid Valley", allArtists: ["Orchid Valley", " ", "Moss Choir", "Orchid Valley", "Ada Moss"],
                title: "Lantern Road", roles: [.primary, .producer, .featured, .producer]))
        let read: NameAlias? = try await store.alias(nameKey: "k")
        let alias: NameAlias = try XCTUnwrap(read)
        XCTAssertEqual(alias.allArtists, ["Orchid Valley", "Moss Choir", "Orchid Valley", "Ada Moss"])
        XCTAssertEqual(alias.roles, [.primary, .featured, .producer, .primary], "the blank name takes its role away with it")

        let raw: TrackRecord = try await store.insertTrack(newTrack(1))
        let track: TrackRecord = try await store.applyRecognition(
            trackID: raw.id, state: .userConfirmed, match: AppliedMatch(alias), candidates: [])
        XCTAssertEqual(artistNames(track), ["Orchid Valley", "Moss Choir", "Orchid Valley", "Ada Moss"])
        XCTAssertEqual(
            track.artists.map { (artist: TrackArtist) -> ArtistRole in artist.role }, [.primary, .featured, .producer, .primary])
    }

    func testAliasUpsertGetAndDelete() async throws {
        let store: LibraryStore = try LibraryStore.inMemory(clock: { 4242 })
        let missing: NameAlias? = try await store.alias(nameKey: "some cleaned name")
        XCTAssertNil(missing)

        let saved: Bool = try await store.saveAlias(
            NameAlias(
                nameKey: "some cleaned name", artist: "Orchid Valley", allArtists: ["Orchid Valley", "Moss Choir"],
                title: "Lantern Road", version: "Live", album: "Harbor Lights", albumArtist: nil,
                recordingMBID: "rec-1", releaseGroupMBID: "rg-1", createdAt: 1))
        XCTAssertTrue(saved)
        let first: NameAlias? = try await store.alias(nameKey: "some cleaned name")
        XCTAssertEqual(first?.artist, "Orchid Valley")
        XCTAssertEqual(first?.allArtists, ["Orchid Valley", "Moss Choir"])
        XCTAssertEqual(first?.roles, [], "no roles were given")
        XCTAssertEqual(first?.title, "Lantern Road")
        XCTAssertEqual(first?.version, "Live")
        XCTAssertEqual(first?.album, "Harbor Lights")
        XCTAssertNil(first?.albumArtist)
        XCTAssertEqual(first?.recordingMBID, "rec-1")
        XCTAssertEqual(first?.releaseGroupMBID, "rg-1")
        XCTAssertEqual(first?.createdAt, 4242, "the store clock decides the time")

        try await store.saveAlias(NameAlias(nameKey: "some cleaned name", artist: "Another Act", title: "Second Take"))
        let second: NameAlias? = try await store.alias(nameKey: "some cleaned name")
        XCTAssertEqual(second?.artist, "Another Act")
        XCTAssertEqual(second?.allArtists, ["Another Act"], "no list means the single artist")
        XCTAssertEqual(second?.title, "Second Take")
        XCTAssertNil(second?.album)
        XCTAssertNil(second?.version)

        let refused: Bool = try await store.saveAlias(NameAlias(nameKey: "", artist: "A", title: "T"))
        XCTAssertFalse(refused)
        let refusedTitle: Bool = try await store.saveAlias(NameAlias(nameKey: "k", artist: "A", title: "  "))
        XCTAssertFalse(refusedTitle)

        if let alias: NameAlias = second {
            let match: AppliedMatch = AppliedMatch(alias)
            XCTAssertEqual(match.title, "Second Take")
            XCTAssertEqual(match.artists, [ArtistCredit(name: "Another Act")])
        }

        let removed: Bool = try await store.deleteAlias(nameKey: "some cleaned name")
        XCTAssertTrue(removed)
        let removedAgain: Bool = try await store.deleteAlias(nameKey: "some cleaned name")
        XCTAssertFalse(removedAgain)
        let gone: NameAlias? = try await store.alias(nameKey: "some cleaned name")
        XCTAssertNil(gone)
    }

    // MARK: - Metadata cache

    func testCacheHitMissExpiryReplaceAndPrune() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let body: Data = Data([0x7B, 0x7D, 0x00, 0xFF])
        let stored: Bool = try await store.storeResponse(
            provider: "musicbrainz", requestKey: "key-a", status: .hit, body: body, now: 1000, ttlMs: 500)
        XCTAssertTrue(stored)
        // A miss never keeps a body, even when the caller passes one.
        try await store.storeResponse(
            provider: "musicbrainz", requestKey: "key-b", status: .miss, body: Data([1]), now: 1000, ttlMs: 100)
        // The provider is part of the key.
        try await store.storeResponse(
            provider: "itunes", requestKey: "key-a", status: .miss, body: nil, now: 1000, ttlMs: 10_000)

        let hit: CachedResponse? = try await store.cachedResponse(provider: "musicbrainz", requestKey: "key-a", now: 1499)
        XCTAssertEqual(hit?.status, .hit)
        XCTAssertEqual(hit?.body, body)
        XCTAssertEqual(hit?.expiresAt, 1500)
        let miss: CachedResponse? = try await store.cachedResponse(provider: "musicbrainz", requestKey: "key-b", now: 1050)
        XCTAssertEqual(miss?.status, .miss)
        XCTAssertNil(miss?.body)
        let other: CachedResponse? = try await store.cachedResponse(provider: "itunes", requestKey: "key-a", now: 1050)
        XCTAssertEqual(other?.status, .miss)
        let unknown: CachedResponse? = try await store.cachedResponse(provider: "musicbrainz", requestKey: "nope", now: 1050)
        XCTAssertNil(unknown)

        let expired: CachedResponse? = try await store.cachedResponse(provider: "musicbrainz", requestKey: "key-a", now: 1500)
        XCTAssertNil(expired, "expires_at is exclusive")

        // Replacing a row restarts its clock.
        try await store.storeResponse(
            provider: "musicbrainz", requestKey: "key-a", status: .hit, body: Data([9, 9]), now: 2000, ttlMs: 1000)
        let renewed: CachedResponse? = try await store.cachedResponse(provider: "musicbrainz", requestKey: "key-a", now: 2500)
        XCTAssertEqual(renewed?.body, Data([9, 9]))

        // Prune at 2600: key-b (expired at 1100) goes, key-a (3000) and the itunes row (11000) stay.
        let pruned: Int = try await store.pruneMetadataCache(now: 2600)
        XCTAssertEqual(pruned, 1)
        let stillThere: CachedResponse? = try await store.cachedResponse(provider: "musicbrainz", requestKey: "key-a", now: 2600)
        XCTAssertNotNil(stillThere)
        let pruneAgain: Int = try await store.pruneMetadataCache(now: 2600)
        XCTAssertEqual(pruneAgain, 0)

        // Refused: empty keys and a body over the cap; a negative ttl is already expired; a huge ttl saturates.
        let emptyKey: Bool = try await store.storeResponse(
            provider: "musicbrainz", requestKey: "", status: .hit, body: body, now: 1, ttlMs: 1)
        XCTAssertFalse(emptyKey)
        let huge: Data = Data(count: 4 * 1024 * 1024 + 1)
        let oversize: Bool = try await store.storeResponse(
            provider: "musicbrainz", requestKey: "big", status: .hit, body: huge, now: 1, ttlMs: 1)
        XCTAssertFalse(oversize)
        try await store.storeResponse(
            provider: "musicbrainz", requestKey: "neg", status: .miss, body: nil, now: 5000, ttlMs: -50)
        let negative: CachedResponse? = try await store.cachedResponse(provider: "musicbrainz", requestKey: "neg", now: 5000)
        XCTAssertNil(negative)
        try await store.storeResponse(
            provider: "musicbrainz", requestKey: "forever", status: .miss, body: nil, now: 5000, ttlMs: Int64.max)
        let forever: CachedResponse? = try await store.cachedResponse(provider: "musicbrainz", requestKey: "forever", now: 6000)
        XCTAssertEqual(forever?.expiresAt, Int64.max)
    }

    // MARK: - Covers

    func testAlbumCoverInfoAndSetAlbumCover() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let raw: TrackRecord = try await store.insertTrack(newTrack(1, artist: "Cover Band", album: "Sleeve Notes"))
        guard let albumID: Int64 = raw.albumID else { throw TestFailure() }
        var info: AlbumCoverInfo? = try await store.albumCoverInfo(albumID: albumID)
        XCTAssertNil(info?.coverFile)
        XCTAssertNil(info?.releaseGroupMBID)
        XCTAssertEqual(info?.hasPalette, false)

        try await store.setAlbumCover(albumID: albumID, fileName: "rg-abc.jpg")
        try await store.setPalette(albumID: albumID, PressingPalette.classicBlack())
        info = try await store.albumCoverInfo(albumID: albumID)
        XCTAssertEqual(info?.coverFile, "rg-abc.jpg")
        XCTAssertEqual(info?.hasPalette, true)
        let reread: TrackRecord? = try await store.track(id: raw.id)
        XCTAssertEqual(reread?.coverFile, "rg-abc.jpg")
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.first?.coverFile, "rg-abc.jpg")

        try await store.setAlbumCover(albumID: albumID, fileName: nil)
        let cleared: AlbumCoverInfo? = try await store.albumCoverInfo(albumID: albumID)
        XCTAssertNil(cleared?.coverFile)

        let unknown: AlbumCoverInfo? = try await store.albumCoverInfo(albumID: 999)
        XCTAssertNil(unknown)
        do {
            try await store.setAlbumCover(albumID: 999, fileName: "x.jpg")
            XCTFail("an unknown album must throw")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
    }

    func testADownloadedCoverNeverReplacesOneChosenMeanwhile() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let raw: TrackRecord = try await store.insertTrack(newTrack(1, artist: "Cover Band", album: "Sleeve Notes"))
        guard let albumID: Int64 = raw.albumID else { throw TestFailure() }
        let first: Bool = try await store.setDownloadedCover(
            albumID: albumID, fileName: "group-a.jpg", palette: PressingPalette.classicBlack(), replacing: nil)
        XCTAssertTrue(first)
        var info: AlbumCoverInfo? = try await store.albumCoverInfo(albumID: albumID)
        XCTAssertEqual(info?.coverFile, "group-a.jpg")
        XCTAssertEqual(info?.hasPalette, true)
        // The cover of another group gives way; without a palette of its own the album keeps the one it has.
        let second: Bool = try await store.setDownloadedCover(
            albumID: albumID, fileName: "group-b.jpg", palette: nil, replacing: "group-a.jpg")
        XCTAssertTrue(second)
        info = try await store.albumCoverInfo(albumID: albumID)
        XCTAssertEqual(info?.coverFile, "group-b.jpg")
        XCTAssertEqual(info?.hasPalette, true)
        // The user chose one while the download ran, on an album with a cover and on one without.
        try await store.setAlbumCover(albumID: albumID, fileName: "1-abcdef-u.jpg")
        for current: String? in ["group-b.jpg", nil] {
            let late: Bool = try await store.setDownloadedCover(
                albumID: albumID, fileName: "group-c.jpg", palette: nil, replacing: current)
            XCTAssertFalse(late)
        }
        info = try await store.albumCoverInfo(albumID: albumID)
        XCTAssertEqual(info?.coverFile, "1-abcdef-u.jpg")
        let unknown: Bool = try await store.setDownloadedCover(
            albumID: 999, fileName: "x.jpg", palette: nil, replacing: nil)
        XCTAssertFalse(unknown)
    }

    // MARK: - Counts

    func testRecognitionCountsByState() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let empty: RecognitionCounts = try await store.recognitionCounts(now: 1000)
        XCTAssertEqual(empty, RecognitionCounts())

        _ = try await store.insertTrack(newTrack(1))
        let waiting: TrackRecord = try await store.insertTrack(newTrack(2))
        let past: TrackRecord = try await store.insertTrack(newTrack(3))
        _ = try await store.insertTrack(newTrack(4, recognition: .tagged))
        _ = try await store.insertTrack(newTrack(5, recognition: .autoAccepted(score: 0.9, source: "mb_s")))
        _ = try await store.insertTrack(newTrack(6, recognition: .autoAccepted(score: 0.95, source: "mb_s")))
        _ = try await store.insertTrack(newTrack(7, recognition: .toVerify(score: 0.7, source: "mb_f")))
        _ = try await store.insertTrack(newTrack(8, recognition: .inbox(reason: .noMatch)))
        _ = try await store.insertTrack(newTrack(9, recognition: .inbox(reason: .conflict)))
        _ = try await store.insertTrack(newTrack(10, recognition: .inbox(reason: .lowConfidence)))
        _ = try await store.insertTrack(newTrack(11, recognition: .userConfirmed))
        try await store.deferRecognition(trackID: waiting.id, until: 5000)
        try await store.deferRecognition(trackID: past.id, until: 900)

        let counts: RecognitionCounts = try await store.recognitionCounts(now: 1000)
        XCTAssertEqual(counts.pendingReady, 2, "one never deferred, one whose back-off passed")
        XCTAssertEqual(counts.pendingWaiting, 1)
        XCTAssertEqual(counts.tagged, 1)
        XCTAssertEqual(counts.autoAccepted, 2)
        XCTAssertEqual(counts.toVerify, 1)
        XCTAssertEqual(counts.inbox, 3)
        XCTAssertEqual(counts.userConfirmed, 1)
        XCTAssertEqual(counts.pending, 3)
        XCTAssertEqual(counts.total, 11)
        let later: RecognitionCounts = try await store.recognitionCounts(now: 6000)
        XCTAssertEqual(later.pendingReady, 3)
        XCTAssertEqual(later.pendingWaiting, 0)
    }

    // MARK: - Confirmations (migration 7, ADR 0035 #5b)

    func testHowATrackWasConfirmedIsKeptOnlyWhileItIsConfirmed() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let kinds: [RecognitionConfirmation?] = [.topCandidate, .topCandidate, .typed, nil]
        var ids: [Int64] = []
        for (index, kind) in kinds.enumerated() {
            let track: TrackRecord = try await store.insertTrack(newTrack(index + 1))
            ids.append(track.id)
            _ = try await store.applyRecognition(
                trackID: track.id, state: .userConfirmed, match: nil, candidates: [], confirmation: kind)
        }
        let counts: RecognitionCounts = try await store.recognitionCounts(now: 1000)
        XCTAssertEqual(counts.userConfirmed, 4)
        XCTAssertEqual(counts.confirmedBy, [.topCandidate: 2, .typed: 1])
        let audit: [RecognitionAuditEntry] = try await store.recognitionAudit()
        for (index, kind) in kinds.enumerated() where index < audit.count {
            XCTAssertEqual(audit[index].confirmation, kind)
        }
        // Another state never keeps the record, whatever the caller passes.
        _ = try await store.applyRecognition(
            trackID: ids[0], state: .inbox(reason: .noMatch), match: nil, candidates: [], confirmation: .topCandidate)
        let later: RecognitionCounts = try await store.recognitionCounts(now: 1000)
        XCTAssertEqual(later.confirmedBy, [.topCandidate: 1, .typed: 1])
    }

    func testVersionSixDatabaseTellsOldConfirmationsApartFromTheKeptCandidates() async throws {
        let url: URL = databaseURL("v6.sqlite")
        do {
            let old: SQLiteConnection = try SQLiteConnection(path: url.path)
            try old.configureForLibrary()
            let onlySix: Migrator = try Migrator(Array(LibrarySchema.migrations.prefix(6)))
            XCTAssertEqual(try onlySix.migrate(old), MigrationResult(from: 0, to: 6))
            // 1: first candidate; 2: second candidate; 3: no candidates kept; 4: first candidate without an ID;
            // 5: not confirmed; 6: two candidates without an ID, the second one applied.
            try old.execute(
                """
                INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, rec_state, recording_mbid,
                                   source_name, added_at, updated_at) VALUES
                    (1, 'h1', 'm4a', 10, 'One', 'one', 'user_confirmed', 'rec-a', 'one.m4a', 1, 1),
                    (2, 'h2', 'm4a', 10, 'Two', 'two', 'user_confirmed', 'rec-b', 'two.m4a', 2, 2),
                    (3, 'h3', 'm4a', 10, 'Three', 'three', 'user_confirmed', NULL, 'three.m4a', 3, 3),
                    (4, 'h4', 'm4a', 10, 'Four', 'four', 'user_confirmed', NULL, 'four.m4a', 4, 4),
                    (5, 'h5', 'm4a', 10, 'Five', 'five', 'auto_accepted', 'rec-a', 'five.m4a', 5, 5),
                    (6, 'h6', 'm4a', 10, 'Six', 'six', 'user_confirmed', NULL, 'six.m4a', 6, 6);
                INSERT INTO artist (id, name, name_key, created_at) VALUES (1, 'A', 'a', 1), (2, 'B', 'b', 1);
                INSERT INTO track_artist (track_id, artist_id, role, position) VALUES
                    (4, 1, 'primary', 0), (6, 2, 'primary', 0);
                INSERT INTO recognition_candidate (track_id, rank, source, title, artist, all_artists, recording_mbid, score)
                VALUES
                    (1, 0, 'mb_s', 'One', 'A', 'A', 'rec-a', 0.7), (1, 1, 'mb_s', 'One', 'A', 'A', 'rec-b', 0.6),
                    (2, 0, 'mb_s', 'Two', 'A', 'A', 'rec-a', 0.7), (2, 1, 'mb_s', 'Two', 'A', 'A', 'rec-b', 0.6),
                    (4, 0, 'it', 'Four', 'A', 'A', NULL, 0.6), (4, 1, 'it', 'Four', 'B', 'B', NULL, 0.5),
                    (6, 0, 'it', 'Six', 'A', 'A', NULL, 0.6), (6, 1, 'it', 'Six', 'B', 'B', NULL, 0.5),
                    (5, 0, 'mb_s', 'Five', 'A', 'A', 'rec-a', 0.9);
                """
            )
        }
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let audit: [RecognitionAuditEntry] = try await store.recognitionAudit()
        XCTAssertEqual(
            audit.map { (entry: RecognitionAuditEntry) -> RecognitionConfirmation? in entry.confirmation },
            [.topCandidate, .otherCandidate, nil, .topCandidate, nil, nil])
    }

    // MARK: - Enrichment (ADR 0034)

    func testImportStoresISRCAndTheTagReleaseGroupOnTheAlbum() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        var new: NewTrack = newTrack(1, title: "Lanterna", artist: "Banda Sintetica", album: "Sintetico", recognition: .tagged)
        new.recordingMBID = "rec-tag"
        new.releaseGroupMBID = "rg-tag"
        new.isrc = "ZZX0K2600001"
        let track: TrackRecord = try await store.insertTrack(new)
        XCTAssertEqual(track.recordingMBID, "rec-tag")
        XCTAssertEqual(track.releaseGroupMBID, "rg-tag")
        let items: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: 1000, limit: 10)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items.first?.isrc, "ZZX0K2600001")
        XCTAssertEqual(items.first?.albumReleaseGroupMBID, "rg-tag")
        XCTAssertEqual(items.first?.artist, "Banda Sintetica")
        XCTAssertEqual(items.first?.albumTitle, "Sintetico")
    }

    func testPendingEnrichmentTakesOnlyTaggedTracksWithoutAlbumOrCover() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let noAlbum: TrackRecord = try await store.insertTrack(
            newTrack(1, title: "Uno", artist: "Banda", recognition: .tagged, addedAt: 10))
        let bareAlbum: TrackRecord = try await store.insertTrack(
            newTrack(2, title: "Due", artist: "Banda", album: "Spoglio", recognition: .tagged, addedAt: 20))
        let covered: TrackRecord = try await store.insertTrack(
            newTrack(3, title: "Tre", artist: "Banda", album: "Coperto", recognition: .tagged, addedAt: 30))
        try await store.setAlbumCover(albumID: try XCTUnwrap(covered.albumID), fileName: "x.jpg")
        _ = try await store.insertTrack(newTrack(4, title: "Quattro", artist: "Banda", recognition: .pending, addedAt: 40))
        _ = try await store.insertTrack(newTrack(5, title: "Cinque", artist: "Banda", recognition: .userConfirmed, addedAt: 50))

        let items: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: 1000, limit: 10)
        XCTAssertEqual(items.map { (item: EnrichmentWorkItem) -> Int64 in item.trackID }, [noAlbum.id, bareAlbum.id])

        // Busy: deferred like a pending track, and a wake-up time for the recognizer.
        try await store.deferRecognition(trackID: noAlbum.id, until: 5000)
        let deferred: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: 1000, limit: 10)
        XCTAssertEqual(deferred.map { (item: EnrichmentWorkItem) -> Int64 in item.trackID }, [bareAlbum.id])
        let wake: Int64? = try await store.nextRecognitionDue(after: 1000)
        XCTAssertEqual(wake, 5000)

        // Cover Art off: a track whose album already has its release group only misses a cover, so it waits.
        var known: NewTrack = newTrack(6, title: "Sei", artist: "Banda", album: "Noto", recognition: .tagged, addedAt: 60)
        known.releaseGroupMBID = "rg-known"
        let knownTrack: TrackRecord = try await store.insertTrack(known)
        let withCovers: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: 1000, limit: 10)
        XCTAssertEqual(withCovers.map { (item: EnrichmentWorkItem) -> Int64 in item.trackID }, [bareAlbum.id, knownTrack.id])
        let withoutCovers: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: 1000, limit: 10, coverArt: false)
        XCTAssertEqual(withoutCovers.map { (item: EnrichmentWorkItem) -> Int64 in item.trackID }, [bareAlbum.id])
        try await store.markEnriched(trackID: knownTrack.id)

        // Looked up once: marked, never again, no wake-up left.
        try await store.markEnriched(trackID: noAlbum.id)
        try await store.markEnriched(trackID: bareAlbum.id)
        let none: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: 9000, limit: 10)
        XCTAssertTrue(none.isEmpty)
        let noWake: Int64? = try await store.nextRecognitionDue(after: 1000)
        XCTAssertNil(noWake)
        do {
            try await store.markEnriched(trackID: 9999)
            XCTFail("an unknown track must throw")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
    }

    func testApplyEnrichmentGivesAnAlbumOnlyToATrackWithoutOneAndKeepsTheTags() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let bare: TrackRecord = try await store.insertTrack(
            newTrack(1, title: "Lanterna", artist: "Banda Sintetica", recognition: .tagged))
        let filledNow: TrackRecord? = try await store.applyEnrichment(
            trackID: bare.id,
            fill: EnrichmentFill(
                recordingMBID: "rec-1", albumTitle: "Porto di luce", albumArtist: nil, releaseGroupMBID: "rg-1", year: 2011))
        let filled: TrackRecord = try XCTUnwrap(filledNow)
        XCTAssertEqual(filled.title, "Lanterna")
        XCTAssertEqual(artistNames(filled), ["Banda Sintetica"])
        XCTAssertEqual(filled.albumTitle, "Porto di luce")
        XCTAssertEqual(filled.releaseGroupMBID, "rg-1")
        XCTAssertEqual(filled.recordingMBID, "rec-1")
        XCTAssertEqual(filled.year, 2011)
        XCTAssertEqual(filled.recognition, RecognitionState.tagged)
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.first?.albumArtistName, "Banda Sintetica", "no album artist: the track's first artist")
        let search: [TrackRecord] = try await store.search("porto", limit: 10)
        XCTAssertEqual(search.map { (track: TrackRecord) -> Int64 in track.id }, [bare.id], "the album is searchable")

        // A track with its own album and recording ID keeps both; only the album's missing release group is set.
        var tagged: NewTrack = newTrack(2, title: "Faro", artist: "Banda Sintetica", album: "Mio Album", recognition: .tagged)
        tagged.recordingMBID = "rec-own"
        let own: TrackRecord = try await store.insertTrack(tagged)
        let keptNow: TrackRecord? = try await store.applyEnrichment(
            trackID: own.id,
            fill: EnrichmentFill(recordingMBID: "rec-other", albumTitle: "Altro Album", releaseGroupMBID: "rg-2"))
        let kept: TrackRecord = try XCTUnwrap(keptNow)
        XCTAssertEqual(kept.albumTitle, "Mio Album")
        XCTAssertEqual(kept.albumID, own.albumID)
        XCTAssertEqual(kept.recordingMBID, "rec-own")
        XCTAssertEqual(kept.releaseGroupMBID, "rg-2")
        let done: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: 1_000_000, limit: 10)
        XCTAssertTrue(done.isEmpty, "both are marked enriched")

        // Backgrounded during the cover: open again at once, no attempt counted.
        try await store.reopenEnrichment(trackID: bare.id)
        let reopened: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: 1_000_000, limit: 10)
        XCTAssertEqual(reopened.first?.trackID, bare.id)
        XCTAssertEqual(reopened.first?.attempts, 0)
        try await store.markEnriched(trackID: bare.id)

        // The cover was busy after the fill: the track opens again, waits, and comes back as cover-only.
        try await store.deferEnrichment(trackID: bare.id, until: 2_000_000)
        let waiting: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: 1_000_000, limit: 10)
        XCTAssertTrue(waiting.isEmpty)
        let again: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: 2_000_000, limit: 10)
        XCTAssertEqual(again.first?.trackID, bare.id)
        XCTAssertEqual(again.first?.albumReleaseGroupMBID, "rg-1")
        XCTAssertEqual(again.first?.attempts, 1)
    }
}
