import SonanceCore
import XCTest
@testable import Sonance

/// What the album page lists and what it plays (slice 6.1, SPEC 19 #7). Every title is invented.
final class AlbumPageTests: XCTestCase {
    private func row(_ id: Int64, _ title: String, number: Int? = nil, disc: Int? = nil) -> TrackRow {
        return TrackRow(id: id, title: title, artist: nil, trackNumber: number, discNumber: disc, sortKey: title)
    }

    private func page(_ rows: [TrackRow], _ catalog: [CatalogTrack]) -> AlbumPage {
        let owned: [OwnedTrack] = rows.map { (row: TrackRow) -> OwnedTrack in OwnedTrack(id: row.id, title: row.title) }
        return AlbumPage(rows: rows, catalog: catalog, match: AlbumTracklist.match(owned: owned, catalog: catalog))
    }

    private func ids(_ page: AlbumPage) -> [String] {
        return page.sections.flatMap { (section: AlbumSection) -> [String] in
            section.entries.map { (entry: AlbumEntry) -> String in entry.id }
        }
    }

    func testWithoutATracklistTheOwnedTracksAreInAlbumOrder() {
        let page: AlbumPage = AlbumPage(rows: [row(1, "B", number: 2), row(2, "C", number: 1, disc: 2), row(3, "A", number: 1)])
        XCTAssertEqual(ids(page), ["track.3", "track.1", "track.2"])
        XCTAssertNil(page.counter)
        XCTAssertTrue(page.showsDiscHeaders)
    }

    func testMissingTracksTakeTheirPlaceAndAreNeverPlayed() {
        let catalog: [CatalogTrack] = [
            CatalogTrack(disc: 1, number: 1, title: "Alba"), CatalogTrack(disc: 1, number: 2, title: "Brina"),
            CatalogTrack(disc: 1, number: 3, title: "Corda"),
        ]
        let page: AlbumPage = page([row(9, "Corda"), row(8, "Alba"), row(7, "Fuori lista")], catalog)
        XCTAssertEqual(ids(page), ["track.8", "missing.1.2", "track.9", "track.7"])
        XCTAssertEqual(page.sections.map { (section: AlbumSection) -> AlbumSection.Kind in section.kind }, [.disc(1), .others])
        XCTAssertEqual(page.tracks.map { (row: TrackRow) -> Int64 in row.id }, [8, 9, 7])
        XCTAssertEqual(page.counter, AlbumPage.Counter(owned: 2, total: 3))
        XCTAssertFalse(page.showsDiscHeaders, "one disc and the others: no \"Disco 1\"")
        // The number is the album's: these files had none.
        XCTAssertEqual(page.sections[0].entries[2], .owned(row(9, "Corda"), number: 3))
    }

    func testDiscsOfTheCatalog() {
        let catalog: [CatalogTrack] = [
            CatalogTrack(disc: 1, number: 1, title: "Alba"), CatalogTrack(disc: 2, number: 1, title: "Brina"),
        ]
        let page: AlbumPage = page([row(1, "Brina")], catalog)
        XCTAssertEqual(ids(page), ["missing.1.1", "track.1"])
        XCTAssertTrue(page.showsDiscHeaders)
        XCTAssertEqual(page.counter, AlbumPage.Counter(owned: 1, total: 2))
    }
}
