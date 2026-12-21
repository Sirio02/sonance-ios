import XCTest
import SonanceCore

/// Edition choice and matching of an album page (slice 6.1). Every title is invented.
final class AlbumTracklistTests: XCTestCase {
    private func song(_ number: Int, _ title: String, _ seconds: Int? = nil, id: String? = nil, disc: Int = 1) -> CatalogTrack {
        return CatalogTrack(
            disc: disc, number: number, title: title, lengthMs: seconds.map { (s: Int) -> Int in s * 1000 }, recordingID: id)
    }

    private func own(
        _ id: Int64, _ title: String, _ seconds: Int? = nil, version: String? = nil, disc: Int? = nil, number: Int? = nil,
        recording: String? = nil
    ) -> OwnedTrack {
        return OwnedTrack(
            id: id, title: title, version: version, durationMs: seconds.map { (s: Int) -> Int in s * 1000 }, disc: disc,
            number: number, recordingID: recording)
    }

    func testCountsOwnedAndMissing() {
        let catalog: [CatalogTrack] = [song(1, "Lanterna", 200), song(2, "Scogliera", 180), song(3, "Ruggine", 240)]
        let match: AlbumTracklistMatch = AlbumTracklist.match(
            owned: [own(7, "ruggine", 241), own(8, "Lanterna")], catalog: catalog)
        XCTAssertEqual(match.ownedIDs, [8, nil, 7])
        XCTAssertEqual(match.ownedCount, 2)
        XCTAssertEqual(match.extraIDs, [])
    }

    func testRecordingIDWinsOverTheTitle() {
        let catalog: [CatalogTrack] = [song(1, "Lanterna", 200, id: "a"), song(2, "Lanterna (ripresa)", 90, id: "b")]
        let match: AlbumTracklistMatch = AlbumTracklist.match(
            owned: [own(1, "Lanterna", 200, recording: "b")], catalog: catalog)
        XCTAssertEqual(match.ownedIDs, [nil, 1])
    }

    func testVersionsAreDifferentTracks() {
        let catalog: [CatalogTrack] = [song(1, "Lanterna", 200), song(2, "Lanterna (Live)", 260)]
        let live: AlbumTracklistMatch = AlbumTracklist.match(owned: [own(1, "Lanterna", 260, version: "Live")], catalog: catalog)
        XCTAssertEqual(live.ownedIDs, [nil, 1])
        let studio: AlbumTracklistMatch = AlbumTracklist.match(owned: [own(1, "Lanterna", 200)], catalog: catalog)
        XCTAssertEqual(studio.ownedIDs, [1, nil])
        // Same title, far too long: not this recording.
        let other: AlbumTracklistMatch = AlbumTracklist.match(owned: [own(1, "Lanterna", 400)], catalog: catalog)
        XCTAssertEqual(other.ownedCount, 0)
        XCTAssertEqual(other.extraIDs, [1])
    }

    func testBracketsAreIgnoredOnlyWithACloseLength() {
        let catalog: [CatalogTrack] = [song(1, "Lanterna (dedicata al faro)", 200)]
        XCTAssertEqual(AlbumTracklist.match(owned: [own(1, "Lanterna", 202)], catalog: catalog).ownedIDs, [1])
        XCTAssertEqual(AlbumTracklist.match(owned: [own(1, "Lanterna", 210)], catalog: catalog).ownedIDs, [nil])
        XCTAssertEqual(AlbumTracklist.match(owned: [own(1, "Lanterna")], catalog: catalog).ownedIDs, [nil])
        // A live album that does not repeat "live" in its titles.
        let liveAlbum: [CatalogTrack] = [song(1, "Lanterna", 200)]
        XCTAssertEqual(
            AlbumTracklist.match(owned: [own(1, "Lanterna", 201, version: "Live")], catalog: liveAlbum).ownedIDs, [1])
    }

    func testGuestsInTheTitleDoNotMatter() {
        let catalog: [CatalogTrack] = [song(1, "Lanterna (feat. Neon Corsari)", 200)]
        XCTAssertEqual(AlbumTracklist.match(owned: [own(1, "Lanterna", 205)], catalog: catalog).ownedIDs, [1])
    }

