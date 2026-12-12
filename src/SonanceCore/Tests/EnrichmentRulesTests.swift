import SonanceCore
import XCTest

/// ADR 0034 #5: which release gives a tagged track its album and cover. Invented names only.
final class EnrichmentRulesTests: XCTestCase {
    private let entry: CatalogEntry = CatalogEntry(
        source: .musicBrainzIdentifier, title: "Lanterna", primaryArtist: "Banda Sintetica",
        artistVariants: ["Banda Sintetica"], allArtists: ["Banda Sintetica"], lengthMs: 200_000, prior: 1.0,
        albumTitle: "Porto di luce", recordingID: "rec-1", releaseGroupID: "rg-best", albumArtist: nil, year: 2011,
        releases: [
            CatalogRelease(title: "Raccolta Estate", releaseGroupID: "rg-comp", albumArtist: "Artisti Vari", year: 2014),
            CatalogRelease(title: "Porto di Luce", releaseGroupID: "rg-best", year: 2011),
            CatalogRelease(title: "Senza gruppo", releaseGroupID: nil, year: 2012),
        ])

    func testWithoutAnAlbumTagTheBestPriorReleaseIsUsed() {
        let release: EnrichmentRelease? = EnrichmentRules.release(for: entry, tagAlbum: nil)
        XCTAssertEqual(release, EnrichmentRelease(title: "Porto di luce", albumArtist: nil, releaseGroupID: "rg-best", year: 2011))
        XCTAssertEqual(EnrichmentRules.release(for: entry, tagAlbum: "  "), release, "a blank tag is no tag")
    }

    func testTheAlbumTagPicksTheMatchingReleaseFolded() {
        let release: EnrichmentRelease? = EnrichmentRules.release(for: entry, tagAlbum: "raccolta ESTATE")
        XCTAssertEqual(release?.releaseGroupID, "rg-comp")
        XCTAssertEqual(release?.albumArtist, "Artisti Vari")
        XCTAssertEqual(release?.year, 2014)
    }

    func testAnAlbumTagWithoutAMatchingReleaseGivesNothing() {
        XCTAssertNil(EnrichmentRules.release(for: entry, tagAlbum: "Album Mai Visto"))
        XCTAssertNil(EnrichmentRules.release(for: entry, tagAlbum: "Senza gruppo"), "a release without group has no cover key")
    }

    func testNoReleaseAtAll() {
        var bare: CatalogEntry = entry
        bare.albumTitle = nil
        bare.releases = []
        XCTAssertNil(EnrichmentRules.release(for: bare, tagAlbum: nil))
    }

    func testScoringName() {
        XCTAssertEqual(EnrichmentRules.scoringName(title: " Lanterna ", artist: "Banda Sintetica "), "Banda Sintetica - Lanterna")
        XCTAssertEqual(EnrichmentRules.scoringName(title: "Lanterna", artist: ""), "Lanterna")
    }
}
