import Foundation
import XCTest
import SonanceCore
@testable import SonanceServices

/// "Scopri" on synthetic answers in the shape of the Internet Archive's (every name is invented).
final class DiscoverProviderTests: XCTestCase {
    private struct Seeded: RandomNumberGenerator, Sendable {
        var state: UInt64

        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private actor MemoryCache: ResponseCache {
        private(set) var entries: [String: CachedBody] = [:]

        func cachedBody(provider: String, url: URL) -> CachedBody? {
            return entries[provider + url.absoluteString]
        }

        func save(provider: String, url: URL, body: Data, isMiss: Bool) {
            entries[provider + url.absoluteString] = isMiss ? .miss : .hit(body)
        }

        func texts() -> [String] {
            return entries.values.compactMap { (entry: CachedBody) -> String? in
                guard case .hit(let body) = entry else { return nil }
                return String(decoding: body, as: UTF8.self)
            }
        }
    }

    private func provider(_ fake: FakeTransport, cache: (any ResponseCache)? = nil) -> DiscoverProvider {
        return DiscoverProvider(
            queue: ProviderQueue(version: "1.0", transport: fake, clock: TestClock(), policy: TestSupport.unspaced),
            cache: cache)
    }

    private func doc(_ id: String, title: String = "Porto", creator: String = "\"Banda Uno\"") -> String {
        return """
            {"identifier":"\(id)","title":"\(title)","creator":\(creator),"subject":"jazz","item_size":90000000,
            "licenseurl":"http://creativecommons.org/licenses/by-nc-nd/3.0/","collection":["netlabels","etichetta"]}
            """
    }

    private func answer(_ docs: [String], total: Int) -> FakeReply {
        return .json("{\"response\":{\"numFound\":\(total),\"start\":0,\"docs\":[\(docs.joined(separator: ","))]}}")
    }

    private let item: String = """
        {"created":1,"item_size":111217135,"reviews":[{"reviewer":"Tizio","reviewbody":"scrivimi"}],
        "metadata":{"identifier":"ab012","title":"[AB012] Banda Uno - Porto","creator":"Banda Uno","date":"2005-02-07",
        "licenseurl":"http://creativecommons.org/licenses/by-nc-nd/2.5/","uploader":"tizio@example.org",
        "collection":["etichetta","netlabels"],"subject":["jazz","dub"]},
        "files":[
        {"name":"02 Sera.mp3","source":"original","format":"VBR MP3","title":"Sera","artist":"Banda Uno","track":"2/2",
         "size":"5216128","length":"217.33","external-identifier":["urn:a","urn:b"]},
        {"name":"01 Alba.mp3","source":"original","format":"VBR MP3","title":["Alba"],"creator":"Banda Due","track":1,
         "size":"7040896","length":"04:53"},
        {"name":"01 Alba_64kb.mp3","source":"derivative","original":"01 Alba.mp3","format":"64Kbps MP3","size":"2350520"},
        {"name":"segreto.mp3","source":"original","format":"VBR MP3","title":"Segreto","private":"true","size":"70"},
        {"name":"copertina front.jpg","source":"original","format":"JPEG","size":"644304"},
        {"name":"ab012_meta.xml","source":"metadata","format":"Metadata"}]}
        """

    // MARK: Record

    func testARecordWithItsTracks() async throws {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/metadata/ab012", [.json(item)])
        let outcome: DiscoverOutcome<DiscoverRecord> = await provider(fake).record(id: "ab012")
        guard case .found(let record) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(record.summary.title, "Porto")
        XCTAssertEqual(record.summary.artist, "Banda Uno")
        XCTAssertEqual(record.summary.license.name, "CC BY-NC-ND 2.5")
        XCTAssertEqual(record.tracks.map(\.title), ["Alba", "Sera"])
        XCTAssertEqual(record.tracks.map(\.artist), ["Banda Due", "Banda Uno"])
        XCTAssertEqual(record.tracks.map(\.seconds), [293, 217.33])
        XCTAssertEqual(record.totalBytes, 12_257_024)
        XCTAssertEqual(record.coverFileName, "copertina front.jpg")
    }

