import Foundation
import XCTest
@testable import SonanceServices

/// Artist photos on synthetic answers (invented names only).
final class ArtistImageProviderTests: XCTestCase {
    private let artistID: String = "c0000000-0000-4000-8000-000000000001"
    private let otherID: String = "c0000000-0000-4000-8000-000000000002"
    private let recording: String = "a0000000-0000-4000-8000-000000000001"
    private let group: String = "b0000000-0000-4000-8000-000000000001"

    private func provider(_ fake: FakeTransport) -> ArtistImageProvider {
        return ArtistImageProvider(
            queue: ProviderQueue(version: "1.0", transport: fake, clock: TestClock(), policy: TestSupport.unspaced))
    }

    private func artists(_ entries: String) -> FakeReply {
        return .json("{\"artist-count\": 1, \"artists\": [\(entries)]}")
    }

    private func entry(_ id: String, _ name: String, aliases: String = "", item: String? = "Q42") -> String {
        let relations: String = item.map { (item: String) -> String in
            """
            {"type": "official homepage", "url": {"resource": "https://example.org/Q9"}},
            {"type": "wikidata", "ended": false, "url": {"resource": "https://www.wikidata.org/wiki/\(item)"}}
            """
        } ?? ""
        return "{\"id\": \"\(id)\", \"name\": \"\(name)\", \"aliases\": [\(aliases)], \"relations\": [\(relations)]}"
    }

    private let claims: String = """
        {"claims": {"P18": [
          {"rank": "deprecated", "mainsnak": {"datavalue": {"value": "Vecchia.jpg"}}},
          {"rank": "normal", "mainsnak": {"datavalue": {"value": "Banda & co + 1.jpg"}}}]}}
        """

    private let info: String = """
        {"query": {"pages": [{"title": "File:x", "imageinfo": [{
          "thumburl": "https://thumb.wikimedia.org/a/960px-x.jpg?utm_source=y", "mime": "image/jpeg",
          "descriptionurl": "https://commons.wikimedia.org/wiki/File:x.jpg",
          "extmetadata": {
            "Artist": {"value": "<a href=\\"https://example.org\\">Ada&nbsp;Ruggine</a>\\n &amp; figli"},
            "LicenseShortName": {"value": "CC BY-SA 4.0"}}}]}]}}
        """

    private func stubImage(_ fake: FakeTransport) async {
        await fake.stub("wikidata.org", [.json(claims)])
        await fake.stub("commons.wikimedia.org", [.json(info)])
        await fake.stub("thumb.wikimedia.org", [.status(200, headers: [:], body: "bytes")])
    }

