import XCTest
import SonanceCore
import SonanceData

/// The credits with producers (ADR 0066). Every name is invented.
final class CreditTests: XCTestCase {
    private func credit(_ name: String, _ role: ArtistRole = .primary) -> ArtistCredit {
        return ArtistCredit(name: name, role: role)
    }

    private func add(_ store: LibraryStore, _ hash: String, title: String, _ artists: [ArtistCredit]) async throws -> TrackRecord {
        return try await store.insertTrack(
            NewTrack(
                contentHash: hash, fileExtension: "m4a", byteSize: 10, title: title, artists: artists,
                album: AlbumRef(title: "Porto"), recognition: .tagged))
    }

    // MARK: - CreditLine

    func testTheLineOfTheArtists() {
        XCTAssertEqual(CreditLine.artists([credit("Orsa")]), "Orsa")
        XCTAssertEqual(CreditLine.artists([credit("Orsa"), credit("Faro")]), "Orsa, Faro")
        XCTAssertEqual(
            CreditLine.artists([
                credit("Orsa"), credit("Vela", .featured), credit("Zeno", .producer), credit("Faro"), credit("Molo", .featured),
            ]),
            "Orsa, Faro feat. Vela, Molo")
        XCTAssertEqual(CreditLine.artists([credit("Vela", .featured)]), "Vela", "nobody they are the guest of")
        XCTAssertNil(CreditLine.artists([credit("Zeno", .producer), credit(" ")]))
        XCTAssertNil(CreditLine.artists([]))
    }

    func testTheProducersInOrder() {
        XCTAssertEqual(
            CreditLine.producers([credit("Orsa"), credit("Zeno", .producer), credit("Faro"), credit("Orsa", .producer)]),
            ["Zeno", "Orsa"])
        XCTAssertEqual(CreditLine.producers([credit("Orsa")]), [])
    }

    // MARK: - Store

    func testAnArtistWhoIsAlsoTheProducerCountsOnce() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(
            store, "a", title: "Brano", [credit("Orsa"), credit("Orsa", .producer), credit("orsa", .producer), credit("ORSA")])
        XCTAssertEqual(
            track.artists.map { (artist: TrackArtist) -> ArtistRole in artist.role }, [.primary, .producer])
        let artists: [ArtistRecord] = try await store.artists()
        XCTAssertEqual(artists.map { (artist: ArtistRecord) -> Int in artist.trackCount }, [1])
        let id: Int64 = try XCTUnwrap(artists.first).id
        let list: [TrackRecord] = try await store.tracks(artistID: id, limit: 10)
        XCTAssertEqual(list, [track])
        let albums: [AlbumRecord] = try await store.albums(artistID: id)
        XCTAssertEqual(albums.count, 1)
        let found: [TrackRecord] = try await store.search("orsa", limit: 10)
        XCTAssertEqual(found.count, 1)
        _ = try await store.deleteTrack(id: track.id)
        let left: [ArtistRecord] = try await store.artists()
        XCTAssertTrue(left.isEmpty)
    }

    func testAProducerHasAPageAndIsFoundButIsNotTheMainArtist() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(store, "a", title: "Brano", [credit("Orsa"), credit("Zeno", .producer)])
        XCTAssertEqual(track.artistKey, "orsa")
        let album: AlbumRecord? = try await store.album(id: try XCTUnwrap(track.albumID))
        XCTAssertEqual(album?.albumArtistName, "Orsa")
        let artists: [ArtistRecord] = try await store.searchArtists("zeno", limit: 5)
        let zeno: ArtistRecord = try XCTUnwrap(artists.first)
        XCTAssertEqual(zeno.trackCount, 1)
        let list: [TrackRecord] = try await store.tracks(artistID: zeno.id, limit: 10)
        XCTAssertEqual(list, [track])
        let found: [TrackRecord] = try await store.search("zeno", limit: 10)
        XCTAssertEqual(found, [track])
    }

    /// Position 0 is the main artist everywhere (sort key, album artist): a producer or a guest never stays there alone.
    func testTheFirstCreditIsAlwaysPrimary() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        for (number, role): (Int, ArtistRole) in [(1, .producer), (2, .featured)] {
            let track: TrackRecord = try await add(
                store, "h\(number)", title: "Brano \(number)", [credit(" "), credit("Orsa", role), credit("Faro")])
            XCTAssertEqual(track.artists.map { (artist: TrackArtist) -> ArtistRole in artist.role }, [.primary, .primary])
            XCTAssertEqual(track.artistKey, "orsa")
        }
    }

    func testAnEnrichmentKeepsTheProducer() async throws {
        let store: LibraryStore = try LibraryStore.inMemory()
        let track: TrackRecord = try await add(
            store, "a", title: "Brano", [credit("Orsa"), credit("Vela", .featured), credit("Orsa", .producer)])
        let waiting: [EnrichmentWorkItem] = try await store.pendingEnrichment(now: 10, limit: 5)
        XCTAssertEqual(waiting.map { (item: EnrichmentWorkItem) -> String in item.artist }, ["Orsa"])
        let done: TrackRecord? = try await store.applyEnrichment(trackID: track.id, fill: EnrichmentFill(year: 2004))
        XCTAssertEqual(done?.artists, track.artists)
        XCTAssertEqual(done?.year, 2004)
    }
}
