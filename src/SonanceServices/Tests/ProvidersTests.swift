import Foundation
import XCTest
import SonanceCore
@testable import SonanceServices

/// An in-memory `ResponseCache` (the app's one lives in the SQLite store).
actor MemoryCache: ResponseCache {
    private var entries: [String: CachedBody] = [:]
    private(set) var savedKeys: [String] = []

    private func key(_ provider: String, _ url: URL) -> String {
        return provider + " " + url.absoluteString
    }

    func preload(provider: String, url: URL, _ body: CachedBody) {
        entries[key(provider, url)] = body
    }

    func cachedBody(provider: String, url: URL) -> CachedBody? {
        return entries[key(provider, url)]
    }

    func save(provider: String, url: URL, body: Data, isMiss: Bool) {
        entries[key(provider, url)] = isMiss ? .miss : .hit(body)
        savedKeys.append(key(provider, url))
    }

    func entry(provider: String, url: URL) -> CachedBody? {
        return entries[key(provider, url)]
    }
}

/// MusicBrainz, iTunes and Cover Art Archive providers on synthetic JSON (invented names only).
final class ProvidersTests: XCTestCase {
    private func queue(_ fake: FakeTransport) -> ProviderQueue {
        return ProviderQueue(version: "1.0", transport: fake, clock: TestClock(), policy: TestSupport.unspaced)
    }

    private func entries(_ outcome: ProviderOutcome, file: StaticString = #filePath, line: UInt = #line) -> [CatalogEntry] {
        guard case .matches(let found) = outcome else {
            XCTFail("expected matches, got \(outcome)", file: file, line: line)
            return []
        }
        return found
    }

    /// ADR 0066 #3: everybody after the first "feat." is a guest, whatever joins them; a duet partner is not.
    func testTheNamesAfterAFeatJoinPhraseAreGuests() {
        let cases: [(phrases: [String], guests: [String])] = [
            ([" & ", " feat. ", " & ", ""], ["Dune", "Mira"]),
            ([" (Ft. ", ", ", ")", ""], ["Tomas", "Dune", "Mira"]),
            ([" featuring ", "", "", ""], ["Tomas", "Dune", "Mira"]),
            ([" & ", ", ", " with ", " feat. "], []),
            ([" & defeat ", " x ", " vs. ", ""], []),
        ]
        for example: (phrases: [String], guests: [String]) in cases {
            let names: [String] = ["Orla", "Tomas", "Dune", "Mira"]
            let credits: [String] = zip(names, example.phrases).map { (credit: (String, String)) -> String in
                "{\"name\":\"\(credit.0)\",\"joinphrase\":\"\(credit.1)\"}"
            }
            let json: String = "{\"recordings\":[{\"id\":\"r\",\"title\":\"Glass\",\"artist-credit\":["
                + credits.joined(separator: ",") + "]}]}"
            let mapped: [CatalogEntry] = entries(
                MusicBrainzProvider.outcome(decoding: Data(json.utf8), source: .musicBrainzFielded, fileIsLive: false))
            XCTAssertEqual(mapped.first?.allArtists, names)
            XCTAssertEqual(mapped.first?.guests, example.guests, example.phrases.joined(separator: "|"))
        }
    }

    // MARK: - MusicBrainz mapping and prior

