import Foundation
import XCTest
import SonanceCore
@testable import SonanceServices

/// Album tracklists on synthetic MusicBrainz answers (invented names only).
final class AlbumCatalogProviderTests: XCTestCase {
    private let group: String = "b0000000-0000-4000-8000-000000000001"
    private let otherGroup: String = "b0000000-0000-4000-8000-000000000002"

    private func provider(_ fake: FakeTransport) -> AlbumCatalogProvider {
        return AlbumCatalogProvider(
            queue: ProviderQueue(version: "1.0", transport: fake, clock: TestClock(), policy: TestSupport.unspaced))
    }

    private func owned(_ title: String) -> [OwnedTrack] {
        return [OwnedTrack(id: 1, title: title)]
    }

    private let editionsBody: String = """
        {"release-count": 3, "releases": [
          {"id": "deluxe", "date": "2010", "media": [
            {"format": "CD", "tracks": [
              {"position": 1, "title": "Lanterna", "length": 200000, "recording": {"id": "a1b2c3d4-0001-4000-8000-000000000001"}},
              {"position": 2, "title": "Scogliera", "length": null, "recording": {"length": 181000, "title": "x"}}]},
            {"format": "DVD-Video", "tracks": [{"position": 1, "title": "Lanterna (dal vivo)", "recording": {"video": true}}]},
            {"format": "CD", "tracks": [
              {"position": 1, "title": "Ruggine", "artist-credit": [
                {"name": "Banda Uno", "joinphrase": " & "}, {"name": "Neon Corsari", "joinphrase": ""}], "recording": {}}]}]},
          {"id": "plain", "date": "1999-03-01", "media": [
            {"format": "12\\" Vinyl", "tracks": [
              {"position": 1, "title": "Lanterna", "recording": {}}, {"position": 2, "title": "Scogliera", "recording": {}}]}]},
          {"id": "video", "date": "1990", "media": [{"format": "VHS", "tracks": [{"position": 1, "title": "Lanterna"}]}]},
          {"id": "bare"}
        ]}
        """

