import Foundation
import XCTest
import SonanceCore
import SonanceData

/// Schema v4 and the browsing reads of the store (slice 4.4a, ADR 0032 #2-#4): the artist sort and its key, album and
/// artist pages, album / artist search, random tracks. Every title, artist and album here is invented.
final class LibraryBrowseTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonancebrowse-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func databaseURL(_ name: String = "library.sqlite") -> URL {
        return directory.appendingPathComponent(name)
    }

    private func makeTrack(
        _ number: Int,
        title: String? = nil,
        artists: [ArtistCredit] = [],
        album: AlbumRef? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        year: Int? = nil
    ) -> NewTrack {
        return NewTrack(
            contentHash: "browse-hash-\(number)",
            fileExtension: "m4a",
            byteSize: Int64(2000 + number),
            title: title ?? "Track \(number)",
            artists: artists,
            album: album,
            trackNumber: trackNumber,
            discNumber: discNumber,
            year: year
        )
    }

    private func padded(_ number: Int) -> String {
        let text: String = String(number)
        return String(repeating: "0", count: max(0, 3 - text.count)) + text
    }

    private func ids(_ rows: [TrackRecord]) -> [Int64] {
        return rows.map { (row: TrackRecord) -> Int64 in row.id }
    }

    private func titles(_ rows: [TrackRecord]) -> [String] {
        return rows.map { (row: TrackRecord) -> String in row.title }
    }

    private func albumTitles(_ rows: [AlbumRecord]) -> [String] {
        return rows.map { (row: AlbumRecord) -> String in row.title }
    }

    private func artistNames(_ rows: [ArtistRecord]) -> [String] {
        return rows.map { (row: ArtistRecord) -> String in row.name }
    }

    private func noForeignKeyViolations(_ db: SQLiteConnection) throws -> Bool {
        let statement: SQLiteStatement = try db.prepare("PRAGMA foreign_key_check")
        return try !statement.step()
    }

    private func collectArtistPages(_ store: LibraryStore, size: Int) async throws -> (ids: [Int64], pages: Int) {
        var cursor: TrackPageCursor? = nil
        var collected: [Int64] = []
        var pages: Int = 0
        repeat {
            let page: TrackPage = try await store.tracks(sort: .artist, after: cursor, limit: size)
            XCTAssertLessThanOrEqual(page.rows.count, size)
            collected += ids(page.rows)
            cursor = page.next
            pages += 1
            if pages > 1000 {
                XCTFail("paging does not terminate")
                break
            }
        } while cursor != nil
        return (collected, pages)
    }

    /// The artist order computed in Swift: artists first by (artist key, title key, id), tracks without an artist
    /// after them by (title key, id).
    private func expectedArtistOrder(_ rows: [TrackRecord]) -> [Int64] {
        let sorted: [TrackRecord] = rows.sorted { (a: TrackRecord, b: TrackRecord) -> Bool in
            let aNone: Bool = a.artistKey.isEmpty
            let bNone: Bool = b.artistKey.isEmpty
            if aNone != bNone { return !aNone }
            if a.artistKey != b.artistKey { return a.artistKey < b.artistKey }
            if a.titleKey != b.titleKey { return a.titleKey < b.titleKey }
            return a.id < b.id
        }
        return ids(sorted)
    }

    // MARK: - Migration 4

    func testMigration4AddsTheColumnAndTheIndex() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.configureForLibrary()
        let result: MigrationResult = try Migrator(LibrarySchema.migrations).migrate(db)
        XCTAssertEqual(result.to, LibrarySchema.latestVersion)
        XCTAssertGreaterThanOrEqual(LibrarySchema.latestVersion, 4)
        XCTAssertEqual(
            try scalarInt(db, "SELECT count(*) FROM pragma_table_info('track') WHERE name = 'artist_key'"), 1)
        XCTAssertEqual(
            try scalarInt(db, "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = 'track_by_artist'"), 1)
        // The default is the empty key (a track without credits).
        try db.execute(
            """
            INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, rec_state, added_at, updated_at)
            VALUES (1, 'h', 'm4a', 1, 'T', 't', 'pending', 1, 1)
            """)
        XCTAssertEqual(try scalarText(db, "SELECT artist_key FROM track WHERE id = 1"), "")
        XCTAssertTrue(try noForeignKeyViolations(db))
    }

    func testArtistOrderPlanUsesTheIndexWithoutASortStep() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try Migrator(LibrarySchema.migrations).migrate(db)
        let queries: [String] = [
            "EXPLAIN QUERY PLAN SELECT id FROM track WHERE (artist_key, title_key, id) > ('a', 'b', 1) "
                + "ORDER BY artist_key, title_key, id LIMIT 10",
            "EXPLAIN QUERY PLAN SELECT id FROM track WHERE artist_key > '' ORDER BY artist_key, title_key, id LIMIT 10",
            "EXPLAIN QUERY PLAN SELECT id FROM track WHERE artist_key = '' AND (title_key, id) > ('b', 1) "
                + "ORDER BY title_key, id LIMIT 10",
        ]
        for (offset, sql) in queries.enumerated() {
            let plan: SQLiteStatement = try db.prepare(sql)
            var details: String = ""
            while try plan.step() {
                details += (plan.columnText(at: 3) ?? "") + "\n"
            }
            if offset < 2 {
                // The no-artist group may be served by the title index as well; only the artist walks must use ours.
                XCTAssertTrue(details.contains("track_by_artist"), details)
            }
            XCTAssertFalse(details.contains("TEMP B-TREE"), details)
        }
    }

    func testVersionThreeDatabaseMigratesToFourAndBackfillsTheArtistKey() async throws {
        let url: URL = databaseURL("v3.sqlite")
        do {
            let old: SQLiteConnection = try SQLiteConnection(path: url.path)
            try old.configureForLibrary()
            let onlyThree: Migrator = try Migrator(Array(LibrarySchema.migrations.prefix(3)))
            XCTAssertEqual(try onlyThree.migrate(old), MigrationResult(from: 0, to: 3))
            try old.execute(
                """
                INSERT INTO artist (id, name, name_key, created_at) VALUES
                    (1, 'Zoe Marlowe', 'zoe marlowe', 1), (2, 'Ann Guest', 'ann guest', 1);
                INSERT INTO track (id, content_hash, file_ext, byte_size, title, title_key, rec_state, added_at, updated_at) VALUES
                    (1, 'h1', 'm4a', 10, 'One', 'one', 'pending', 1, 1),
                    (2, 'h2', 'm4a', 10, 'Two', 'two', 'pending', 2, 2),
                    (3, 'h3', 'm4a', 10, 'Three', 'three', 'pending', 3, 3),
                    (4, 'h4', 'm4a', 10, 'Four', 'four', 'pending', 4, 4);
                INSERT INTO track_artist (track_id, artist_id, role, position) VALUES
                    (1, 1, 'primary', 0), (1, 2, 'featured', 1),
                    (2, 2, 'primary', 0), (2, 1, 'featured', 1),
                    (4, 2, 'featured', 0);
                """
            )
            XCTAssertEqual(try old.readUserVersion(), 3)
        }
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let inspector: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try inspector.readUserVersion(), LibrarySchema.latestVersion)
        XCTAssertTrue(try noForeignKeyViolations(inspector))
        XCTAssertEqual(try scalarText(inspector, "SELECT artist_key FROM track WHERE id = 1"), "zoe marlowe")
        XCTAssertEqual(try scalarText(inspector, "SELECT artist_key FROM track WHERE id = 2"), "ann guest")
        XCTAssertEqual(try scalarText(inspector, "SELECT artist_key FROM track WHERE id = 3"), "", "no credits")
        XCTAssertEqual(try scalarText(inspector, "SELECT artist_key FROM track WHERE id = 4"), "ann guest", "position 0 decides")
        let record: TrackRecord? = try await store.track(id: 1)
        XCTAssertEqual(record?.artistKey, "zoe marlowe")
        // Artists first (by key, then title key), the track without an artist last.
        let page: TrackPage = try await store.tracks(sort: .artist, after: nil, limit: 10)
        XCTAssertEqual(ids(page.rows), [4, 2, 1, 3])
        XCTAssertNil(page.next)
    }

    // MARK: - artist_key maintenance

    func testArtistKeyFollowsInsertUpdateAndRecognition() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let lead: TrackRecord = try await store.insertTrack(makeTrack(
            1, title: "Lead Song",
            artists: [ArtistCredit(name: "Zo\u{00EB} Marlowe"), ArtistCredit(name: "Guest One", role: .featured)]))
        XCTAssertEqual(lead.artistKey, "zoe marlowe")
        let none: TrackRecord = try await store.insertTrack(makeTrack(2, title: "No Credits"))
        XCTAssertEqual(none.artistKey, "")
        // Position 0 decides even for a featured credit; a blank credit is dropped before the positions are set.
        let featuredFirst: TrackRecord = try await store.insertTrack(makeTrack(
            3, artists: [ArtistCredit(name: "Feat First", role: .featured), ArtistCredit(name: "Main Act")]))
        XCTAssertEqual(featuredFirst.artistKey, "feat first")
        let blankFirst: TrackRecord = try await store.insertTrack(makeTrack(
            4, artists: [ArtistCredit(name: "   "), ArtistCredit(name: "Real Name")]))
        XCTAssertEqual(blankFirst.artistKey, "real name")

        // updateMetadata: new credits, then none at all.
        let renamed: TrackRecord = try await store.updateMetadata(
            trackID: lead.id, title: "Lead Song", version: nil,
            artists: [ArtistCredit(name: "Bea Quill"), ArtistCredit(name: "Zo\u{00EB} Marlowe", role: .featured)],
            album: nil, year: nil)
        XCTAssertEqual(renamed.artistKey, "bea quill")
        let cleared: TrackRecord = try await store.updateMetadata(
            trackID: lead.id, title: "Lead Song", version: nil, artists: [], album: nil, year: nil)
        XCTAssertEqual(cleared.artistKey, "")
        let again: TrackRecord? = try await store.track(id: lead.id)
        XCTAssertEqual(again?.artistKey, "")

        // applyRecognition: a match with credits sets the key, a match without credits keeps it.
        let matched: TrackRecord = try await store.applyRecognition(
            trackID: none.id, state: .userConfirmed,
            match: AppliedMatch(title: "No Credits", artists: [ArtistCredit(name: "Cy Dunn")]), candidates: [])
        XCTAssertEqual(matched.artistKey, "cy dunn")
        let kept: TrackRecord = try await store.applyRecognition(
            trackID: none.id, state: .userConfirmed, match: AppliedMatch(title: "No Credits", artists: []), candidates: [])
        XCTAssertEqual(kept.artistKey, "cy dunn")
        let pendingMatch: Bool = try await store.applyRecognitionIfPending(
            trackID: lead.id, state: .tagged,
            match: AppliedMatch(title: "Lead Song", artists: [ArtistCredit(name: "Dee Oak")]), candidates: [])
        XCTAssertTrue(pendingMatch)
        let viaPending: TrackRecord? = try await store.track(id: lead.id)
        XCTAssertEqual(viaPending?.artistKey, "dee oak")

        // The stored key equals the key of the artist row it was taken from.
        let page: TrackPage = try await store.tracks(sort: .artist, after: nil, limit: 10)
        for row: TrackRecord in page.rows {
            XCTAssertEqual(row.artistKey, SearchKey.make(row.artists.first?.name ?? ""))
        }
    }

    // MARK: - Artist sort and paging

    func testArtistSortPutsTracksWithoutAnArtistLastAndPagesExactly() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let artistNames: [String] = ["Delta Band", "Alpha Band", "\u{00C1}gata Lune", "Echo Trio", "Charlie Duo"]
        var inserted: [TrackRecord] = []
        for number in 0..<23 {
            // Ties on the artist and on the title: ids break them.
            inserted.append(try await store.insertTrack(makeTrack(
                number, title: "t" + padded((number * 7) % 6),
                artists: [ArtistCredit(name: artistNames[number % 5])])))
        }
        for number in 23..<30 {
            inserted.append(try await store.insertTrack(makeTrack(number, title: "n" + padded((number * 5) % 4))))
        }
        let expected: [Int64] = expectedArtistOrder(inserted)
        // The first rows are the folded "agata lune" tracks; the last seven have no artist.
        XCTAssertEqual(inserted[2].artistKey, "agata lune")
        let tail: [TrackRecord] = Array(expected.suffix(7)).compactMap { (id: Int64) -> TrackRecord? in
            return inserted.first { (row: TrackRecord) -> Bool in row.id == id }
        }
        XCTAssertEqual(tail.count, 7)
        for row: TrackRecord in tail {
            XCTAssertEqual(row.artistKey, "")
        }

        // Page sizes around both group edges (23 with an artist, 7 without) and beyond the table size.
        for size: Int in [1, 2, 3, 5, 7, 13, 22, 23, 24, 29, 30, 31, 100] {
            let collected: (ids: [Int64], pages: Int) = try await collectArtistPages(store, size: size)
            XCTAssertEqual(collected.ids, expected, "page size \(size)")
            XCTAssertEqual(collected.pages, (30 + size - 1) / size, "page size \(size)")
        }
        let first: TrackPage = try await store.tracks(sort: .artist, after: nil, limit: 3)
        XCTAssertEqual(first.rows.map { (r: TrackRecord) -> String in r.artistKey }, ["agata lune", "agata lune", "agata lune"])
        XCTAssertNotNil(first.next)
        XCTAssertEqual(first.rows.first?.artists.count, 1, "credits are attached")
    }

    func testArtistSortOfAnEmptyLibraryAndOfOnlyTracksWithoutArtists() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let empty: TrackPage = try await store.tracks(sort: .artist, after: nil, limit: 10)
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertNil(empty.next)
        for number in 0..<5 {
            _ = try await store.insertTrack(makeTrack(number, title: "c" + padded(5 - number)))
        }
        let collected: (ids: [Int64], pages: Int) = try await collectArtistPages(store, size: 2)
        XCTAssertEqual(collected.pages, 3)
        let all: TrackPage = try await store.tracks(sort: .artist, after: nil, limit: 100)
        XCTAssertEqual(collected.ids, ids(all.rows))
        XCTAssertEqual(titles(all.rows), ["c001", "c002", "c003", "c004", "c005"])
    }

    func testArtistCursorsAndOtherSortCursorsDoNotMix() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        for number in 0..<5 {
            _ = try await store.insertTrack(makeTrack(number, artists: [ArtistCredit(name: "Band \(number)")]))
        }
        let artistPage: TrackPage = try await store.tracks(sort: .artist, after: nil, limit: 2)
        let titlePage: TrackPage = try await store.tracks(sort: .title, after: nil, limit: 2)
        XCTAssertNotNil(artistPage.next)
        XCTAssertNotNil(titlePage.next)
        do {
            _ = try await store.tracks(sort: .title, after: artistPage.next, limit: 2)
            XCTFail("an artist cursor must not work for the title sort")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.invalidCursor)
        }
        do {
            _ = try await store.tracks(sort: .artist, after: titlePage.next, limit: 2)
            XCTFail("a title cursor must not work for the artist sort")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.invalidCursor)
        }
        let tiny: TrackPage = try await store.tracks(sort: .artist, after: nil, limit: 0)
        XCTAssertEqual(tiny.rows.count, 1)
    }

    func testRowsInsertedBetweenArtistPagesNeitherRepeatNorShiftThePage() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        for number in 0..<10 {
            _ = try await store.insertTrack(makeTrack(
                number, title: "s" + padded(number), artists: [ArtistCredit(name: "Band \(number % 5)")]))
        }
        for number in 10..<13 {
            _ = try await store.insertTrack(makeTrack(number, title: "n" + padded(number - 10)))
        }
        let first: TrackPage = try await store.tracks(sort: .artist, after: nil, limit: 4)
        XCTAssertEqual(first.rows.count, 4)
        guard let cursor: TrackPageCursor = first.next, let lastOfFirst: TrackRecord = first.rows.last else {
            XCTFail("a second page was expected")
            return
        }
        // One track sorts before the cursor, one after it inside the artist group, one in the no-artist group.
        let before: TrackRecord = try await store.insertTrack(makeTrack(
            20, title: "early", artists: [ArtistCredit(name: "Aaa First")]))
        let inside: TrackRecord = try await store.insertTrack(makeTrack(
            21, title: "zzz", artists: [ArtistCredit(name: "Band 3")]))
        let noArtist: TrackRecord = try await store.insertTrack(makeTrack(22, title: "n999"))

        let everything: TrackPage = try await store.tracks(sort: .artist, after: nil, limit: 100)
        let order: [Int64] = ids(everything.rows)
        let position: Int = try XCTUnwrap(order.firstIndex(of: lastOfFirst.id))
        let expectedRest: [Int64] = Array(order[(position + 1)...])

        var rest: [Int64] = []
        var next: TrackPageCursor? = cursor
        var pages: Int = 0
        while let current: TrackPageCursor = next {
            let page: TrackPage = try await store.tracks(sort: .artist, after: current, limit: 4)
            rest += ids(page.rows)
            next = page.next
            pages += 1
            if pages > 100 {
                XCTFail("paging does not terminate")
                break
            }
        }
        XCTAssertEqual(rest, expectedRest)
        XCTAssertFalse(rest.contains(before.id), "a row behind the cursor is not shown again")
        XCTAssertTrue(rest.contains(inside.id))
        XCTAssertTrue(rest.contains(noArtist.id))
        XCTAssertEqual(Set(rest).count, rest.count, "no row twice")
        XCTAssertTrue(Set(rest).isDisjoint(with: Set(ids(first.rows))))
    }

    // MARK: - album(id:) and artist(id:)

    func testSingleAlbumAndArtistReadsMatchTheListReads() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await store.insertTrack(makeTrack(
            1, artists: [ArtistCredit(name: "Mira Vale")], album: AlbumRef(title: "Quiet Rooms"), year: 1998))
        _ = try await store.insertTrack(makeTrack(
            2, artists: [ArtistCredit(name: "Mira Vale")], album: AlbumRef(title: "Quiet Rooms")))
        _ = try await store.insertTrack(makeTrack(
            3, artists: [ArtistCredit(name: "Kai Ross"), ArtistCredit(name: "Mira Vale", role: .featured)],
            album: AlbumRef(title: "Loud Rooms")))
        let albums: [AlbumRecord] = try await store.albums()
        let artists: [ArtistRecord] = try await store.artists()
        XCTAssertEqual(albums.count, 2)
        XCTAssertEqual(artists.count, 2)
        for album: AlbumRecord in albums {
            let single: AlbumRecord? = try await store.album(id: album.id)
            XCTAssertEqual(single, album)
        }
        for artist: ArtistRecord in artists {
            let single: ArtistRecord? = try await store.artist(id: artist.id)
            XCTAssertEqual(single, artist)
        }
        let quiet: AlbumRecord? = albums.first { (a: AlbumRecord) -> Bool in a.title == "Quiet Rooms" }
        XCTAssertEqual(quiet?.trackCount, 2)
        XCTAssertEqual(quiet?.year, 1998)
        let mira: ArtistRecord? = artists.first { (a: ArtistRecord) -> Bool in a.name == "Mira Vale" }
        XCTAssertEqual(mira?.trackCount, 3)
        let missingAlbum: AlbumRecord? = try await store.album(id: 987_654)
        let missingArtist: ArtistRecord? = try await store.artist(id: 987_654)
        XCTAssertNil(missingAlbum)
        XCTAssertNil(missingArtist)
    }

    // MARK: - tracks(albumID:)

    func testAlbumTracksFollowDiscAndTrackNumberWithMissingNumbersLast() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let owner: AlbumRef = AlbumRef(title: "Long Player", artist: "Album Owner")
        _ = try await store.insertTrack(makeTrack(
            1, title: "b second", artists: [ArtistCredit(name: "Guest A")], album: owner, trackNumber: 2, discNumber: 1))
        _ = try await store.insertTrack(makeTrack(2, title: "a first", album: owner, trackNumber: 1, discNumber: 1))
        _ = try await store.insertTrack(makeTrack(3, title: "c other disc", album: owner, trackNumber: 1, discNumber: 2))
        _ = try await store.insertTrack(makeTrack(4, title: "Zed no numbers", album: owner))
        _ = try await store.insertTrack(makeTrack(5, title: "Alpha no numbers", album: owner))
        _ = try await store.insertTrack(makeTrack(6, title: "d disc only", album: owner, discNumber: 1))
        let strangerRef: AlbumRef = AlbumRef(title: "Elsewhere", artist: "Album Owner")
        let stranger: TrackRecord = try await store.insertTrack(makeTrack(7, title: "stranger", album: strangerRef))
        let noAlbum: TrackRecord = try await store.insertTrack(makeTrack(8, title: "loose"))
        let listed: [AlbumRecord] = try await store.albums()
        guard let albumID: Int64 = listed.first(where: { (a: AlbumRecord) -> Bool in a.title == "Long Player" })?.id else {
            XCTFail("album expected")
            return
        }
        let rows: [TrackRecord] = try await store.tracks(albumID: albumID)
        XCTAssertEqual(
            titles(rows),
            ["a first", "b second", "d disc only", "c other disc", "Alpha no numbers", "Zed no numbers"])
        XCTAssertEqual(rows[1].artists.map { (a: TrackArtist) -> String in a.name }, ["Guest A"], "credits are attached")
        XCTAssertFalse(ids(rows).contains(stranger.id))
        XCTAssertFalse(ids(rows).contains(noAlbum.id))
        let unknown: [TrackRecord] = try await store.tracks(albumID: 987_654)
        XCTAssertTrue(unknown.isEmpty)
    }

    // MARK: - Artist page

    /// One artist ("Ex Artist") that is credited on some tracks and the album artist of others, plus unrelated rows.
    private struct ArtistSeed {
        let artistID: Int64
        let creditedAndAlbumArtist: TrackRecord
        let albumArtistOnly: TrackRecord
        let featuredOnOthersAlbum: TrackRecord
        let noAlbum: TrackRecord
        let creditedOnOthersAlbum: TrackRecord
        let unrelated: TrackRecord
    }

    private func seedArtistLibrary(_ store: LibraryStore) async throws -> ArtistSeed {
        // Credited AND album artist (the default album artist is the first primary credit): must appear once.
        let t1: TrackRecord = try await store.insertTrack(makeTrack(
            1, title: "Ex Two", artists: [ArtistCredit(name: "Ex Artist")], album: AlbumRef(title: "Ex Album"),
            trackNumber: 2, year: 2001))
        // Album artist only: credited to somebody else.
        let t2: TrackRecord = try await store.insertTrack(makeTrack(
            2, title: "Ex One", artists: [ArtistCredit(name: "Other Person")],
            album: AlbumRef(title: "Ex Album", artist: "Ex Artist"), trackNumber: 1))
        // Featured on somebody else's album (no year).
        let t3: TrackRecord = try await store.insertTrack(makeTrack(
            3, title: "Guest Spot",
            artists: [ArtistCredit(name: "Other Person"), ArtistCredit(name: "Ex Artist", role: .featured)],
            album: AlbumRef(title: "Other Album")))
        // Credited, no album.
        let t4: TrackRecord = try await store.insertTrack(makeTrack(
            4, title: "Loose Single", artists: [ArtistCredit(name: "Ex Artist")]))
        // Credited on an album whose album artist is somebody else; sorts before every other album.
        let t6: TrackRecord = try await store.insertTrack(makeTrack(
            6, title: "Early Cut", artists: [ArtistCredit(name: "Ex Artist")],
            album: AlbumRef(title: "Aaa Album", artist: "Other Person"), year: 1999))
        // Not related to the artist at all, on the same album as the guest spot.
        let t5: TrackRecord = try await store.insertTrack(makeTrack(
            5, title: "Stranger", artists: [ArtistCredit(name: "Other Person")], album: AlbumRef(title: "Other Album")))
        let artists: [ArtistRecord] = try await store.artists()
        guard let artistID: Int64 = artists.first(where: { (a: ArtistRecord) -> Bool in a.name == "Ex Artist" })?.id else {
            throw LibraryError.notFound
        }
        return ArtistSeed(
            artistID: artistID, creditedAndAlbumArtist: t1, albumArtistOnly: t2, featuredOnOthersAlbum: t3,
            noAlbum: t4, creditedOnOthersAlbum: t6, unrelated: t5)
    }

    func testArtistTracksAreEachOnceAndOrderedByAlbumDiscAndTrack() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let seed: ArtistSeed = try await seedArtistLibrary(store)
        let rows: [TrackRecord] = try await store.tracks(artistID: seed.artistID, limit: 100)
        // Albums by title key ("aaa album", "ex album", "other album"), then the track without an album.
        XCTAssertEqual(
            ids(rows),
            [
                seed.creditedOnOthersAlbum.id, seed.albumArtistOnly.id, seed.creditedAndAlbumArtist.id,
                seed.featuredOnOthersAlbum.id, seed.noAlbum.id,
            ])
        XCTAssertEqual(Set(ids(rows)).count, rows.count, "credited and album artist: one row, not two")
        XCTAssertFalse(ids(rows).contains(seed.unrelated.id))
        XCTAssertEqual(rows[1].artists.map { (a: TrackArtist) -> String in a.name }, ["Other Person"])
        let artist: ArtistRecord? = try await store.artist(id: seed.artistID)
        XCTAssertEqual(artist?.trackCount, rows.count, "same rule as the artist's track count")

        let limited: [TrackRecord] = try await store.tracks(artistID: seed.artistID, limit: 2)
        XCTAssertEqual(ids(limited), Array(ids(rows).prefix(2)))
        let clamped: [TrackRecord] = try await store.tracks(artistID: seed.artistID, limit: 0)
        XCTAssertEqual(clamped.count, 1)
        let unknown: [TrackRecord] = try await store.tracks(artistID: 987_654, limit: 10)
        XCTAssertTrue(unknown.isEmpty)
    }

    func testArtistAlbumsIncludeAlbumArtistAndCreditedAlbumsOldestFirst() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let seed: ArtistSeed = try await seedArtistLibrary(store)
        let albums: [AlbumRecord] = try await store.albums(artistID: seed.artistID)
        // 1999 "Aaa Album" (credited on it), 2001 "Ex Album" (album artist; two tracks, the artist is on both), then
        // "Other Album" (featured on one track, no year).
        XCTAssertEqual(albumTitles(albums), ["Aaa Album", "Ex Album", "Other Album"])
        XCTAssertEqual(albums.map { (a: AlbumRecord) -> Int? in a.year }, [1999, 2001, nil])
        XCTAssertEqual(albums.map { (a: AlbumRecord) -> Int in a.trackCount }, [1, 2, 2], "counts are the album's own")
        let unknown: [AlbumRecord] = try await store.albums(artistID: 987_654)
        XCTAssertTrue(unknown.isEmpty)
        // Somebody with one credit and no albums of their own.
        let artists: [ArtistRecord] = try await store.artists()
        let other: ArtistRecord? = artists.first { (a: ArtistRecord) -> Bool in a.name == "Other Person" }
        let otherAlbums: [AlbumRecord] = try await store.albums(artistID: other?.id ?? -1)
        XCTAssertEqual(albumTitles(otherAlbums), ["Aaa Album", "Ex Album", "Other Album"])
    }

    // MARK: - Search of albums and artists

    private func seedAlbumTitles(_ store: LibraryStore, _ names: [String]) async throws {
        for (index, name) in names.enumerated() {
            _ = try await store.insertTrack(makeTrack(index, album: AlbumRef(title: name)))
        }
    }

    func testSearchAlbumsRanksPrefixMatchesFirstAndFoldsTheInput() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        try await seedAlbumTitles(store, ["The Blue Note", "Bluebird", "Blue Hour", "Red Sea"])
        let hits: [AlbumRecord] = try await store.searchAlbums("blue", limit: 10)
        XCTAssertEqual(albumTitles(hits), ["Blue Hour", "Bluebird", "The Blue Note"])
        for input: String in ["BLUE", "Bl\u{00FC}e", "  blue  ", "Blue\u{0301}"] {
            let again: [AlbumRecord] = try await store.searchAlbums(input, limit: 10)
            XCTAssertEqual(albumTitles(again), ["Blue Hour", "Bluebird", "The Blue Note"], input.debugDescription)
        }
        let inside: [AlbumRecord] = try await store.searchAlbums("note", limit: 10)
        XCTAssertEqual(albumTitles(inside), ["The Blue Note"])
        let words: [AlbumRecord] = try await store.searchAlbums("blue h", limit: 10)
        XCTAssertEqual(albumTitles(words), ["Blue Hour"])
        let miss: [AlbumRecord] = try await store.searchAlbums("zzzz", limit: 10)
        XCTAssertTrue(miss.isEmpty)
        XCTAssertEqual(hits.first?.trackCount, 1)
    }

    func testSearchAlbumsTreatsLikeWildcardsAsPlainCharacters() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        try await seedAlbumTitles(
            store, ["100% Pure", "1000 Pure", "Under_score", "UnderXscore", "Slash\\Mix", "SlashXMix", "Plain"])
        let percent: [AlbumRecord] = try await store.searchAlbums("100%", limit: 10)
        XCTAssertEqual(albumTitles(percent), ["100% Pure"], "% is not a wildcard")
        let lonePercent: [AlbumRecord] = try await store.searchAlbums("%", limit: 10)
        XCTAssertEqual(albumTitles(lonePercent), ["100% Pure"])
        let underscore: [AlbumRecord] = try await store.searchAlbums("r_s", limit: 10)
        XCTAssertEqual(albumTitles(underscore), ["Under_score"], "_ is not a single-character wildcard")
        let loneUnderscore: [AlbumRecord] = try await store.searchAlbums("_", limit: 10)
        XCTAssertEqual(albumTitles(loneUnderscore), ["Under_score"])
        let backslash: [AlbumRecord] = try await store.searchAlbums("slash\\mix", limit: 10)
        XCTAssertEqual(albumTitles(backslash), ["Slash\\Mix"], "the escape character is escaped too")
        let loneBackslash: [AlbumRecord] = try await store.searchAlbums("\\", limit: 10)
        XCTAssertEqual(albumTitles(loneBackslash), ["Slash\\Mix"])
        let sqlLike: [AlbumRecord] = try await store.searchAlbums("'; DROP TABLE album; --", limit: 10)
        XCTAssertTrue(sqlLike.isEmpty)
        let count: Int = try await store.albums().count
        XCTAssertEqual(count, 7)
    }

    func testSearchAlbumsAndArtistsEmptyInputLimitsAndLongInput() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        for number in 0..<250 {
            _ = try await store.insertTrack(makeTrack(
                number, artists: [ArtistCredit(name: "Common Artist \(padded(number))")],
                album: AlbumRef(title: "Common Album \(padded(number))", artist: "Common Artist \(padded(number))")))
        }
        for input: String in ["", " ", "\n\t", "\u{200B}"] {
            let albums: [AlbumRecord] = try await store.searchAlbums(input, limit: 10)
            let artists: [ArtistRecord] = try await store.searchArtists(input, limit: 10)
            XCTAssertTrue(albums.isEmpty, input.debugDescription)
            XCTAssertTrue(artists.isEmpty, input.debugDescription)
        }
        let one: [AlbumRecord] = try await store.searchAlbums("common", limit: 1)
        XCTAssertEqual(one.count, 1)
        let lowClamp: [ArtistRecord] = try await store.searchArtists("common", limit: -3)
        XCTAssertEqual(lowClamp.count, 1)
        let highClamp: [AlbumRecord] = try await store.searchAlbums("common", limit: 100_000)
        XCTAssertEqual(highClamp.count, 200)
        let highArtists: [ArtistRecord] = try await store.searchArtists("common", limit: 100_000)
        XCTAssertEqual(highArtists.count, 200)
        // A very long query is cut, never an error.
        let long: [AlbumRecord] = try await store.searchAlbums(String(repeating: "common ", count: 20_000), limit: 10)
        XCTAssertTrue(long.isEmpty)
        let nulInside: [ArtistRecord] = try await store.searchArtists("com\u{0}mon", limit: 10)
        XCTAssertLessThanOrEqual(nulInside.count, 200)
    }

    func testSearchArtistsRanksPrefixMatchesFirstAndEscapesWildcards() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let names: [String] = ["Blue Mara", "Marabou", "Mara Blue", "100% Fan", "1000 Fan", "Low_Key", "LowXKey", "Plain"]
        for (index, name) in names.enumerated() {
            _ = try await store.insertTrack(makeTrack(index, artists: [ArtistCredit(name: name)]))
        }
        let mara: [ArtistRecord] = try await store.searchArtists("mara", limit: 10)
        XCTAssertEqual(artistNames(mara), ["Mara Blue", "Marabou", "Blue Mara"])
        XCTAssertEqual(mara.first?.trackCount, 1)
        let accented: [ArtistRecord] = try await store.searchArtists("M\u{00C0}RA", limit: 10)
        XCTAssertEqual(artistNames(accented), ["Mara Blue", "Marabou", "Blue Mara"])
        let percent: [ArtistRecord] = try await store.searchArtists("100%", limit: 10)
        XCTAssertEqual(artistNames(percent), ["100% Fan"])
        let underscore: [ArtistRecord] = try await store.searchArtists("w_k", limit: 10)
        XCTAssertEqual(artistNames(underscore), ["Low_Key"])
        let miss: [ArtistRecord] = try await store.searchArtists("zzzz", limit: 10)
        XCTAssertTrue(miss.isEmpty)
    }

    // MARK: - Random tracks

    func testRandomTracksReturnDistinctTracksWithCreditsAndClampTheLimit() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let none: [TrackRecord] = try await store.randomTracks(limit: 10)
        XCTAssertTrue(none.isEmpty)
        var everyID: Set<Int64> = []
        for number in 0..<20 {
            let record: TrackRecord = try await store.insertTrack(makeTrack(
                number, artists: [ArtistCredit(name: "Random Artist \(number % 3)")]))
            everyID.insert(record.id)
        }
        let five: [TrackRecord] = try await store.randomTracks(limit: 5)
        XCTAssertEqual(five.count, 5)
        XCTAssertEqual(Set(ids(five)).count, 5)
        XCTAssertTrue(Set(ids(five)).isSubset(of: everyID))
        XCTAssertTrue(five.allSatisfy { (row: TrackRecord) -> Bool in row.artists.count == 1 })
        let all: [TrackRecord] = try await store.randomTracks(limit: 5000)
        XCTAssertEqual(Set(ids(all)), everyID)
        let clampedLow: [TrackRecord] = try await store.randomTracks(limit: 0)
        XCTAssertEqual(clampedLow.count, 1)
        let clampedNegative: [TrackRecord] = try await store.randomTracks(limit: -4)
        XCTAssertEqual(clampedNegative.count, 1)
        // The order changes between draws (a repeat of one of 20! orders in all four tries is not a real risk).
        var differs: Bool = false
        for _ in 0..<4 {
            let again: [TrackRecord] = try await store.randomTracks(limit: 20)
            if ids(again) != ids(all) { differs = true }
        }
        XCTAssertTrue(differs)
    }
    func testTracksByIDKeepTheAskedOrderAcrossBlocks() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        var inserted: [Int64] = []
        for number in 0..<620 {
            let record: TrackRecord = try await store.insertTrack(makeTrack(
                number, artists: [ArtistCredit(name: "Queue Artist \(number % 4)")]))
            inserted.append(record.id)
        }
        let asked: [Int64] = Array(inserted.reversed()) + [inserted[3], 999_999, inserted[3]]
        let found: [TrackRecord] = try await store.tracks(ids: asked)
        XCTAssertEqual(ids(found), Array(inserted.reversed()) + [inserted[3], inserted[3]], "missing ID skipped")
        XCTAssertTrue(found.allSatisfy { (row: TrackRecord) -> Bool in row.artists.count == 1 })
        let none: [TrackRecord] = try await store.tracks(ids: [])
        XCTAssertTrue(none.isEmpty)
        let small: [TrackRecord] = try await store.tracks(ids: [inserted[1], inserted[0]])
        XCTAssertEqual(ids(small), [inserted[1], inserted[0]])
    }

    func testShuffleEntriesListEveryTrackWithItsArtistKey() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let empty: [(id: Int64, artistKey: String?)] = try await store.shuffleEntries()
        XCTAssertTrue(empty.isEmpty)
        let credited: TrackRecord = try await store.insertTrack(makeTrack(1, artists: [ArtistCredit(name: "Shuffle Band")]))
        let alone: TrackRecord = try await store.insertTrack(makeTrack(2, artists: []))
        let entries: [(id: Int64, artistKey: String?)] = try await store.shuffleEntries()
        XCTAssertEqual(Set(entries.map { (entry: (id: Int64, artistKey: String?)) -> Int64 in entry.id }), [credited.id, alone.id])
        for entry: (id: Int64, artistKey: String?) in entries {
            if entry.id == credited.id {
                XCTAssertEqual(entry.artistKey, SearchKey.make("Shuffle Band"))
            } else {
                XCTAssertNil(entry.artistKey, "no credit: no key")
            }
        }
    }
}