    func testMusicBrainzJSONMapsToCatalogEntriesWithThePrior() {
        let body: Data = Data(Fixtures.musicBrainzSearch.utf8)
        let mapped: [CatalogEntry] = entries(
            MusicBrainzProvider.outcome(decoding: body, source: .musicBrainzSplitFree, fileIsLive: false)
        )
        XCTAssertEqual(mapped.count, 5, "the empty-title recording is skipped")
        guard mapped.count == 5 else {
            return
        }

        let album: CatalogEntry = mapped[0]
        XCTAssertEqual(album.source, .musicBrainzSplitFree)
        XCTAssertEqual(album.title, "Glass Meridian")
        XCTAssertEqual(album.primaryArtist, "Orla Venn")
        XCTAssertEqual(album.artistVariants, ["Orla Venn", "Orla V."])
        XCTAssertEqual(album.allArtists, ["Orla Venn", "Tomas Reed"])
        XCTAssertEqual(album.guests, ["Tomas Reed"])
        XCTAssertEqual(album.lengthMs, 201000)
        XCTAssertEqual(album.prior, 1.0, accuracy: 0.0001, "the album release beats the compilation")
        XCTAssertEqual(album.albumTitle, "Northern Lanterns")
        XCTAssertEqual(album.releaseGroupID, "b0000000-0000-4000-8000-000000000001")
        XCTAssertEqual(album.recordingID, "a1b2c3d4-0001-4000-8000-000000000001")
        XCTAssertEqual(album.year, 2004)
        XCTAssertNil(album.albumArtist)

        let live: CatalogEntry = mapped[1]
        XCTAssertEqual(live.prior, 0.7 * 0.8, accuracy: 0.0001, "live release, studio file")
        XCTAssertEqual(live.albumTitle, "Live at the Example Hall")
        XCTAssertEqual(live.lengthMs, 245500)

        let compilation: CatalogEntry = mapped[2]
        XCTAssertEqual(compilation.prior, 0.85, accuracy: 0.0001)
        XCTAssertEqual(compilation.albumArtist, "Various Artists")
        XCTAssertEqual(compilation.year, 2015)

        let bootleg: CatalogEntry = mapped[3]
        XCTAssertEqual(bootleg.prior, 0.9, accuracy: 0.0001, "unofficial single: 1.0 × 0.9")
        XCTAssertNil(bootleg.lengthMs)
        XCTAssertNil(bootleg.year)

        let bare: CatalogEntry = mapped[4]
        XCTAssertEqual(bare.prior, 0.8, accuracy: 0.0001, "no releases")
        XCTAssertNil(bare.albumTitle)
        XCTAssertNil(bare.releaseGroupID)
    }

    func testMusicBrainzPriorForALiveFile() {
        let body: Data = Data(Fixtures.musicBrainzSearch.utf8)
        let mapped: [CatalogEntry] = entries(
            MusicBrainzProvider.outcome(decoding: body, source: .musicBrainzFielded, fileIsLive: true)
        )
        guard mapped.count == 5 else {
            return XCTFail("expected 5 entries")
        }
        XCTAssertEqual(mapped[0].source, .musicBrainzFielded)
        XCTAssertEqual(mapped[0].prior, 0.8, accuracy: 0.0001, "studio recording, live file: × 0.8")
        XCTAssertEqual(mapped[1].prior, 1.0, accuracy: 0.0001, "live recording, live file")
    }

    func testMusicBrainzEmptyAndMalformedBodies() {
        let empty: ProviderOutcome = MusicBrainzProvider.outcome(
            decoding: Data(Fixtures.musicBrainzEmpty.utf8),
            source: .musicBrainzSplitFree,
            fileIsLive: false
        )
        XCTAssertEqual(empty, .notFound)
        let malformed: ProviderOutcome = MusicBrainzProvider.outcome(
            decoding: Data("<html>busy</html>".utf8),
            source: .musicBrainzSplitFree,
            fileIsLive: false
        )
        XCTAssertEqual(malformed, .failed)
    }

    // MARK: - MusicBrainz queries

