import Foundation
import XCTest
import SonanceCore
import SonanceData

/// Library schema and store (slice 4.1). Every title, artist and album here is invented.
final class LibraryStoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonancelibrary-\(UUID().uuidString)", isDirectory: true)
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
        recognition: RecognitionState = .pending,
        addedAt: Int64? = nil
    ) -> NewTrack {
        return NewTrack(
            contentHash: "hash-\(number)",
            fileExtension: "m4a",
            byteSize: Int64(1000 + number),
            title: title ?? "Track \(number)",
            artists: artists,
            album: album,
            recognition: recognition,
            addedAt: addedAt
        )
    }

    private func padded(_ number: Int) -> String {
        let text: String = String(number)
        return String(repeating: "0", count: max(0, 6 - text.count)) + text
    }

    private func names(_ rows: [TrackRecord]) -> [String] {
        return rows.map { (row: TrackRecord) -> String in row.title }
    }

    // MARK: - Schema

    func testMigrationFromZeroCreatesEveryTableAndIndex() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.configureForLibrary()
        let migrator: Migrator = try Migrator(LibrarySchema.migrations)
        XCTAssertEqual(migrator.latestVersion, LibrarySchema.latestVersion)
        XCTAssertEqual(LibrarySchema.latestVersion, 19)
        let result: MigrationResult = try migrator.migrate(db)
        XCTAssertEqual(result, MigrationResult(from: 0, to: 19))
        for table: String in [
            "artist", "album", "track", "track_artist", "track_search", "artist_photo_choice", "play_event", "playlist",
            "playlist_item", "track_loudness", "track_origin", "id_floor",
        ] {
            let found: Int64 = try scalarInt(db, "SELECT count(*) FROM sqlite_master WHERE name = '\(table)'")
            XCTAssertEqual(found, 1, "missing table \(table)")
        }
        for index: String in [
            "track_by_title", "track_by_added", "track_by_album", "track_by_state", "track_artist_by_artist",
            "album_by_artist", "track_by_artist", "track_rated", "play_event_by_track", "playlist_item_by_position",
            "playlist_item_by_track", "play_event_by_start", "track_origin_by_item",
        ] {
            let found: Int64 = try scalarInt(db, "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name = '\(index)'")
            XCTAssertEqual(found, 1, "missing index \(index)")
        }
        // FTS5 really works with the intended tokenizer: diacritics and case are folded.
        try db.execute("INSERT INTO track_search(rowid, title, artists, album) VALUES (1, 'Perch\u{00E9}', '', '')")
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM track_search WHERE track_search MATCH 'perche'"), 1)
        // Planner uses the prefix and keyset indexes (no full sort).
        XCTAssertEqual(try db.readUserVersion(), LibrarySchema.latestVersion)
    }

    func testEnginePlansKeysetPagingOnIndexes() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try Migrator(LibrarySchema.migrations).migrate(db)
        let plan: SQLiteStatement = try db.prepare(
            "EXPLAIN QUERY PLAN SELECT id FROM track WHERE (title_key, id) > ('a', 1) ORDER BY title_key, id LIMIT 10"
        )
        var details: String = ""
        while try plan.step() {
            details += (plan.columnText(at: 3) ?? "") + "\n"
        }
        XCTAssertTrue(details.contains("track_by_title"), details)
        XCTAssertFalse(details.contains("TEMP B-TREE"), details)
    }

    // MARK: - Insert and read

    func testInsertAndReadRoundTripOfEveryColumn() async throws {
        let store: LibraryStore = try LibraryStore.inMemory(clock: { 1_700_000_000_500 })
        var new: NewTrack = NewTrack(
            contentHash: "0123abcd",
            fileExtension: "flac",
            byteSize: 12_345_678_901,
            title: "Perch\u{00E9} \u{2014} \u{65E5}\u{672C}\u{8A9E} \u{1F3B5}",
            version: "Live",
            artists: [
                ArtistCredit(name: "Zo\u{00EB} Marlowe", role: .primary),
                ArtistCredit(name: "The \u{201C}Quiet\u{201D} Ones", role: .featured),
            ],
            album: AlbumRef(title: "Citt\u{00E0} Nuove"),
            durationMs: 215_432,
            sampleRate: 44_100,
            channels: 2,
            codec: "flac",
            trackNumber: 3,
            discNumber: 2,
            year: 1999,
            genre: "Jazz",
            sourceName: "invented name 01.flac",
            recognition: .autoAccepted(score: 0.91, source: "musicbrainz"),
            recordingMBID: "00000000-0000-0000-0000-000000000001",
            replayGain: ReplayGainValues(trackGainDB: -7.25, trackPeak: 0.97, albumGainDB: -6.5, albumPeak: 0.99),
            itunnormGainDB: -3.5,
            addedAt: 1_600_000_000_000
        )
        let inserted: TrackRecord = try await store.insertTrack(new)
        let byID: TrackRecord? = try await store.track(id: inserted.id)
        let byHash: TrackRecord? = try await store.track(contentHash: "0123abcd")
        XCTAssertEqual(byID, inserted)
        XCTAssertEqual(byHash, inserted)

        XCTAssertEqual(inserted.contentHash, "0123abcd")
        XCTAssertEqual(inserted.fileExtension, "flac")
        XCTAssertEqual(inserted.byteSize, 12_345_678_901)
        XCTAssertEqual(inserted.durationMs, 215_432)
        XCTAssertEqual(inserted.sampleRate, 44_100)
        XCTAssertEqual(inserted.channels, 2)
        XCTAssertEqual(inserted.codec, "flac")
        XCTAssertEqual(inserted.title, new.title)
        XCTAssertEqual(inserted.titleKey, SearchKey.make(new.title))
        XCTAssertEqual(inserted.version, "Live")
        XCTAssertEqual(inserted.albumTitle, "Citt\u{00E0} Nuove")
        XCTAssertNotNil(inserted.albumID)
        XCTAssertEqual(inserted.trackNumber, 3)
        XCTAssertEqual(inserted.discNumber, 2)
        XCTAssertEqual(inserted.year, 1999)
        XCTAssertEqual(inserted.genre, "Jazz")
        XCTAssertEqual(inserted.sourceName, "invented name 01.flac")
        XCTAssertEqual(inserted.recognition, .autoAccepted(score: 0.91, source: "musicbrainz"))
        XCTAssertEqual(inserted.recordingMBID, "00000000-0000-0000-0000-000000000001")
        XCTAssertEqual(inserted.replayGain, new.replayGain)
        XCTAssertEqual(inserted.itunnormGainDB, -3.5)
        XCTAssertEqual(inserted.addedAt, 1_600_000_000_000)
        XCTAssertEqual(inserted.updatedAt, 1_700_000_000_500)
        XCTAssertEqual(inserted.artists.map { (a: TrackArtist) -> String in a.name }, ["Zo\u{00EB} Marlowe", "The \u{201C}Quiet\u{201D} Ones"])
        XCTAssertEqual(inserted.artists.map { (a: TrackArtist) -> ArtistRole in a.role }, [.primary, .featured])
        XCTAssertEqual(inserted.artists.map { (a: TrackArtist) -> Int in a.position }, [0, 1])

        // Optional columns stay nil, and addedAt defaults to the clock.
        new = makeTrack(2)
        let bare: TrackRecord = try await store.insertTrack(new)
        XCTAssertNil(bare.durationMs)
        XCTAssertNil(bare.version)
        XCTAssertNil(bare.albumID)
        XCTAssertNil(bare.albumTitle)
        XCTAssertNil(bare.genre)
        XCTAssertNil(bare.sourceName)
        XCTAssertNil(bare.itunnormGainDB)
        XCTAssertTrue(bare.replayGain.isEmpty)
        XCTAssertEqual(bare.recognition, .pending)
        XCTAssertEqual(bare.addedAt, 1_700_000_000_500)
        XCTAssertTrue(bare.artists.isEmpty)
        let missing: TrackRecord? = try await store.track(id: 987_654)
        XCTAssertNil(missing)
        let none: TrackRecord? = try await store.track(contentHash: "nope")
        XCTAssertNil(none)
    }

    func testEveryRecognitionStateRoundTripsThroughTheDatabase() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        var states: [RecognitionState] = [
            .pending, .tagged, .userConfirmed,
            .autoAccepted(score: 0.875, source: "itunes"), .toVerify(score: 0.6, source: "musicbrainz"),
        ]
        for reason: InboxReason in InboxReason.allCases {
            states.append(.inbox(reason: reason))
        }
        for (index, state) in states.enumerated() {
            let record: TrackRecord = try await store.insertTrack(makeTrack(index, recognition: state))
            XCTAssertEqual(record.recognition, state)
            let again: TrackRecord? = try await store.track(id: record.id)
            XCTAssertEqual(again?.recognition, state)
        }
    }

    func testEmptyContentHashIsRejected() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        var new: NewTrack = makeTrack(1)
        new.contentHash = ""
        do {
            _ = try await store.insertTrack(new)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.emptyContentHash)
        }
        let count: Int = try await store.trackCount()
        XCTAssertEqual(count, 0)
    }

    func testDuplicateContentHashIsRejectedAndNothingChanges() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let first: TrackRecord = try await store.insertTrack(
            makeTrack(1, artists: [ArtistCredit(name: "Duo One")], album: AlbumRef(title: "First Album"))
        )
        var again: NewTrack = makeTrack(1, title: "Other title", artists: [ArtistCredit(name: "Someone Else")],
                                       album: AlbumRef(title: "Another Album"))
        again.contentHash = first.contentHash
        do {
            _ = try await store.insertTrack(again)
            XCTFail("expected a duplicate error")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.duplicate(existingID: first.id))
        }
        let count: Int = try await store.trackCount()
        XCTAssertEqual(count, 1)
        // The failed insert must not leave its artist or album behind.
        let artists: [ArtistRecord] = try await store.artists()
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(artists.map { (a: ArtistRecord) -> String in a.name }, ["Duo One"])
        XCTAssertEqual(albums.map { (a: AlbumRecord) -> String in a.title }, ["First Album"])
        let hits: [TrackRecord] = try await store.search("other", limit: 10)
        XCTAssertTrue(hits.isEmpty)
    }

    // MARK: - Dedup by key

    func testArtistAndAlbumDedupByKeyAcrossUnicodeFormsAndCase() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let composed: String = "\u{00C9}lodie Varenne"
        let decomposed: String = "e\u{0301}LODIE   varenne"
        _ = try await store.insertTrack(makeTrack(
            1, artists: [ArtistCredit(name: composed)], album: AlbumRef(title: "Citt\u{00E0} Nuove")))
        _ = try await store.insertTrack(makeTrack(
            2, artists: [ArtistCredit(name: decomposed)], album: AlbumRef(title: "CITTA\u{0300} nuove")))
        let artists: [ArtistRecord] = try await store.artists()
        XCTAssertEqual(artists.count, 1)
        XCTAssertEqual(artists.first?.name, composed, "the first spelling is the display name")
        XCTAssertEqual(artists.first?.trackCount, 2)
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.title, "Citt\u{00E0} Nuove")
        XCTAssertEqual(albums.first?.trackCount, 2)
        XCTAssertEqual(albums.first?.albumArtistName, composed)
    }

    func testSameAlbumTitleWithDifferentArtistsIsTwoAlbums() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await store.insertTrack(makeTrack(1, artists: [ArtistCredit(name: "Band A")], album: AlbumRef(title: "Greatest")))
        _ = try await store.insertTrack(makeTrack(2, artists: [ArtistCredit(name: "Band B")], album: AlbumRef(title: "Greatest")))
        _ = try await store.insertTrack(makeTrack(3, artists: [ArtistCredit(name: "Band A")], album: AlbumRef(title: "greatest")))
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.count, 2)
        XCTAssertEqual(albums.map { (a: AlbumRecord) -> Int in a.trackCount }.sorted(), [1, 2])
    }

    func testAlbumWithoutArtistIsDedupedByTheStore() async throws {
        // UNIQUE(title_key, album_artist_id) alone would allow duplicates here (NULLs are distinct).
        let store: LibraryStore = try LibraryStore.inMemory()
        for number in 1...3 {
            _ = try await store.insertTrack(makeTrack(number, album: AlbumRef(title: "Unsigned Sessions")))
        }
        _ = try await store.insertTrack(makeTrack(4, album: AlbumRef(title: "UNSIGNED sessions")))
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.first?.trackCount, 4)
        XCTAssertNil(albums.first?.albumArtistID)
    }

    func testExplicitAlbumArtistWinsOverTheFirstCredit() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await store.insertTrack(makeTrack(
            1, artists: [ArtistCredit(name: "Guest Star", role: .featured), ArtistCredit(name: "Lead One")],
            album: AlbumRef(title: "Compilation Night", artist: "Various Invented")))
        _ = try await store.insertTrack(makeTrack(
            2, artists: [ArtistCredit(name: "Lead Two")],
            album: AlbumRef(title: "Compilation Night", artist: "various invented")))
        _ = try await store.insertTrack(makeTrack(
            3, artists: [ArtistCredit(name: "Guest Star", role: .featured), ArtistCredit(name: "Lead One")],
            album: AlbumRef(title: "Solo Record")))
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.count, 2)
        let compilation: AlbumRecord? = albums.first { (a: AlbumRecord) -> Bool in a.title == "Compilation Night" }
        XCTAssertEqual(compilation?.albumArtistName, "Various Invented")
        XCTAssertEqual(compilation?.trackCount, 2)
        let solo: AlbumRecord? = albums.first { (a: AlbumRecord) -> Bool in a.title == "Solo Record" }
        // ADR 0066 #1: the first credit is the main artist, whatever role came with it.
        XCTAssertEqual(solo?.albumArtistName, "Guest Star", "default album artist is the first credit")
    }

    func testFeaturedArtistsKeepTheirOrderAndRoles() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let credits: [ArtistCredit] = [
            ArtistCredit(name: "Main Voice", role: .primary),
            ArtistCredit(name: "  ", role: .featured),  // blank: dropped
            ArtistCredit(name: "Guest Zed", role: .featured),
            ArtistCredit(name: "MAIN voice", role: .featured),  // same artist again: dropped, first wins
            ArtistCredit(name: "Guest Alpha", role: .featured),
            ArtistCredit(name: "Co Lead", role: .primary),
        ]
        let record: TrackRecord = try await store.insertTrack(makeTrack(1, artists: credits))
        XCTAssertEqual(
            record.artists.map { (a: TrackArtist) -> String in a.name },
            ["Main Voice", "Guest Zed", "Guest Alpha", "Co Lead"]
        )
        XCTAssertEqual(
            record.artists.map { (a: TrackArtist) -> ArtistRole in a.role },
            [.primary, .featured, .featured, .primary]
        )
        XCTAssertEqual(record.artists.map { (a: TrackArtist) -> Int in a.position }, [0, 1, 2, 3])
    }

    // MARK: - Paging

    private func collectPages(_ store: LibraryStore, sort: TrackSort, size: Int) async throws -> (ids: [Int64], pages: Int) {
        var cursor: TrackPageCursor? = nil
        var ids: [Int64] = []
        var pages: Int = 0
        repeat {
            let page: TrackPage = try await store.tracks(sort: sort, after: cursor, limit: size)
            XCTAssertLessThanOrEqual(page.rows.count, size)
            ids += page.rows.map { (row: TrackRecord) -> Int64 in row.id }
            cursor = page.next
            pages += 1
            if pages > 1000 { XCTFail("paging does not terminate"); break }
        } while cursor != nil
        return (ids, pages)
    }

    func testKeysetPagingOverAThousandRowsReturnsEveryRowOnceInOrder() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        var inserted: [TrackRecord] = []
        for number in 0..<1000 {
            // 600 distinct titles for 1000 rows: ties are broken by id. addedAt has ties too.
            let title: String = "t" + padded((number * 7919) % 600)
            inserted.append(try await store.insertTrack(makeTrack(number, title: title, addedAt: Int64(number / 3))))
        }
        let byTitle: [Int64] = inserted.sorted { (a: TrackRecord, b: TrackRecord) -> Bool in
            a.titleKey != b.titleKey ? a.titleKey < b.titleKey : a.id < b.id
        }.map { (r: TrackRecord) -> Int64 in r.id }
        let byAdded: [Int64] = inserted.sorted { (a: TrackRecord, b: TrackRecord) -> Bool in
            a.addedAt != b.addedAt ? a.addedAt > b.addedAt : a.id > b.id
        }.map { (r: TrackRecord) -> Int64 in r.id }

        let titlePages: (ids: [Int64], pages: Int) = try await collectPages(store, sort: .title, size: 77)
        XCTAssertEqual(titlePages.ids, byTitle)
        XCTAssertEqual(titlePages.pages, 13)  // 12 full pages of 77 + one of 76
        let addedPages: (ids: [Int64], pages: Int) = try await collectPages(store, sort: .recentlyAdded, size: 100)
        XCTAssertEqual(addedPages.ids, byAdded)
        XCTAssertEqual(addedPages.pages, 10)  // exactly full pages: the last one must report no next page
        let single: (ids: [Int64], pages: Int) = try await collectPages(store, sort: .title, size: 5000)
        XCTAssertEqual(single.ids, byTitle)
        XCTAssertEqual(single.pages, 1)
    }

    func testPagingEmptyLibraryAndForeignCursor() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let empty: TrackPage = try await store.tracks(sort: .title, after: nil, limit: 10)
        XCTAssertTrue(empty.rows.isEmpty)
        XCTAssertNil(empty.next)
        for number in 0..<5 {
            _ = try await store.insertTrack(makeTrack(number))
        }
        let page: TrackPage = try await store.tracks(sort: .title, after: nil, limit: 2)
        XCTAssertNotNil(page.next)
        do {
            _ = try await store.tracks(sort: .recentlyAdded, after: page.next, limit: 2)
            XCTFail("a title cursor must not work for the other sort")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.invalidCursor)
        }
        // Out-of-range limits are clamped, not rejected.
        let tiny: TrackPage = try await store.tracks(sort: .title, after: nil, limit: 0)
        XCTAssertEqual(tiny.rows.count, 1)
        let negative: TrackPage = try await store.tracks(sort: .title, after: nil, limit: -5)
        XCTAssertEqual(negative.rows.count, 1)
    }

    func testRowsInsertedBehindTheCursorDoNotShiftThePage() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        for number in 0..<10 {
            _ = try await store.insertTrack(makeTrack(number, title: "m" + padded(number * 10)))
        }
        let first: TrackPage = try await store.tracks(sort: .title, after: nil, limit: 4)
        // A new track that sorts before the cursor, and one after it.
        _ = try await store.insertTrack(makeTrack(100, title: "a-new-first"))
        _ = try await store.insertTrack(makeTrack(101, title: "m" + padded(55)))
        let second: TrackPage = try await store.tracks(sort: .title, after: first.next, limit: 4)
        XCTAssertEqual(
            names(second.rows),
            ["m" + padded(40), "m" + padded(50), "m" + padded(55), "m" + padded(60)]
        )
    }

    // MARK: - Search

    private func seedSearchLibrary(_ store: LibraryStore) async throws {
        _ = try await store.insertTrack(makeTrack(
            1, title: "Perch\u{00E9} non lo sai", artists: [ArtistCredit(name: "Marta Lunare")],
            album: AlbumRef(title: "Giardini d'Inverno")))
        _ = try await store.insertTrack(makeTrack(
            2, title: "Luna di Carta", artists: [ArtistCredit(name: "Orchestra Mare"), ArtistCredit(name: "Ivo Bell", role: .featured)],
            album: AlbumRef(title: "Notti Lunghe")))
        _ = try await store.insertTrack(makeTrack(
            3, title: "L\u{2019}alba", artists: [ArtistCredit(name: "AC/DC Tribute")], album: AlbumRef(title: "Jay-Z Songs")))
        _ = try await store.insertTrack(makeTrack(4, title: "Mandarino"))
    }

    func testSearchFindsByTitlePrefixArtistAlbumAndFeatured() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        try await seedSearchLibrary(store)
        let byTitlePrefix: [TrackRecord] = try await store.search("lun", limit: 10)
        // "lun" starts "Luna" (title), "Lunare" (artist) and "Lunghe" (album): two tracks.
        XCTAssertEqual(Set(names(byTitlePrefix)), Set(["Luna di Carta", "Perch\u{00E9} non lo sai"]))
        XCTAssertEqual(byTitlePrefix.count, 2)
        let byArtist: [TrackRecord] = try await store.search("marta", limit: 10)
        XCTAssertEqual(names(byArtist), ["Perch\u{00E9} non lo sai"])
        let byFeatured: [TrackRecord] = try await store.search("ivo bel", limit: 10)
        XCTAssertEqual(names(byFeatured), ["Luna di Carta"])
        let byAlbum: [TrackRecord] = try await store.search("giardini inverno", limit: 10)
        XCTAssertEqual(names(byAlbum), ["Perch\u{00E9} non lo sai"])
        let both: [TrackRecord] = try await store.search("luna carta", limit: 10)
        XCTAssertEqual(names(both), ["Luna di Carta"])
        let miss: [TrackRecord] = try await store.search("zzzz", limit: 10)
        XCTAssertTrue(miss.isEmpty)
        // Results carry their credits.
        XCTAssertEqual(byFeatured.first?.artists.count, 2)
    }

    func testSearchIsAccentAndCaseInsensitive() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        try await seedSearchLibrary(store)
        for query: String in ["perche", "PERCH\u{00C9}", "Perche\u{0301}", "perch", "  Perche  NON "] {
            let hits: [TrackRecord] = try await store.search(query, limit: 10)
            XCTAssertEqual(names(hits), ["Perch\u{00E9} non lo sai"], "query \(query.debugDescription)")
        }
    }

    func testSearchPunctuationInNamesAndQueries() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        try await seedSearchLibrary(store)
        let apostrophe: [TrackRecord] = try await store.search("l'alba", limit: 10)
        XCTAssertEqual(names(apostrophe), ["L\u{2019}alba"])
        let typographic: [TrackRecord] = try await store.search("L\u{2019}alb", limit: 10)
        XCTAssertEqual(names(typographic), ["L\u{2019}alba"])
        let slash: [TrackRecord] = try await store.search("AC/DC", limit: 10)
        XCTAssertEqual(names(slash), ["L\u{2019}alba"])
        let hyphen: [TrackRecord] = try await store.search("jay-z", limit: 10)
        XCTAssertEqual(names(hyphen), ["L\u{2019}alba"])
    }

    func testAdversarialSearchInputNeverThrows() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        try await seedSearchLibrary(store)
        let inputs: [String] = [
            "", " ", "\"", "\"\"", "\"unbalanced", "*", "**", "-", "--", ":", "title:luna", "artists:marta OR album:x",
            "NEAR(", "NEAR(luna carta, 2)", "luna AND", "OR", "NOT luna", "(", ")", "luna)", "^luna", "luna^", "+luna",
            "{luna}", "luna*", "\\", "'", "%", "_", "; DROP TABLE track; --", "\u{0}", "luna\u{0}carta", "\u{1F3B5}",
            "\u{0301}", String(repeating: "a", count: 10_000), String(repeating: "luna ", count: 2_000),
        ]
        for input: String in inputs {
            do {
                _ = try await store.search(input, limit: 10)
            } catch {
                XCTFail("search threw for \(input.debugDescription): \(error)")
            }
        }
        let count: Int = try await store.trackCount()
        XCTAssertEqual(count, 4)
    }

    func testSearchRanksTitleMatchesAheadOfAlbumMatches() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await store.insertTrack(makeTrack(1, title: "Other Thing", album: AlbumRef(title: "Zephyr")))
        _ = try await store.insertTrack(makeTrack(2, title: "Zephyr", album: AlbumRef(title: "Other Thing")))
        let hits: [TrackRecord] = try await store.search("zephyr", limit: 10)
        XCTAssertEqual(names(hits), ["Zephyr", "Other Thing"])
        let limited: [TrackRecord] = try await store.search("zephyr", limit: 1)
        XCTAssertEqual(names(limited), ["Zephyr"])
    }

    // MARK: - Update and delete

    func testUpdateMetadataMovesTheSearchRowAndCleansOrphans() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let original: TrackRecord = try await store.insertTrack(makeTrack(
            1, title: "Working Title", artists: [ArtistCredit(name: "Old Singer")], album: AlbumRef(title: "Old Album")))
        let shared: TrackRecord = try await store.insertTrack(makeTrack(
            2, title: "Neighbour", artists: [ArtistCredit(name: "Stay Artist")], album: AlbumRef(title: "Stay Album")))

        let updated: TrackRecord = try await store.updateMetadata(
            trackID: original.id, title: "Final Name", version: "Remix",
            artists: [ArtistCredit(name: "New Singer"), ArtistCredit(name: "Stay Artist", role: .featured)],
            album: AlbumRef(title: "Stay Album", artist: "Stay Artist"), year: 2004)
        XCTAssertEqual(updated.id, original.id)
        XCTAssertEqual(updated.title, "Final Name")
        XCTAssertEqual(updated.titleKey, "final name")
        XCTAssertEqual(updated.version, "Remix")
        XCTAssertEqual(updated.year, 2004)
        XCTAssertEqual(updated.albumID, shared.albumID, "re-linked to the existing album by key")
        XCTAssertEqual(updated.artists.map { (a: TrackArtist) -> String in a.name }, ["New Singer", "Stay Artist"])
        XCTAssertGreaterThanOrEqual(updated.updatedAt, original.updatedAt)

        // Old terms are gone from the index, new ones are found.
        let oldTitle: [TrackRecord] = try await store.search("working", limit: 10)
        let oldArtist: [TrackRecord] = try await store.search("singer old", limit: 10)
        let newTitle: [TrackRecord] = try await store.search("final", limit: 10)
        let newArtist: [TrackRecord] = try await store.search("new singer", limit: 10)
        XCTAssertTrue(oldTitle.isEmpty)
        XCTAssertTrue(oldArtist.isEmpty)
        XCTAssertEqual(names(newTitle), ["Final Name"])
        XCTAssertEqual(names(newArtist), ["Final Name"])

        // "Old Singer" and "Old Album" had only this track: removed. The shared album and its artist stay.
        let artists: [ArtistRecord] = try await store.artists()
        XCTAssertEqual(artists.map { (a: ArtistRecord) -> String in a.name }, ["New Singer", "Stay Artist"])
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.map { (a: AlbumRecord) -> String in a.title }, ["Stay Album"])
        XCTAssertEqual(albums.first?.trackCount, 2)

        // The title key drives the sort.
        let page: TrackPage = try await store.tracks(sort: .title, after: nil, limit: 10)
        XCTAssertEqual(names(page.rows), ["Final Name", "Neighbour"])
    }

    func testUpdateMetadataCanClearAlbumAndArtists() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await store.insertTrack(makeTrack(
            1, title: "Alone", artists: [ArtistCredit(name: "Soloist")], album: AlbumRef(title: "Only Album"), addedAt: 5))
        let cleared: TrackRecord = try await store.updateMetadata(
            trackID: track.id, title: "Alone", version: nil, artists: [], album: nil, year: nil)
        XCTAssertTrue(cleared.artists.isEmpty)
        XCTAssertNil(cleared.albumID)
        XCTAssertEqual(cleared.addedAt, 5)
        let artists: [ArtistRecord] = try await store.artists()
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertTrue(artists.isEmpty)
        XCTAssertTrue(albums.isEmpty)
        let hits: [TrackRecord] = try await store.search("soloist", limit: 5)
        XCTAssertTrue(hits.isEmpty)
        let still: [TrackRecord] = try await store.search("alone", limit: 5)
        XCTAssertEqual(still.count, 1)
    }

    func testUpdateMetadataOfAMissingTrackThrowsNotFound() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        do {
            _ = try await store.updateMetadata(trackID: 42, title: "x", version: nil, artists: [], album: nil, year: nil)
            XCTFail("expected notFound")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
        do {
            try await store.setRecognition(trackID: 42, state: .tagged)
            XCTFail("expected notFound")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
        do {
            try await store.setPalette(albumID: 42, PressingPalette.classicBlack())
            XCTFail("expected notFound")
        } catch {
            XCTAssertEqual(error as? LibraryError, LibraryError.notFound)
        }
    }

    func testDeletingSeveralTracksTakesAllTheyHadAndNamesTheirFiles() async throws {
        let url: URL = databaseURL()
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        var ids: [Int64] = []
        for number: Int in 1...4 {
            ids.append(try await store.insertTrack(makeTrack(
                number, artists: [ArtistCredit(name: number < 4 ? "Leaving" : "Staying")],
                album: AlbumRef(title: number < 4 ? "Whole Album" : "Other"))).id)
        }
        let playlist: PlaylistRecord = try await store.createPlaylist(name: "Mixed", trackIDs: ids)
        _ = try await store.recordPlay(trackID: ids[0], startedAt: 1, heardMs: 1_000, isListen: true)
        _ = try await store.recordPlay(trackID: ids[3], startedAt: 2, heardMs: 1_000, isListen: true)
        try await store.setRating(trackID: ids[1], .liked)

        let space: TrackSpace = try await store.space(ofTracks: [ids[2], ids[0], ids[0], 999, ids[1]])
        XCTAssertEqual(space, TrackSpace(trackIDs: [ids[0], ids[1], ids[2]], bytes: 1001 + 1002 + 1003))
        let names: [String] = try await store.deleteTracks(ids: [ids[2], ids[0], ids[0], 999, ids[1]])
        XCTAssertEqual(names, ["hash-1.m4a", "hash-2.m4a", "hash-3.m4a"])
        // Already in the database file itself, not only in its write-ahead log: the caller deletes the music next.
        let alone: URL = url.deletingLastPathComponent().appendingPathComponent("alone-\(UUID().uuidString).sqlite")
        try FileManager.default.copyItem(at: url, to: alone)
        defer { try? FileManager.default.removeItem(at: alone) }
        XCTAssertEqual(try scalarInt(try SQLiteConnection(path: alone.path), "SELECT count(*) FROM track"), 1)

        let left: [TrackRecord] = try await store.playlistTracks(id: playlist.id)
        XCTAssertEqual(left.map { (row: TrackRecord) -> Int64 in row.id }, [ids[3]])
        let plays: (listens: Int, skips: Int) = try await store.playEventCounts()
        XCTAssertEqual(plays.listens, 1, "the plays go too (ADR 0056)")
        let inspector: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM track"), 1)
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM track_search"), 1)
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM album"), 1)
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM artist"), 1)

        // The same file comes back as a new track, with nothing of the old one.
        let again: TrackRecord = try await store.insertTrack(makeTrack(2))
        let ratings: [Int64: TrackRating] = try await store.ratings()
        XCTAssertNil(ratings[again.id])
        XCTAssertGreaterThan(again.id, ids[3])

        // The last ones too: a stored queue, or work under way, never finds another track under an old ID (migration 17).
        let last: TrackRecord? = try await store.track(id: ids[3])
        let lastAlbum: Int64 = try XCTUnwrap(last?.albumID)
        _ = try await store.deleteTracks(ids: [ids[3], again.id])
        let next: TrackRecord = try await store.insertTrack(makeTrack(
            5, artists: [ArtistCredit(name: "Newcomer")], album: AlbumRef(title: "Newer")))
        XCTAssertGreaterThan(next.id, again.id)
        XCTAssertGreaterThan(try XCTUnwrap(next.albumID), lastAlbum)
        let nothing: [String] = try await store.deleteTracks(ids: [])
        XCTAssertEqual(nothing, [])
    }

    func testDeleteCascadesAndRemovesOrphans() async throws {
        let url: URL = databaseURL()
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let doomed: TrackRecord = try await store.insertTrack(makeTrack(
            1, title: "Doomed Song", artists: [ArtistCredit(name: "Lonely Artist"), ArtistCredit(name: "Shared Artist", role: .featured)],
            album: AlbumRef(title: "Lonely Album")))
        let kept: TrackRecord = try await store.insertTrack(makeTrack(
            2, title: "Kept Song", artists: [ArtistCredit(name: "Shared Artist")], album: AlbumRef(title: "Kept Album")))
        let inspector: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM track_artist"), 3)
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM track_search"), 2)

        let removed: Bool = try await store.deleteTrack(id: doomed.id)
        XCTAssertTrue(removed)
        let removedAgain: Bool = try await store.deleteTrack(id: doomed.id)
        XCTAssertFalse(removedAgain)

        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM track"), 1)
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM track_artist"), 1, "credits cascade")
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM track_search"), 1, "full-text row removed")
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM album"), 1, "orphan album removed")
        XCTAssertEqual(try scalarInt(inspector, "SELECT count(*) FROM artist"), 1, "orphan artist removed")
        let artists: [ArtistRecord] = try await store.artists()
        XCTAssertEqual(artists.map { (a: ArtistRecord) -> String in a.name }, ["Shared Artist"])
        let gone: [TrackRecord] = try await store.search("doomed", limit: 5)
        XCTAssertTrue(gone.isEmpty)
        let present: [TrackRecord] = try await store.search("kept", limit: 5)
        XCTAssertEqual(present.map { (r: TrackRecord) -> Int64 in r.id }, [kept.id])
        let foreignKeyProblems: SQLiteStatement = try inspector.prepare("PRAGMA foreign_key_check")
        XCTAssertFalse(try foreignKeyProblems.step())
        // The same file can be added again after its row was deleted.
        let again: TrackRecord = try await store.insertTrack(makeTrack(1, title: "Doomed Song"))
        XCTAssertNotEqual(again.id, kept.id)
    }

    // MARK: - Recognition and Inbox

    func testInboxFilterAndSetRecognition() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let pending: TrackRecord = try await store.insertTrack(makeTrack(1, recognition: .pending, addedAt: 10))
        let inbox: TrackRecord = try await store.insertTrack(makeTrack(2, recognition: .inbox(reason: .noMatch), addedAt: 20))
        let verify: TrackRecord = try await store.insertTrack(
            makeTrack(3, recognition: .toVerify(score: 0.7, source: "itunes"), addedAt: 30))
        _ = try await store.insertTrack(makeTrack(4, recognition: .tagged, addedAt: 40))
        _ = try await store.insertTrack(makeTrack(5, recognition: .autoAccepted(score: 0.9, source: "musicbrainz"), addedAt: 50))
        _ = try await store.insertTrack(makeTrack(6, recognition: .userConfirmed, addedAt: 60))

        let attention: [TrackRecord] = try await store.tracks(inState: [.pending, .inbox, .toVerify])
        XCTAssertEqual(attention.map { (r: TrackRecord) -> Int64 in r.id }, [pending.id, inbox.id, verify.id])
        let onlyInbox: [TrackRecord] = try await store.tracks(inState: [.inbox, .inbox])
        XCTAssertEqual(onlyInbox.map { (r: TrackRecord) -> Int64 in r.id }, [inbox.id])
        let nothing: [TrackRecord] = try await store.tracks(inState: [])
        XCTAssertTrue(nothing.isEmpty)
        let limited: [TrackRecord] = try await store.tracks(inState: [.pending, .inbox, .toVerify], limit: 2)
        XCTAssertEqual(limited.count, 2)

        // The user confirms one and a recognition run accepts another.
        try await store.setRecognition(trackID: inbox.id, state: .userConfirmed)
        try await store.setRecognition(trackID: verify.id, state: .autoAccepted(score: 0.95, source: "musicbrainz"))
        try await store.setRecognition(trackID: pending.id, state: .inbox(reason: .lowConfidence))
        let after: [TrackRecord] = try await store.tracks(inState: [.pending, .inbox, .toVerify])
        XCTAssertEqual(after.map { (r: TrackRecord) -> Int64 in r.id }, [pending.id])
        XCTAssertEqual(after.first?.recognition, .inbox(reason: .lowConfidence))
        let confirmed: TrackRecord? = try await store.track(id: inbox.id)
        XCTAssertEqual(confirmed?.recognition, .userConfirmed)
        let accepted: TrackRecord? = try await store.track(id: verify.id)
        XCTAssertEqual(accepted?.recognition, .autoAccepted(score: 0.95, source: "musicbrainz"))
        // Payload columns of the old state do not leak into the new one.
        XCTAssertEqual(confirmed?.recognition.row, RecognitionRow(state: "user_confirmed"))
    }

    func testUnknownStoredStateSurfacesInTheInboxInsteadOfFailing() async throws {
        let url: URL = databaseURL()
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let record: TrackRecord = try await store.insertTrack(makeTrack(1, recognition: .tagged))
        let other: TrackRecord = try await store.insertTrack(makeTrack(2, recognition: .tagged))
        let raw: SQLiteConnection = try SQLiteConnection(path: url.path)
        try raw.execute("UPDATE track SET rec_state = 'state_from_the_future' WHERE id = \(record.id)")
        let damaged: TrackRecord? = try await store.track(id: record.id)
        XCTAssertEqual(damaged?.recognition, .inbox(reason: .unreadable))
        let page: TrackPage = try await store.tracks(sort: .title, after: nil, limit: 10)
        XCTAssertEqual(page.rows.count, 2, "one damaged row must not break the list")
        let fine: TrackRecord? = try await store.track(id: other.id)
        XCTAssertEqual(fine?.recognition, .tagged)
    }

    func testInboxFilterFollowsTheDecoderForDamagedRows() async throws {
        let url: URL = databaseURL()
        let store: LibraryStore = try LibraryStore(databaseURL: url)
        let goodInbox: TrackRecord = try await store.insertTrack(
            makeTrack(1, recognition: .inbox(reason: .drm), addedAt: 1))
        let goodAccepted: TrackRecord = try await store.insertTrack(
            makeTrack(2, recognition: .autoAccepted(score: 0.9, source: "musicbrainz"), addedAt: 2))
        let goodVerify: TrackRecord = try await store.insertTrack(
            makeTrack(3, recognition: .toVerify(score: 0.6, source: "itunes"), addedAt: 3))
        let unknownState: TrackRecord = try await store.insertTrack(makeTrack(4, recognition: .tagged, addedAt: 4))
        let nullScore: TrackRecord = try await store.insertTrack(
            makeTrack(5, recognition: .autoAccepted(score: 0.9, source: "musicbrainz"), addedAt: 5))
        let nullSource: TrackRecord = try await store.insertTrack(
            makeTrack(6, recognition: .toVerify(score: 0.6, source: "itunes"), addedAt: 6))
        let badReason: TrackRecord = try await store.insertTrack(
            makeTrack(7, recognition: .inbox(reason: .noMatch), addedAt: 7))
        let nullReason: TrackRecord = try await store.insertTrack(
            makeTrack(8, recognition: .inbox(reason: .empty), addedAt: 8))
        let infinite: TrackRecord = try await store.insertTrack(
            makeTrack(9, recognition: .autoAccepted(score: 0.9, source: "musicbrainz"), addedAt: 9))
        let raw: SQLiteConnection = try SQLiteConnection(path: url.path)
        try raw.execute("UPDATE track SET rec_state = 'state_from_the_future' WHERE id = \(unknownState.id)")
        try raw.execute("UPDATE track SET rec_score = NULL WHERE id = \(nullScore.id)")
        try raw.execute("UPDATE track SET rec_source = NULL WHERE id = \(nullSource.id)")
        try raw.execute("UPDATE track SET rec_reason = 'reason_from_the_future' WHERE id = \(badReason.id)")
        try raw.execute("UPDATE track SET rec_reason = NULL WHERE id = \(nullReason.id)")
        try raw.execute("UPDATE track SET rec_score = 9e999 WHERE id = \(infinite.id)")
        let damaged: [Int64] = [unknownState.id, nullScore.id, nullSource.id, badReason.id, nullReason.id, infinite.id]

        // Every damaged row decodes as inbox / unreadable ...
        for id: Int64 in damaged {
            let record: TrackRecord? = try await store.track(id: id)
            XCTAssertEqual(record?.recognition, .inbox(reason: .unreadable), "id \(id)")
        }
        // ... and the Inbox filter returns exactly those rows plus the valid inbox row, in import order.
        let inbox: [TrackRecord] = try await store.tracks(inState: [.inbox])
        XCTAssertEqual(inbox.map { (r: TrackRecord) -> Int64 in r.id }, [goodInbox.id] + damaged)
        // They never show under the other kinds.
        let accepted: [TrackRecord] = try await store.tracks(inState: [.autoAccepted])
        XCTAssertEqual(accepted.map { (r: TrackRecord) -> Int64 in r.id }, [goodAccepted.id])
        let verify: [TrackRecord] = try await store.tracks(inState: [.toVerify])
        XCTAssertEqual(verify.map { (r: TrackRecord) -> Int64 in r.id }, [goodVerify.id])
        let tagged: [TrackRecord] = try await store.tracks(inState: [.tagged, .pending, .userConfirmed])
        XCTAssertTrue(tagged.isEmpty)
        // Mixed kinds: valid rows of the other kinds join, damaged rows still only through .inbox.
        let mixed: [TrackRecord] = try await store.tracks(inState: [.toVerify, .inbox])
        XCTAssertEqual(
            mixed.map { (r: TrackRecord) -> Int64 in r.id },
            [goodInbox.id, goodVerify.id] + damaged
        )
        // A page of the whole library agrees with the filter: no row decodes as inbox without being returned.
        let page: TrackPage = try await store.tracks(sort: .title, after: nil, limit: 100)
        let decodedInbox: [Int64] = page.rows.filter { (r: TrackRecord) -> Bool in
            if case .inbox = r.recognition { return true }
            return false
        }.map { (r: TrackRecord) -> Int64 in r.id }.sorted()
        XCTAssertEqual(decodedInbox, inbox.map { (r: TrackRecord) -> Int64 in r.id }.sorted())
    }

    // MARK: - Artist counts and title trimming

    func testAlbumOnlyArtistCountsTheTracksOfItsAlbums() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        _ = try await store.insertTrack(makeTrack(
            1, artists: [ArtistCredit(name: "Lead One")], album: AlbumRef(title: "Mixtape", artist: "Various Invented")))
        _ = try await store.insertTrack(makeTrack(
            2, artists: [ArtistCredit(name: "Lead Two")], album: AlbumRef(title: "Mixtape", artist: "Various Invented")))
        // Credited on its own track AND album artist of that track's album: counted once.
        _ = try await store.insertTrack(makeTrack(
            3, artists: [ArtistCredit(name: "Various Invented")], album: AlbumRef(title: "Mixtape", artist: "Various Invented")))
        // Credited on a track of somebody else's album (featured): one more.
        _ = try await store.insertTrack(makeTrack(
            4, artists: [ArtistCredit(name: "Lead One"), ArtistCredit(name: "Various Invented", role: .featured)],
            album: AlbumRef(title: "Own Record")))
        let artists: [ArtistRecord] = try await store.artists()
        func count(_ name: String) -> Int? {
            return artists.first { (a: ArtistRecord) -> Bool in a.name == name }?.trackCount
        }
        XCTAssertEqual(count("Various Invented"), 4)
        XCTAssertEqual(count("Lead One"), 2)
        XCTAssertEqual(count("Lead Two"), 1)
    }

    func testTitlesAreTrimmedOnInsertAndUpdate() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let inserted: TrackRecord = try await store.insertTrack(makeTrack(1, title: " \n\t Padded Title \r\n"))
        XCTAssertEqual(inserted.title, "Padded Title")
        XCTAssertEqual(inserted.titleKey, "padded title")
        let hits: [TrackRecord] = try await store.search("padded title", limit: 5)
        XCTAssertEqual(names(hits), ["Padded Title"])
        let updated: TrackRecord = try await store.updateMetadata(
            trackID: inserted.id, title: "\t  Renamed Song \n", version: nil, artists: [], album: nil, year: nil)
        XCTAssertEqual(updated.title, "Renamed Song")
        XCTAssertEqual(updated.titleKey, "renamed song")
        let renamed: [TrackRecord] = try await store.search("renamed song", limit: 5)
        XCTAssertEqual(names(renamed), ["Renamed Song"])
        let page: TrackPage = try await store.tracks(sort: .title, after: nil, limit: 5)
        XCTAssertEqual(names(page.rows), ["Renamed Song"])
    }

    // MARK: - Palette

    func testPaletteRoundTripAndClear() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await store.insertTrack(makeTrack(1, album: AlbumRef(title: "Painted")))
        guard let albumID: Int64 = track.albumID else {
            XCTFail("album expected")
            return
        }
        let unset: [AlbumRecord] = try await store.albums()
        XCTAssertNil(unset.first?.palette)
        let palette: PressingPalette = PaletteExtractor().extract(PressingFixture.vivid.image())
        XCTAssertEqual(palette.kind, .pressing)
        try await store.setPalette(albumID: albumID, palette)
        let stored: [AlbumRecord] = try await store.albums()
        guard let decoded: PressingPalette = stored.first?.palette else {
            XCTFail("palette expected")
            return
        }
        XCTAssertEqual(decoded.kind, palette.kind)
        XCTAssertEqual(decoded.disc.l, palette.disc.l, accuracy: 1e-4)
        XCTAssertEqual(decoded.disc.c, palette.disc.c, accuracy: 1e-4)
        XCTAssertEqual(decoded.disc.h, palette.disc.h, accuracy: 1e-4)
        XCTAssertEqual(decoded.accents.count, palette.accents.count)
        try await store.setPalette(albumID: albumID, nil)
        let cleared: [AlbumRecord] = try await store.albums()
        XCTAssertNil(cleared.first?.palette)
    }

    /// The player's disc reads the album palette with the track (slice 5.1): set, cleared, and absent without album.
    func testTrackReadCarriesTheAlbumPalette() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await store.insertTrack(makeTrack(1, album: AlbumRef(title: "Painted")))
        let loose: TrackRecord = try await store.insertTrack(makeTrack(2))
        guard let albumID: Int64 = track.albumID else {
            XCTFail("album expected")
            return
        }
        let before: [TrackRecord] = try await store.tracks(ids: [track.id, loose.id])
        XCTAssertNil(before.first?.albumPalette, "never computed")
        let palette: PressingPalette = PaletteExtractor().extract(PressingFixture.vivid.image())
        try await store.setPalette(albumID: albumID, palette)
        let after: [TrackRecord] = try await store.tracks(ids: [track.id, loose.id])
        XCTAssertEqual(after.count, 2)
        XCTAssertEqual(after.first?.albumPalette?.kind, .pressing)
        XCTAssertEqual(after.first?.albumPalette?.disc.h ?? -1, palette.disc.h, accuracy: 1e-4)
        XCTAssertNil(after.last?.albumPalette, "a track without album has no palette")
        try await store.setPalette(albumID: albumID, nil)
        let cleared: [TrackRecord] = try await store.tracks(ids: [track.id])
        XCTAssertNil(cleared.first?.albumPalette)
    }

    // MARK: - Persistence

    func testReopeningAFileDatabaseKeepsDataAndDoesNotRerunMigrations() async throws {
        let url: URL = databaseURL()
        var firstID: Int64 = 0
        do {
            let store: LibraryStore = try LibraryStore(databaseURL: url)
            let record: TrackRecord = try await store.insertTrack(makeTrack(
                1, title: "Kept Across Restarts", artists: [ArtistCredit(name: "Persistent Band")],
                album: AlbumRef(title: "Durable")))
            firstID = record.id
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let inspector: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try inspector.readUserVersion(), LibrarySchema.latestVersion)
        let mode: String? = try scalarText(inspector, "PRAGMA journal_mode")
        XCTAssertEqual(mode?.lowercased(), "wal")

        let again: LibraryStore = try LibraryStore(databaseURL: url)  // would fail on "table artist already exists"
        let count: Int = try await again.trackCount()
        XCTAssertEqual(count, 1)
        let record: TrackRecord? = try await again.track(id: firstID)
        XCTAssertEqual(record?.title, "Kept Across Restarts")
        XCTAssertEqual(record?.artists.first?.name, "Persistent Band")
        let hits: [TrackRecord] = try await again.search("persistent", limit: 5)
        XCTAssertEqual(hits.count, 1)
        let next: TrackRecord = try await again.insertTrack(makeTrack(2, title: "Second Session"))
        XCTAssertGreaterThan(next.id, firstID)
        XCTAssertEqual(try inspector.readUserVersion(), LibrarySchema.latestVersion)
    }

    func testDatabaseFromANewerAppIsRefusedAndLeftAlone() async throws {
        let url: URL = databaseURL()
        do {
            let raw: SQLiteConnection = try SQLiteConnection(path: url.path)
            try raw.execute("CREATE TABLE marker(x INTEGER)")
            try raw.setUserVersion(LibrarySchema.latestVersion + 5)
        }
        XCTAssertThrowsError(try LibraryStore(databaseURL: url)) { (error: Error) in
            XCTAssertEqual(
                error as? MigrationError,
                MigrationError.databaseIsNewer(found: LibrarySchema.latestVersion + 5, supported: LibrarySchema.latestVersion)
            )
        }
        let raw: SQLiteConnection = try SQLiteConnection(path: url.path)
        XCTAssertEqual(try raw.readUserVersion(), LibrarySchema.latestVersion + 5)
        XCTAssertEqual(try scalarInt(raw, "SELECT count(*) FROM sqlite_master WHERE name = 'track'"), 0)
    }

    // MARK: - Scale

    func testTenThousandTracksBulkInsertSearchAndPage() async throws {
        // A file database (WAL, one real commit per insert) so the timing reflects the device path.
        let store: LibraryStore = try LibraryStore(databaseURL: databaseURL("bulk.sqlite"))
        let started: Date = Date()
        let words: [String] = ["Sea", "Hill", "Lake", "Wind", "Fire"]
        for number in 0..<10_000 {
            let albumIndex: Int = number % 1500  // an album belongs to one artist: 1,500 albums, 700 artists
            let new: NewTrack = makeTrack(
                number,
                title: "Song \(number) of the \(words[number % 5])",
                artists: [ArtistCredit(name: "Artist \(albumIndex % 700)")],
                album: AlbumRef(title: "Album \(albumIndex)"),
                recognition: number % 10 == 0 ? RecognitionState.pending : RecognitionState.tagged,
                addedAt: Int64(number)
            )
            _ = try await store.insertTrack(new)
        }
        let afterInsert: Date = Date()
        let hits: [TrackRecord] = try await store.search("song 4243 wind", limit: 50)
        let afterSearch: Date = Date()
        let page: TrackPage = try await store.tracks(sort: .recentlyAdded, after: nil, limit: 100)
        let afterPage: Date = Date()
        let inbox: [TrackRecord] = try await store.tracks(inState: [.pending], limit: 5000)
        let afterInbox: Date = Date()
        let artistPage: TrackPage = try await store.tracks(sort: .artist, after: nil, limit: 200)
        let afterArtistPage: Date = Date()
        let albumHits: [AlbumRecord] = try await store.searchAlbums("album 14", limit: 50)
        let afterAlbumSearch: Date = Date()
        let artistHits: [ArtistRecord] = try await store.searchArtists("artist 6", limit: 50)
        let afterArtistSearch: Date = Date()
        let random: [TrackRecord] = try await store.randomTracks(limit: 500)
        let afterRandom: Date = Date()

        func milliseconds(_ from: Date, _ to: Date) -> Int { return Int(to.timeIntervalSince(from) * 1000) }
        print("[LibraryStoreTests] 10,000 tracks: insert \(milliseconds(started, afterInsert)) ms, "
            + "search \(milliseconds(afterInsert, afterSearch)) ms (\(hits.count) hits), "
            + "page of 100 \(milliseconds(afterSearch, afterPage)) ms, "
            + "inbox \(milliseconds(afterPage, afterInbox)) ms (\(inbox.count) rows), "
            + "artist page of 200 \(milliseconds(afterInbox, afterArtistPage)) ms, "
            + "searchAlbums \(milliseconds(afterArtistPage, afterAlbumSearch)) ms (\(albumHits.count) rows), "
            + "searchArtists \(milliseconds(afterAlbumSearch, afterArtistSearch)) ms (\(artistHits.count) rows), "
            + "random 500 \(milliseconds(afterArtistSearch, afterRandom)) ms (\(random.count) rows)")
        XCTAssertEqual(artistPage.rows.count, 200)
        XCTAssertEqual(artistPage.rows.first?.artistKey, "artist 0")
        XCTAssertEqual(albumHits.count, 50)
        XCTAssertEqual(artistHits.count, 50)
        XCTAssertEqual(random.count, 500)

        let count: Int = try await store.trackCount()
        XCTAssertEqual(count, 10_000)
        XCTAssertEqual(page.rows.count, 100)
        XCTAssertEqual(page.rows.first?.title, "Song 9999 of the Fire")
        XCTAssertNotNil(page.next)
        XCTAssertEqual(names(hits), ["Song 4243 of the Wind"])
        XCTAssertEqual(inbox.count, 1000)
        let artists: [ArtistRecord] = try await store.artists()
        XCTAssertEqual(artists.count, 700)
        let albums: [AlbumRecord] = try await store.albums()
        XCTAssertEqual(albums.count, 1500)
        XCTAssertLessThan(afterInbox.timeIntervalSince(started), 30, "generous bound: the numbers are printed above")
    }
}
