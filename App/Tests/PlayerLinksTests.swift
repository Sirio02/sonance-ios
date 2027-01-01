import Foundation
import SonanceCore
import XCTest
@testable import Sonance

/// Where the player's title row leads.
@MainActor
final class PlayerLinksTests: XCTestCase {
    func testARowKeepsItsCreditsWithANewPalette() {
        let credits: [TrackCredit] = [TrackCredit(id: 1, name: "Uno"), TrackCredit(id: 2, name: "Due")]
        let row: TrackRow = TrackRow(id: 7, title: "Brano", artist: "Uno, Due", sortKey: "brano", credits: credits)
        XCTAssertEqual(row.with(palette: nil).credits, credits)
    }

    func testVersionAndProducers() {
        let row: TrackRow = TrackRow(
            id: 7, title: "Brano", artist: "Uno feat. Due", sortKey: "brano", version: "Remix",
            producers: [TrackCredit(id: 3, name: "Tre"), TrackCredit(id: 4, name: "Quattro")])
        XCTAssertEqual(row.fullTitle, "Brano · Remix")
        XCTAssertEqual(PlayerArtistLine.produced(row), "prod. Tre, Quattro")
        XCTAssertEqual(row.with(palette: nil), row, "a copy keeps both")
        XCTAssertFalse(LibraryText.spoken(row).contains("Tre"), "the producer is the player's only")
        let plain: TrackRow = TrackRow(id: 8, title: "Brano", artist: "Uno", sortKey: "brano")
        XCTAssertEqual(plain.fullTitle, "Brano")
        XCTAssertNil(PlayerArtistLine.produced(plain))
        // The record's label has no room for the guests.
        let guest: TrackRow = TrackRow(id: 9, title: "Brano", artist: "Uno feat. Due", sortKey: "brano", mainArtists: "Uno")
        XCTAssertEqual(DiscTrack(guest).artist, "Uno")
        XCTAssertEqual(DiscTrack(plain).artist, "Uno")
    }

    func testDestinationsOfTheSamePageAreEqual() {
        let a: LibraryDestination = .album(AlbumTile(id: 1, title: "A", artist: nil, trackCount: 3))
        let same: LibraryDestination = .album(AlbumTile(id: 1, title: "A", artist: nil, trackCount: 3))
        XCTAssertEqual(a, same)
        XCTAssertEqual(a.hashValue, same.hashValue)
        XCTAssertNotEqual(a, .artist(ArtistRow(id: 1, name: "A", trackCount: 3)))
    }
}
