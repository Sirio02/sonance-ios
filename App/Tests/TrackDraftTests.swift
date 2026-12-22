import SonanceData
import XCTest
@testable import Sonance

/// The form of "Modifica dati" (slice 6.6). Every name is invented.
final class TrackDraftTests: XCTestCase {
    func testTheFormGivesBackCleanValues() {
        var draft: TrackDraft = TrackDraft(title: " Molo ", version: " ", artists: ["Orsa "], album: "")
        draft.addArtist()
        XCTAssertEqual(draft.correction, TrackCorrection(title: "Molo", artists: ["Orsa"]), "an empty field is no artist")
        draft.artists[1].name = "Faro"
        XCTAssertEqual(draft.correction?.artists, ["Orsa", "Faro"])
    }

    func testATitleAndAnArtistAreNeeded() {
        XCTAssertNil(TrackDraft(title: " ", artists: ["Orsa"]).correction)
        XCTAssertNil(TrackDraft(title: "Molo", artists: []).correction)
        XCTAssertEqual(TrackDraft(title: "Molo", artists: []).artists.count, 1, "a field to type in")
    }

    func testRemovingTheMainArtistLeavesTheNextOne() {
        var draft: TrackDraft = TrackDraft(title: "Molo", artists: ["Orsa", "Faro"])
        draft.removeArtist(id: 0)
        XCTAssertEqual(draft.correction?.artists, ["Faro"])
        draft.removeArtist(id: 1)
        XCTAssertEqual(draft.artists.count, 1, "the last field stays")
        draft.addArtist()
        XCTAssertEqual(draft.artists.map { (artist: TrackDraft.Artist) -> Int in artist.id }, [1, 2])
    }
}