    func testSplitFreeQueryCarriesOnlyTokensAndTheDurationWindow() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.json(Fixtures.musicBrainzSearch)])
        let provider: MusicBrainzProvider = MusicBrainzProvider(queue: queue(fake))
        let name: ParsedName = TestSupport.parsedName(
            tokens: ["orla", "venn", "a", "glass", "meridian", "7"],
            cleaned: "Orla Venn - a Glass Meridian 7"
        )
        let outcome: ProviderOutcome = await provider.splitFree(
            name: name,
            durationMs: 201000,
            window: 5000,
            priority: .background
        )
        XCTAssertEqual(entries(outcome).count, 5)

        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 1)
        let sent: String = urls.first ?? ""
        XCTAssertTrue(sent.hasPrefix("https://musicbrainz.org/ws/2/recording?fmt=json&limit=50&query="))
        XCTAssertFalse(sent.contains(" "))
        let query: String? = TestSupport.queryValue("query", in: sent)
        XCTAssertEqual(
            query,
            "recording:(orla venn glass meridian 7) AND artist:(orla venn glass meridian 7) AND dur:[196000 TO 206000]"
        )
        XCTAssertFalse(query?.contains("/") ?? true)
        XCTAssertFalse(query?.contains("\\") ?? true)
        XCTAssertFalse(query?.contains(".") ?? true)
    }

    func testSplitFreeWithoutDurationSendsNothing() async {
        let fake: FakeTransport = FakeTransport()
        let provider: MusicBrainzProvider = MusicBrainzProvider(queue: queue(fake))
        let name: ParsedName = TestSupport.parsedName(tokens: ["orla", "venn"])
        let outcome: ProviderOutcome = await provider.splitFree(name: name, durationMs: 0, window: 5000, priority: .visible)
        XCTAssertEqual(outcome, .notFound)
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 0)
    }

    func testFieldedQueryUsesTheSplitPairWithoutNoise() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.json(Fixtures.musicBrainzEmpty)])
        let provider: MusicBrainzProvider = MusicBrainzProvider(queue: queue(fake))
        let split: NameSplit = NameSplit(artist: "Orla Venn", title: "Glass Meridian (Official Video)")
        let outcome: ProviderOutcome = await provider.fielded(split: split, fileIsLive: false, priority: .background)
        XCTAssertEqual(outcome, .notFound)

        let sent: String = await fake.urls().first ?? ""
        XCTAssertTrue(sent.hasPrefix("https://musicbrainz.org/ws/2/recording?fmt=json&limit=25&query="))
        XCTAssertEqual(TestSupport.queryValue("query", in: sent), "recording:(glass meridian) AND artist:(orla venn)")
    }

    func testFieldedQueryWithAnEmptySideSendsNothing() async {
        let fake: FakeTransport = FakeTransport()
        let provider: MusicBrainzProvider = MusicBrainzProvider(queue: queue(fake))
        let split: NameSplit = NameSplit(artist: "", title: "Glass Meridian")
        let outcome: ProviderOutcome = await provider.fielded(split: split, fileIsLive: false, priority: .background)
        XCTAssertEqual(outcome, .notFound)
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 0)
    }

    func testMusicBrainzBusyIsBusy() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("musicbrainz.org", [.code(503, retryAfter: "3")])
        let provider: MusicBrainzProvider = MusicBrainzProvider(queue: queue(fake))
        let name: ParsedName = TestSupport.parsedName(tokens: ["orla", "venn"])
        let outcome: ProviderOutcome = await provider.splitFree(
            name: name,
            durationMs: 200000,
            window: 5000,
            priority: .background
        )
        XCTAssertEqual(outcome, .busy(retryAfterSeconds: 3))
    }

    func testEncodingHelpers() {
        XCTAssertEqual(QueryEncoding.luceneEscaped("ac:dc("), "ac\\:dc\\(")
        XCTAssertEqual(QueryEncoding.luceneEscaped("plain7"), "plain7")
        XCTAssertEqual(QueryEncoding.component("a b+c&d=e"), "a%20b%2Bc%26d%3De")
        XCTAssertEqual(QueryEncoding.component("caffè"), "caff%C3%A8")
    }

    // MARK: - Cache

    func testCacheHitSkipsTheTransportAndMissIsNotFound() async {
        let fake: FakeTransport = FakeTransport()
        let cache: MemoryCache = MemoryCache()
        let provider: MusicBrainzProvider = MusicBrainzProvider(queue: queue(fake), cache: cache)
        let hitSplit: NameSplit = NameSplit(artist: "Orla Venn", title: "Glass Meridian")
        let missSplit: NameSplit = NameSplit(artist: "Dune Arcade", title: "Unheard Thing")
        guard let hitURL: URL = MusicBrainzProvider.searchURL(
            query: MusicBrainzProvider.fieldedQuery(split: hitSplit, noiseTokens: []) ?? "",
            limit: 25
        ), let missURL: URL = MusicBrainzProvider.searchURL(
            query: MusicBrainzProvider.fieldedQuery(split: missSplit, noiseTokens: []) ?? "",
            limit: 25
        ) else {
            return XCTFail("URLs")
        }
        await cache.preload(provider: "musicbrainz", url: hitURL, .hit(Data(Fixtures.musicBrainzSearch.utf8)))
        await cache.preload(provider: "musicbrainz", url: missURL, .miss)

        let hit: ProviderOutcome = await provider.fielded(split: hitSplit, fileIsLive: false, priority: .visible)
        XCTAssertEqual(entries(hit).count, 5)
        let miss: ProviderOutcome = await provider.fielded(split: missSplit, fileIsLive: false, priority: .visible)
        XCTAssertEqual(miss, .notFound)
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 0, "cached answers cost no request")
    }

    func testOnlyDecodedSuccessIsCachedNeverBusyOrFailed() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("query=recording%3A%28glass%20meridian%29", [.json(Fixtures.musicBrainzSearch)])
        await fake.stub("query=recording%3A%28unheard%20thing%29", [.json(Fixtures.musicBrainzEmpty)])
        await fake.stub("query=recording%3A%28shed%20song%29", [.code(503)])
        await fake.stub("query=recording%3A%28broken%20song%29", [.json("not json")])
        let cache: MemoryCache = MemoryCache()
        let provider: MusicBrainzProvider = MusicBrainzProvider(queue: queue(fake), cache: cache)

        let found: ProviderOutcome = await provider.fielded(
            split: NameSplit(artist: "Orla Venn", title: "Glass Meridian"), fileIsLive: false, priority: .background
        )
        let empty: ProviderOutcome = await provider.fielded(
            split: NameSplit(artist: "Dune Arcade", title: "Unheard Thing"), fileIsLive: false, priority: .background
        )
        let busy: ProviderOutcome = await provider.fielded(
            split: NameSplit(artist: "Lumen Fold", title: "Shed Song"), fileIsLive: false, priority: .background
        )
        let failed: ProviderOutcome = await provider.fielded(
            split: NameSplit(artist: "Lumen Fold", title: "Broken Song"), fileIsLive: false, priority: .background
        )
        XCTAssertEqual(entries(found).count, 5)
        XCTAssertEqual(empty, .notFound)
        XCTAssertEqual(busy, .busy(retryAfterSeconds: nil))
        XCTAssertEqual(failed, .failed)

        let saved: [String] = await cache.savedKeys
        XCTAssertEqual(saved.count, 2, "only the 200s that decoded")
        XCTAssertTrue(saved.allSatisfy { (key: String) -> Bool in key.hasPrefix("musicbrainz ") })
        let sentURLs: [String] = await fake.urls()
        if let emptyURL: URL = sentURLs.dropFirst().first.flatMap({ (text: String) -> URL? in URL(string: text) }) {
            let stored: CachedBody? = await cache.entry(provider: "musicbrainz", url: emptyURL)
            XCTAssertEqual(stored, .miss)
        } else {
            XCTFail("the empty search was sent")
        }
    }

    func testITunesCacheUsesItsOwnProviderName() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("itunes.apple.com", [.json(Fixtures.iTunesSearch)])
        let cache: MemoryCache = MemoryCache()
        let provider: ITunesProvider = ITunesProvider(queue: queue(fake), cache: cache)
        let name: ParsedName = TestSupport.parsedName(tokens: ["orla", "venn", "glass", "meridian"])
        _ = await provider.search(name: name, priority: .background)
        _ = await provider.search(name: name, priority: .background)

        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 1, "the second search is a cache hit")
        let saved: [String] = await cache.savedKeys
        XCTAssertEqual(saved.count, 1)
        XCTAssertTrue(saved.first?.hasPrefix("itunes ") ?? false)
    }

    // MARK: - iTunes

    func testITunesMappingIgnoresArtworkAndIDs() {
        let mapped: [CatalogEntry] = entries(
            ITunesProvider.outcome(decoding: Data(Fixtures.iTunesSearch.utf8), fileIsLive: false)
        )
        XCTAssertEqual(mapped.count, 3, "a result without a track name is skipped")
        guard mapped.count == 3 else {
            return
        }
        XCTAssertEqual(mapped.map { (entry: CatalogEntry) -> String in entry.primaryArtist },
                       ["Orla Venn", "Orla Venn", "Featherline"])
        XCTAssertEqual(mapped[0].allArtists, ["Orla Venn", "Tomas Reed"], "credits split like MusicBrainz ones")
        XCTAssertEqual(mapped[0].artistVariants, ["Orla Venn"])
        XCTAssertEqual(mapped[0].lengthMs, 201000)
        XCTAssertEqual(mapped[0].prior, 1.0, accuracy: 0.0001)
        XCTAssertEqual(mapped[1].prior, 0.8, accuracy: 0.0001, "live collection, studio file")
        XCTAssertEqual(mapped[2].prior, 1.0, accuracy: 0.0001)
        for entry in mapped {
            XCTAssertEqual(entry.source, .iTunes)
            XCTAssertNil(entry.albumTitle)
            XCTAssertNil(entry.recordingID)
            XCTAssertNil(entry.releaseGroupID)
            XCTAssertNil(entry.albumArtist)
            XCTAssertNil(entry.year)
            let texts: [String] = [entry.title, entry.primaryArtist] + entry.artistVariants + entry.allArtists
            XCTAssertFalse(texts.contains { (text: String) -> Bool in text.contains("example.invalid") })
        }
    }

    func testITunesPrimaryArtistSplit() {
        XCTAssertEqual(ITunesProvider.primaryArtist(of: "Orla Venn & Tomas Reed"), "Orla Venn")
        XCTAssertEqual(ITunesProvider.primaryArtist(of: "Orla Venn, Tomas Reed"), "Orla Venn")
        XCTAssertEqual(ITunesProvider.primaryArtist(of: "Orla Venn Feat. Tomas Reed"), "Orla Venn")
        XCTAssertEqual(ITunesProvider.primaryArtist(of: "Featherline"), "Featherline")
        XCTAssertEqual(ITunesProvider.primaryArtist(of: "Defeat Parade"), "Defeat Parade")
    }

    func testITunesSearchSendsOneQueryWithoutVersionWords() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("itunes.apple.com", [.json(Fixtures.iTunesSearch)])
        let provider: ITunesProvider = ITunesProvider(queue: queue(fake))
        let name: ParsedName = TestSupport.parsedName(
            tokens: ["orla", "venn", "glass", "meridian", "live", "remix"],
            isLive: true
        )
        let outcome: ProviderOutcome = await provider.search(name: name, priority: .visible)
        let mapped: [CatalogEntry] = entries(outcome)
        XCTAssertEqual(mapped.first?.prior ?? 0, 0.8, accuracy: 0.0001, "studio collection, live file")

        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 1, "no artwork or preview request")
        let sent: String = urls.first ?? ""
        XCTAssertTrue(sent.hasPrefix("https://itunes.apple.com/search?media=music&entity=song&limit=25&term="))
        XCTAssertEqual(TestSupport.queryValue("term", in: sent), "orla venn glass meridian")
    }

    func testITunesOnlyVersionWordsSendsNothing() async {
        let fake: FakeTransport = FakeTransport()
        let provider: ITunesProvider = ITunesProvider(queue: queue(fake))
        let outcome: ProviderOutcome = await provider.search(
            name: TestSupport.parsedName(tokens: ["live", "remix"]),
            priority: .visible
        )
        XCTAssertEqual(outcome, .notFound)
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 0)
    }

    // MARK: - Cover Art Archive

    func testCoverOutcomes() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("b0000000-0000-4000-8000-000000000001/front-500", [.status(200, headers: [:], body: "JPEGDATA")])
        await fake.stub("b0000000-0000-4000-8000-000000000002/front-500", [.code(404)])
        await fake.stub("b0000000-0000-4000-8000-000000000003/front-500", [.code(503, retryAfter: "4")])
        let provider: CoverArtProvider = CoverArtProvider(queue: queue(fake))

        let image: CoverOutcome = await provider.frontCover(
            releaseGroupID: "B0000000-0000-4000-8000-000000000001",
            priority: .background
        )
        let missing: CoverOutcome = await provider.frontCover(
            releaseGroupID: "b0000000-0000-4000-8000-000000000002",
            priority: .background
        )
        let busy: CoverOutcome = await provider.frontCover(
            releaseGroupID: "b0000000-0000-4000-8000-000000000003",
            priority: .background
        )
        XCTAssertEqual(image, .image(Data("JPEGDATA".utf8)))
        XCTAssertEqual(missing, .notFound)
        XCTAssertEqual(busy, .busy(4))
        let first: String = await fake.urls().first ?? ""
        XCTAssertEqual(
            first,
            "https://coverartarchive.org/release-group/b0000000-0000-4000-8000-000000000001/front-500",
            "the ID is lowercased"
        )
    }

    func testInvalidCoverIDSendsNoRequest() async {
        let fake: FakeTransport = FakeTransport()
        let provider: CoverArtProvider = CoverArtProvider(queue: queue(fake))
        for bad in ["", "../../front", "b0000000-0000-4000-8000", "b0000000-0000-4000-8000-00000000000g"] {
            let outcome: CoverOutcome = await provider.frontCover(releaseGroupID: bad, priority: .visible)
            XCTAssertEqual(outcome, .failed)
        }
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 0)
    }
}