    func testARecordIsKeptWithoutThePeopleInTheAnswer() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/metadata/ab012", [.json(item)])
        let cache: MemoryCache = MemoryCache()
        let discover: DiscoverProvider = provider(fake, cache: cache)
        let first: DiscoverOutcome<DiscoverRecord> = await discover.record(id: "ab012")
        let second: DiscoverOutcome<DiscoverRecord> = await discover.record(id: "ab012")
        XCTAssertEqual(first, second)
        let requests: Int = await fake.requestCount()
        XCTAssertEqual(requests, 1)
        let kept: [String] = await cache.texts()
        XCTAssertEqual(kept.count, 1)
        for word: String in ["tizio", "Tizio", "scrivimi", "uploader"] {
            XCTAssertFalse(kept.contains { (text: String) -> Bool in text.contains(word) }, word)
        }
    }

    func testItemsThatAreGoneOrLockedOrNotRecords() async {
        let cases: [String: FakeReply] = [
            "vuoto": .json("{}"),
            "spento": .json("{\"is_dark\":true,\"metadata\":{\"identifier\":\"spento\"}}"),
            "chiuso": .json(item.replacingOccurrences(
                of: "\"uploader\"", with: "\"access-restricted-item\":\"true\",\"uploader\"")),
            "senza-licenza": .json(item.replacingOccurrences(of: "creativecommons.org", with: "example.org")),
            "assente": .code(404),
        ]
        for (id, reply): (String, FakeReply) in cases {
            let fake: FakeTransport = FakeTransport()
            await fake.stub("/metadata/", [reply])
            let discover: DiscoverProvider = provider(fake, cache: MemoryCache())
            for _ in 0..<2 {
                let outcome: DiscoverOutcome<DiscoverRecord> = await discover.record(id: id)
                XCTAssertEqual(outcome, .notFound, id)
            }
            let requests: Int = await fake.requestCount()
            XCTAssertEqual(requests, 1, "\(id): a refusal is remembered")
        }
    }

    func testABusyOrOddAnswerIsNotAMiss() async {
        for reply: FakeReply in [.code(503), .code(500), .failure(.offline), .json("<html>"), .json("[]"),
                                 .json("{\"error\":\"fault\"}"), .json("{\"created\":1}")] {
            let fake: FakeTransport = FakeTransport()
            await fake.stub("archive.org", [reply])
            let cache: MemoryCache = MemoryCache()
            let discover: DiscoverProvider = provider(fake, cache: cache)
            let record: DiscoverOutcome<DiscoverRecord> = await discover.record(id: "ab012")
            XCTAssertEqual(record, .retryLater)
            let search: DiscoverOutcome<DiscoverResults> = await discover.search(text: "porto")
            XCTAssertEqual(search, .retryLater)
            let draw: DiscoverOutcome<[DiscoverSummary]> = await discover.draw(genre: .jazz, limit: 1, currentYear: 2026)
            XCTAssertEqual(draw, .retryLater)
            let kept: Int = await cache.entries.count
            XCTAssertEqual(kept, 0)
        }
    }

    func testAnIDThatIsNotOneSendsNothing() async {
        let fake: FakeTransport = FakeTransport()
        let outcome: DiscoverOutcome<DiscoverRecord> = await provider(fake).record(id: "ab012/../altro?x=1")
        XCTAssertEqual(outcome, .notFound)
        let requests: Int = await fake.requestCount()
        XCTAssertEqual(requests, 0)
    }

    // MARK: Search