    func testKnownGroupTakesOneRequestAndTheClosestEdition() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/ws/2/release?", [.json(editionsBody)])
        let outcome: AlbumLookupOutcome = await provider(fake).lookup(
            releaseGroupID: group, title: "Porto", artist: nil, owned: owned("Lanterna"), priority: .visible)
        guard case .found(let id, let edition) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(id, group)
        XCTAssertEqual(edition.releaseID, "plain", "the shortest edition that holds the owned track")
        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 1)
        XCTAssertEqual(TestSupport.queryValue("release-group", in: urls[0]), group)
        XCTAssertEqual(TestSupport.queryValue("inc", in: urls[0]), "recordings+media+artist-credits")
        XCTAssertEqual(TestSupport.queryValue("status", in: urls[0]), "official")
    }

    func testEditionDecodingLeavesVideoOutAndRenumbersDiscs() throws {
        let editions: [CatalogEdition] = try XCTUnwrap(AlbumCatalogProvider.editions(decoding: Data(editionsBody.utf8)))
        XCTAssertEqual(editions.map { (edition: CatalogEdition) -> String in edition.releaseID }, ["deluxe", "plain"])
        let tracks: [CatalogTrack] = editions[0].tracks
        XCTAssertEqual(tracks.map { (track: CatalogTrack) -> Int in track.disc }, [1, 1, 2])
        XCTAssertEqual(tracks[0].recordingID, "a1b2c3d4-0001-4000-8000-000000000001")
        XCTAssertEqual(tracks[1].lengthMs, 181_000, "the recording's length when the track has none")
        XCTAssertEqual(tracks[1].title, "Scogliera")
        XCTAssertEqual(tracks[2].artist, "Banda Uno & Neon Corsari")
        XCTAssertNil(tracks[2].lengthMs)
        XCTAssertNil(AlbumCatalogProvider.editions(decoding: Data("<html>".utf8)))
    }

    func testNoEditionWithAnOwnedTrackIsNotFound() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/ws/2/release?", [.json(editionsBody)])
        let outcome: AlbumLookupOutcome = await provider(fake).lookup(
            releaseGroupID: group, title: "Porto", artist: nil, owned: owned("Altra cosa"), priority: .visible)
        XCTAssertEqual(outcome, .notFound)
    }

    func testUnknownGroupIsSearchedByNameAndTheAlbumComesBeforeTheSingle() async {
        let fake: FakeTransport = FakeTransport()
        await fake.stub("/ws/2/release-group?", [.json("""
            {"release-groups": [
              {"id": "\(otherGroup)", "title": "Porto", "primary-type": "Single", "artist-credit": [{"name": "Banda Uno"}]},
              {"id": "\(group)", "title": "PORTO", "primary-type": "Album", "artist-credit": [{"name": "Banda Uno"}]},
              {"id": "b0000000-0000-4000-8000-000000000003", "title": "Porto vecchio", "primary-type": "Album",
               "artist-credit": [{"name": "Banda Uno"}]},
              {"id": "b0000000-0000-4000-8000-000000000004", "title": "Porto", "primary-type": "Album",
               "artist-credit": [{"name": "Banda Due"}]}
            ]}
            """)])
        await fake.stub("release-group=\(group)", [.json(editionsBody)])
        let outcome: AlbumLookupOutcome = await provider(fake).lookup(
            releaseGroupID: nil, title: "Porto", artist: "Banda Uno", owned: owned("Scogliera"), priority: .visible)
        guard case .found(let id, _) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(id, group)
        let urls: [String] = await fake.urls()
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(TestSupport.queryValue("query", in: urls[0]), "releasegroup:(porto) AND artist:(banda uno)")
    }

    func testAmongSelfTitledAlbumsTheOneWithMostOwnedTracksWins() async {
        let fake: FakeTransport = FakeTransport()
        func edition(_ id: String, _ titles: [String]) -> String {
            let tracks: [String] = titles.enumerated().map { (index: Int, title: String) -> String in
                "{\"position\": \(index + 1), \"title\": \"\(title)\", \"length\": 200000, \"recording\": {}}"
            }
            return "{\"releases\": [{\"id\": \"\(id)\", \"media\": [{\"tracks\": [" + tracks.joined(separator: ",")
                + "]}]}]}"
        }
        await fake.stub("/ws/2/release-group?", [.json("""
            {"release-groups": [
              {"id": "\(group)", "title": "Banda Uno", "primary-type": "Album", "artist-credit": [{"name": "Banda Uno"}]},
              {"id": "\(otherGroup)", "title": "Banda Uno", "primary-type": "Album", "artist-credit": [{"name": "Banda Uno"}]}
            ]}
            """)])
        await fake.stub("release-group=\(group)", [.json(edition("first", ["Alba", "Brina"]))])
        await fake.stub("release-group=\(otherGroup)", [.json(edition("second", ["Corda", "Duna", "Eco"]))])
        // Same position and length as "Alba" on the first album: chance, not proof.
        let mine: [OwnedTrack] = [OwnedTrack(id: 1, title: "Corda", durationMs: 201_000, number: 1)]
        let outcome: AlbumLookupOutcome = await provider(fake).lookup(
            releaseGroupID: nil, title: "Banda Uno", artist: "Banda Uno", owned: mine, priority: .visible)
        guard case .found(let id, let edition) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(id, otherGroup)
        XCTAssertEqual(edition.releaseID, "second")
    }

    func testNothingIsAskedWithoutOwnedTracksOrArtist() async {
        let fake: FakeTransport = FakeTransport()
        let none: AlbumLookupOutcome = await provider(fake).lookup(
            releaseGroupID: group, title: "Porto", artist: "Banda Uno", owned: [], priority: .visible)
        let nameless: AlbumLookupOutcome = await provider(fake).lookup(
            releaseGroupID: "not an id", title: "Porto", artist: nil, owned: owned("Lanterna"), priority: .visible)
        XCTAssertEqual(none, .notFound)
        XCTAssertEqual(nameless, .notFound)
        let count: Int = await fake.requestCount()
        XCTAssertEqual(count, 0)
    }

    func testBusyOfflineAndOddAnswersAreNotRemembered() async {
        for reply: FakeReply in [.code(503), .failure(.offline), .json("<html>"), .code(400)] {
            let fake: FakeTransport = FakeTransport()
            await fake.stub("/ws/2/release?", [reply])
            let outcome: AlbumLookupOutcome = await provider(fake).lookup(
                releaseGroupID: group, title: "Porto", artist: nil, owned: owned("Lanterna"), priority: .visible)
            XCTAssertEqual(outcome, .retryLater)
        }
        let gone: AlbumLookupOutcome = await provider(FakeTransport()).lookup(
            releaseGroupID: group, title: "Porto", artist: nil, owned: owned("Lanterna"), priority: .visible)
        XCTAssertEqual(gone, .notFound, "404: the group was merged or deleted")
    }
}