    func testAPhotoWithItsAuthorAndLicence() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/ws/2/artist?", [artists(entry(artistID, "Bandà Uno") + "," + entry(otherID, "Neon Corsari"))])
        await stubImage(fake)
        let outcome: ArtistImageOutcome = await provider(fake).lookup(
            name: "banda uno", recordings: [recording], releaseGroups: [group], priority: .visible)
        XCTAssertEqual(
            outcome,
            .found(
                ArtistImage(
                    artistID: artistID, data: Data("bytes".utf8), author: "Ada Ruggine & figli", license: "CC BY-SA 4.0",
                    pageURL: "https://commons.wikimedia.org/wiki/File:x.jpg")))
        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 4)
        XCTAssertEqual(TestSupport.queryValue("recording", in: urls[0]), recording)
        XCTAssertEqual(TestSupport.queryValue("entity", in: urls[1]), "Q42")
        XCTAssertEqual(TestSupport.queryValue("titles", in: urls[2]), "File:Banda & co + 1.jpg")
        XCTAssertTrue(urls[3].hasPrefix("https://thumb.wikimedia.org/a/960px-x.jpg"))
    }

    func testTheNextEvidenceIsTriedWhenTheFirstNamesSomebodyElse() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("recording=", [artists(entry(otherID, "Neon Corsari"))])
        await fake.stub("release-group=", [artists(entry(artistID, "Gruppo", aliases: "{\"name\": \"Banda Uno\"}"))])
        await stubImage(fake)
        let outcome: ArtistImageOutcome = await provider(fake).lookup(
            name: "Banda Uno", recordings: [recording, "not an id"], releaseGroups: [group], priority: .visible)
        guard case .found(let image) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(image.artistID, artistID, "found by its alias")
    }

    func testNobodyWithThatNameAsksNothingMore() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/ws/2/artist?", [artists(entry(otherID, "Neon Corsari"))])
        let outcome: ArtistImageOutcome = await provider(fake).lookup(
            name: "Banda Uno", recordings: [recording], releaseGroups: [], priority: .visible)
        XCTAssertEqual(outcome, .unidentified)
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 1)
        let none: ArtistImageOutcome = await provider(fake).lookup(
            name: "Banda Uno", recordings: [], releaseGroups: [], priority: .visible)
        XCTAssertEqual(none, .unidentified)
    }

    func testTwoNamesakesOrVariousArtistsAreNobody() throws {
        let two: [MBArtistEntry] = try XCTUnwrap(
            ArtistImageProvider.artists(
                decoding: Data("{\"artists\": [\(entry(artistID, "Uno")), \(entry(otherID, "UNO"))]}".utf8)))
        XCTAssertNil(ArtistImageProvider.artist(named: "Uno", among: two))
        let various: [MBArtistEntry] = try XCTUnwrap(
            ArtistImageProvider.artists(
                decoding: Data("{\"artists\": [\(entry(ArtistImageProvider.variousArtists, "Various Artists"))]}".utf8)))
        XCTAssertNil(ArtistImageProvider.artist(named: "Various Artists", among: various))
        XCTAssertNil(ArtistImageProvider.artist(named: "  ", among: two))
    }

    func testAKnownArtistWithoutAPhoto() async {
        for (item, answer) in [(nil, ""), ("Q42", "{\"claims\": {}}"), ("Q42", "{\"claims\": []}"),
            ("Q42", "{\"error\": {\"code\": \"no-such-entity\"}}"),
        ] as [(String?, String)] {
            let fake: FakeTransport = FakeTransport()
            await fake.stub("/ws/2/artist?", [artists(entry(artistID, "Banda Uno", item: item))])
            await fake.stub("wikidata.org", [.json(answer)])
            let outcome: ArtistImageOutcome = await provider(fake).lookup(
                name: "Banda Uno", recordings: [recording], releaseGroups: [], priority: .visible)
            XCTAssertEqual(outcome, .noImage(artistID: artistID), answer)
        }
    }

    func testABusySourceOrAnOddAnswerIsNotAMiss() async {
        for (broken, reply) in [
            ("/ws/2/artist?", FakeReply.failure(.offline)), ("wikidata.org", .json("{\"error\": {\"code\": \"maxlag\"}}")),
            ("commons.wikimedia.org", .code(503)), ("thumb.wikimedia.org", .code(503)),
        ] {
            let fake: FakeTransport = FakeTransport()
            await fake.stub(broken, [reply])
            await fake.stub("/ws/2/artist?", [artists(entry(artistID, "Banda Uno"))])
            await stubImage(fake)
            let outcome: ArtistImageOutcome = await provider(fake).lookup(
                name: "Banda Uno", recordings: [recording], releaseGroups: [], priority: .visible)
            XCTAssertEqual(outcome, .retryLater, broken)
        }
    }

    func testAnEmptyPictureIsAMiss() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("thumb.wikimedia.org", [.status(200, headers: [:], body: "")])
        await fake.stub("/ws/2/artist?", [artists(entry(artistID, "Banda Uno"))])
        await stubImage(fake)
        let outcome: ArtistImageOutcome = await provider(fake).lookup(
            name: "Banda Uno", recordings: [recording], releaseGroups: [], priority: .visible)
        XCTAssertEqual(outcome, .noImage(artistID: artistID))
    }

    func testTheSameArtistAsksNothingMoreAndAnotherOneDoes() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/ws/2/artist?", [artists(entry(artistID, "Banda Uno"))])
        await stubImage(fake)
        let same: ArtistImageOutcome = await provider(fake).lookup(
            name: "Banda Uno", recordings: [recording], releaseGroups: [], known: artistID, priority: .visible)
        XCTAssertEqual(same, .same)
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 1)
        let other: ArtistImageOutcome = await provider(fake).lookup(
            name: "Banda Uno", recordings: [recording], releaseGroups: [], known: otherID, priority: .visible)
        guard case .found = other else { return XCTFail("\(other)") }
    }

    func testOnlyPicturesOfWikimediaAreTaken() throws {
        func image(_ thumb: String, _ mime: String, meta: String = "[]") throws -> ArtistImageProvider.CommonsImage? {
            let body: String = "{\"query\": {\"pages\": [{\"imageinfo\": [{\"thumburl\": \"\(thumb)\", \"mime\": \"\(mime)\", "
                + "\"descriptionurl\": \"https://commons.wikimedia.org/wiki/File:x\", \"extmetadata\": \(meta)}]}]}}"
            return ArtistImageProvider.commonsImage(
                try XCTUnwrap(ArtistImageProvider.commonsPage(decoding: Data(body.utf8))))
        }
        let plain: ArtistImageProvider.CommonsImage? = try image("https://thumb.wikimedia.org/x.jpg", "image/png")
        XCTAssertNotNil(plain, "no metadata is not a reason to lose the photo")
        XCTAssertNil(plain?.author)
        let numbers: ArtistImageProvider.CommonsImage? = try image(
            "https://upload.wikimedia.org/x.jpg", "image/png",
            meta: "{\"Artist\": {\"value\": 12}, \"Attribution\": {\"value\": \"Ada\"}}")
        XCTAssertEqual(numbers?.author, "Ada")
        XCTAssertNil(try image("https://example.org/x.jpg", "image/jpeg"))
        XCTAssertNil(try image("http://thumb.wikimedia.org/x.jpg", "image/jpeg"))
        XCTAssertNil(try image("https://thumb.wikimedia.org/x.jpg", "video/webm"))
    }

    func testPlainTextAndItems() {
        XCTAssertEqual(ArtistImageProvider.plainText("<b>A</b>&amp;lt;<br>B &lt;3"), "A &lt; B <3")
        XCTAssertNil(ArtistImageProvider.plainText("<span> </span>"))
        XCTAssertEqual(ArtistImageProvider.plainText(String(repeating: "x", count: 500))?.count, 120)
        XCTAssertEqual(ArtistImageProvider.wikidataItem("https://www.wikidata.org/wiki/Q15"), "Q15")
        for bad: String? in [nil, "", "https://www.wikidata.org/wiki/Q", "https://x/Q1&y=2", "https://x/P18"] {
            XCTAssertNil(ArtistImageProvider.wikidataItem(bad))
        }
    }
}
