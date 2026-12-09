import XCTest
import SonanceCore
import SonanceData

/// `AppliedMatch(matching:version:)`: what a scored catalog entry applies to a track. Invented values only.
final class AppliedMatchMatchingTests: XCTestCase {
    private func scored(_ source: CatalogSource) -> ScoredCandidate {
        let entry: CatalogEntry = CatalogEntry(
            source: source, title: "Quiet Harbor", primaryArtist: "Lena Fox", artistVariants: ["Lena Fox"],
            allArtists: ["Lena Fox", "Tom Reed"], lengthMs: 201_000, prior: 1.0, albumTitle: "Salt Air",
            recordingID: "rec-x", releaseGroupID: "rg-x", albumArtist: "Various Artists", year: 1987)
        return ScoredCandidate(
            entry: entry, score: 0.9, titleCoverage: 1, artistCoverage: 1, explained: 1, durationFactor: 1,
            prior: 1, songKey: "quiet harbor|lena fox")
    }

    func testMusicBrainzMatchKeepsAlbumYearAndIds() {
        let match: AppliedMatch = AppliedMatch(matching: scored(.musicBrainzFielded), version: "Live")
        XCTAssertEqual(match.title, "Quiet Harbor")
        XCTAssertEqual(match.version, "Live")
        XCTAssertEqual(match.artists, [ArtistCredit(name: "Lena Fox"), ArtistCredit(name: "Tom Reed", role: .featured)])
        XCTAssertEqual(match.albumTitle, "Salt Air")
        XCTAssertEqual(match.albumArtist, "Various Artists")
        XCTAssertEqual(match.year, 1987)
        XCTAssertEqual(match.recordingMBID, "rec-x")
        XCTAssertEqual(match.releaseGroupMBID, "rg-x")
    }

    func testITunesMatchGivesTitleAndArtistsOnly() {
        let match: AppliedMatch = AppliedMatch(matching: scored(.iTunes), version: nil)
        XCTAssertEqual(match.title, "Quiet Harbor")
        XCTAssertNil(match.version)
        XCTAssertEqual(match.artists.count, 2)
        XCTAssertNil(match.albumTitle)
        XCTAssertNil(match.albumArtist)
        XCTAssertNil(match.year)
        XCTAssertNil(match.recordingMBID)
        XCTAssertNil(match.releaseGroupMBID)
    }
}