    func testASearchSendsOnlyTheWords() async throws {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("advancedsearch", [answer([doc("a"), doc("b", creator: "[\"Banda\",\"Due\"]")], total: 120)])
        let outcome: DiscoverOutcome<DiscoverResults> = await provider(fake).search(
            text: "  Porto NOT (caffè) \"*:*\" ", genre: .hipHop)
        guard case .found(let results) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(results.records.map(\.artist), ["Banda Uno", "Banda, Due"])
        XCTAssertEqual(results.nextPage, 2)
        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 1)
        let query: String = try XCTUnwrap(TestSupport.queryValue("q", in: urls[0]))
        XCTAssertTrue(query.contains("collection:netlabels AND licenseurl:*creativecommons.org*"), query)
        XCTAssertTrue(query.contains("subject:(\"hip hop\" OR \"hip-hop\" OR \"hiphop\" OR \"rap\")"), query)
        XCTAssertTrue(
            query.hasSuffix(
                " AND (title:(porto) OR creator:(porto) OR subject:(porto))"
                    + " AND (title:(not) OR creator:(not) OR subject:(not))"
                    + " AND (title:(caffè) OR creator:(caffè) OR subject:(caffè))"), query)
        XCTAssertNil(TestSupport.queryValue("sort[]", in: urls[0]), "the best matches first")
        XCTAssertFalse(urls[0].contains("downloads"))
    }

    func testTheWordsOfASearch() {
        XCTAssertEqual(
            DiscoverProvider.searchWords("L\u{2019}Amore don't 'Rock'n'roll' ''"), ["l'amore", "don't", "rock'n'roll"])
        XCTAssertEqual(DiscoverProvider.searchWords("AC/DC hip-hop NOT(a:b)"), ["ac", "dc", "hip", "hop", "not", "a", "b"])
        // Decomposed on the way in, whole on the way out.
        XCTAssertEqual(
            DiscoverProvider.searchWords("\u{43D}\u{43E}\u{432}\u{44B}\u{438}\u{306} \u{30C8}\u{3099}\u{30E9}\u{30E0}"),
            ["\u{43D}\u{43E}\u{432}\u{44B}\u{439}", "\u{30C9}\u{30E9}\u{30E0}"])
        XCTAssertFalse(DiscoverProvider.baseQuery.contains("\"MP3\""), "it would match the 64 kbps previews")
    }

    func testTheLastPageOfASearch() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("page=3", [answer([doc("a")], total: 120)])
        await fake.stub("page=200", [answer([doc("a")], total: 60_000)])
        await fake.stub("page=1", [answer([], total: 0)])
        let discover: DiscoverProvider = provider(fake)
        guard case .found(let last) = await discover.search(text: "porto", page: 3),
              case .found(let deepest) = await discover.search(text: "porto", page: 200) else { return XCTFail("no page") }
        XCTAssertNil(last.nextPage)
        XCTAssertNil(deepest.nextPage, "the site answers nothing past 10,000")
        let sent: Int = await fake.requestCount()
        let beyond: DiscoverOutcome<DiscoverResults> = await discover.search(text: "porto", page: 201)
        XCTAssertEqual(beyond, .notFound)
        let blank: DiscoverOutcome<DiscoverResults> = await discover.search(text: " ?! ")
        XCTAssertEqual(blank, .notFound)
        let after: Int = await fake.requestCount()
        XCTAssertEqual(after, sent, "neither asks anything")
        let nothing: DiscoverOutcome<DiscoverResults> = await discover.search(text: "porto")
        XCTAssertEqual(nothing, .notFound)
    }

    func testAGenreNeedsNoWords() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("experimental", [answer([doc("a")], total: 1)])
        guard case .found(let page) = await provider(fake).search(text: "", genre: .experimental) else {
            return XCTFail("nothing found")
        }
        XCTAssertEqual(page.records.map { (record: DiscoverSummary) -> String in record.id }, ["a"])
    }

    // MARK: Draw

    func testADrawAsksTheSizeOnceThenOnePage() async throws {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("rows=0", [answer([], total: 1_352)])
        await fake.stub("rows=50", [answer([doc("a"), doc("b", creator: "\"Banda Due\"")], total: 1_352)])
        let discover: DiscoverProvider = provider(fake, cache: MemoryCache())
        for seed: UInt64 in [1, 2] {
            let outcome: DiscoverOutcome<[DiscoverSummary]> = await discover.draw(
                genre: .jazz, limit: 1, seen: ["a"], currentYear: 2026, generator: Seeded(state: seed))
            guard case .found(let drawn) = outcome else { return XCTFail("\(outcome)") }
            XCTAssertEqual(drawn.map(\.id), ["b"], "not one already seen")
        }
        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 3)
        XCTAssertEqual(TestSupport.queryValue("sort[]", in: urls[1]), "publicdate asc")
        let page: Int = try XCTUnwrap(TestSupport.queryValue("page", in: urls[1]).flatMap(Int.init))
        XCTAssertTrue((1...28).contains(page))
        XCTAssertFalse(urls.contains { (url: String) -> Bool in url.contains("downloads") })
    }

    /// On 1 January the new year is empty: that must not last.
    func testAZeroAndTheSizeOfTheCurrentYearAreNotKept() async {
        for (year, total): (Int, Int) in [(2003, 0), (2003, 700)] {
            let fake: FakeTransport = FakeTransport()
            await fake.stub("rows=0", [answer([], total: total)])
            await fake.stub("rows=50", [answer([doc("a")], total: total)])
            let cache: MemoryCache = MemoryCache()
            _ = await provider(fake, cache: cache).draw(genre: nil, limit: 1, currentYear: year)
            let kept: Int = await cache.entries.count
            XCTAssertEqual(kept, 0)
        }
        let fake: FakeTransport = FakeTransport()
        await fake.stub("rows=0", [answer([], total: 0)])
        let cache: MemoryCache = MemoryCache()
        let outcome: DiscoverOutcome<[DiscoverSummary]> = await provider(fake, cache: cache).draw(
            genre: .jazz, limit: 1, currentYear: 2026)
        XCTAssertEqual(outcome, .notFound)
        let kept: Int = await cache.entries.count
        XCTAssertEqual(kept, 0)
    }

    func testADrawWithoutAGenreTakesOneYear() async throws {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("rows=0", [answer([], total: 700)])
        await fake.stub("rows=50", [answer([doc("a")], total: 700)])
        let outcome: DiscoverOutcome<[DiscoverSummary]> = await provider(fake).draw(
            genre: nil, limit: 1, currentYear: 2003, generator: Seeded(state: 3))
        guard case .found(let drawn) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(drawn.count, 1)
        for url: String in await fake.urls() {
            let query: String = try XCTUnwrap(TestSupport.queryValue("q", in: url))
            XCTAssertTrue(query.hasSuffix(" AND publicdate:[2003-01-01 TO 2003-12-31]"), query)
        }
    }

    func testADrawWithNothingNewGivesUpAfterThreePages() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("rows=0", [answer([], total: 60)])
        await fake.stub("rows=50", [answer([doc("a"), doc("podcast", title: "Porto Podcast 3")], total: 60)])
        let outcome: DiscoverOutcome<[DiscoverSummary]> = await provider(fake, cache: MemoryCache()).draw(
            genre: .folk, limit: 1, seen: ["a"], currentYear: 2026)
        XCTAssertEqual(outcome, .notFound)
        let requests: Int = await fake.requestCount()
        XCTAssertEqual(requests, 4)
    }

    /// The site reports its errors with status 200.
    func testAnErrorOfTheSiteIsNotAnEmptyShelf() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("advancedsearch", [.json("{\"error\":\"[UNSUPPORTED_SORT] Cannot sort\"}")])
        let outcome: DiscoverOutcome<[DiscoverSummary]> = await provider(fake).draw(
            genre: .jazz, limit: 1, currentYear: 2026)
        XCTAssertEqual(outcome, .retryLater)
    }

    // MARK: Addresses

    func testAddresses() {
        XCTAssertEqual(
            DiscoverProvider.fileURL(id: "ab012", fileName: "CD1/01 Più Sale & Pepe #1?.mp3")?.absoluteString,
            "https://archive.org/download/ab012/CD1/01%20Pi%C3%B9%20Sale%20%26%20Pepe%20%231%3F.mp3")
        XCTAssertNil(DiscoverProvider.fileURL(id: "ab012", fileName: "../altro/1.mp3"))
        XCTAssertNil(DiscoverProvider.fileURL(id: "ab012", fileName: ""))
        XCTAssertNil(DiscoverProvider.fileURL(id: "ab 012", fileName: "1.mp3"))
        XCTAssertEqual(DiscoverProvider.pageURL(id: "ab012")?.absoluteString, "https://archive.org/details/ab012")
        XCTAssertEqual(DiscoverProvider.thumbnailURL(id: "ab012")?.absoluteString, "https://archive.org/services/img/ab012")
        XCTAssertNil(DiscoverProvider.pageURL(id: "?q=1"))
    }
}