    func testPositionDecidesBetweenEqualTitlesAndSavesAnotherSpelling() {
        let twice: [CatalogTrack] = [song(1, "Intermezzo", 60), song(1, "Intermezzo", 60, disc: 2)]
        XCTAssertEqual(
            AlbumTracklist.match(owned: [own(1, "Intermezzo", 60, disc: 2, number: 1)], catalog: twice).ownedIDs, [nil, 1])
        let spelled: [CatalogTrack] = [song(4, "Seaside Cliff", 180)]
        XCTAssertEqual(AlbumTracklist.match(owned: [own(1, "Scogliera", 181, number: 4)], catalog: spelled).ownedIDs, [1])
        XCTAssertEqual(AlbumTracklist.match(owned: [own(1, "Scogliera", 190, number: 4)], catalog: spelled).ownedIDs, [nil])
        XCTAssertEqual(AlbumTracklist.match(owned: [own(1, "Scogliera", number: 4)], catalog: spelled).ownedIDs, [nil])
    }

    func testTwoFilesOfOneTrackCountOnce() {
        let match: AlbumTracklistMatch = AlbumTracklist.match(
            owned: [own(1, "Lanterna", 200), own(2, "Lanterna", 200)], catalog: [song(1, "Lanterna", 200)])
        XCTAssertEqual(match.ownedCount, 1)
        XCTAssertEqual(match.extraIDs, [2])
    }

    func testTitlesWithoutLettersNeverMatchEachOther() {
        XCTAssertEqual(AlbumTracklist.match(owned: [own(1, "???")], catalog: [song(1, "...")]).ownedCount, 0)
    }

    // MARK: - Edition

    private func edition(_ id: String, _ date: String?, _ titles: [String]) -> CatalogEdition {
        var tracks: [CatalogTrack] = []
        for (index, title) in titles.enumerated() { tracks.append(song(index + 1, title)) }
        return CatalogEdition(releaseID: id, date: date, tracks: tracks)
    }

    func testEditionWithMostOwnedTracksThenShortestThenOldest() {
        let plain: CatalogEdition = edition("p", "1999", ["A1", "B1"])
        let older: CatalogEdition = edition("o", "1975-11-21", ["A1", "B1"])
        let undated: CatalogEdition = edition("n", nil, ["A1", "B1"])
        let deluxe: CatalogEdition = edition("d", "1970", ["A1", "B1", "C1"])
        let all: [CatalogEdition] = [plain, deluxe, undated, older]
        XCTAssertEqual(AlbumTracklist.bestEdition(all, owned: [own(1, "A1")])?.releaseID, "o")
        XCTAssertEqual(AlbumTracklist.bestEdition(all.reversed(), owned: [own(1, "A1")])?.releaseID, "o")
        XCTAssertEqual(AlbumTracklist.bestEdition(all, owned: [own(1, "A1"), own(2, "C1")])?.releaseID, "d")
        XCTAssertNil(AlbumTracklist.bestEdition(all, owned: [own(1, "Z1")]))
        XCTAssertNil(AlbumTracklist.bestEdition([], owned: [own(1, "A1")]))
    }

    // MARK: - Refresh

    func testLookupRule() {
        let day: Int64 = 86_400_000
        let now: Int64 = 1000 * day
        func needs(_ fetched: Int64?, found: Bool = true, extra: Int64? = nil) -> Bool {
            return AlbumTracklist.needsLookup(fetchedAt: fetched, found: found, newestExtraAddedAt: extra, now: now)
        }
        XCTAssertTrue(needs(nil))
        XCTAssertFalse(needs(now - 89 * day))
        XCTAssertTrue(needs(now - 90 * day))
        XCTAssertFalse(needs(now - 6 * day, found: false))
        XCTAssertTrue(needs(now - 7 * day, found: false))
        XCTAssertTrue(needs(now - 2 * day, extra: now - day), "a track outside the tracklist came later")
        XCTAssertFalse(needs(now - 2 * day, extra: now - 3 * day), "it was already there at the last answer")
        XCTAssertTrue(needs(now + 30 * day), "an answer from the future: the clock was wrong")
    }
}
