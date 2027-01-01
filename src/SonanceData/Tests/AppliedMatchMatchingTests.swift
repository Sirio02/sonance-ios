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
        XCTAssertEqual(match.artists, [ArtistCredit(name: "Lena Fox"), ArtistCredit(name: "Tom Reed")], "nobody is a guest")
        XCTAssertEqual(match.albumTitle, "Salt Air")
        XCTAssertEqual(match.albumArtist, "Various Artists")
        XCTAssertEqual(match.year, 1987)
        XCTAssertEqual(match.recordingMBID, "rec-x")
        XCTAssertEqual(match.releaseGroupMBID, "rg-x")
    }

    func testGuestsInTheCatalogTitleBecomeFeaturedCredits() {
        let candidate: StoredCandidate = StoredCandidate(
            rank: 0, source: CatalogSource.musicBrainzFielded.rawValue, title: "Quiet Harbor (feat. Tom Reed & Ada Moss)",
            artist: "Lena Fox", allArtists: ["Lena Fox", "Tom Reed"], album: nil, albumArtist: nil, year: nil,
            recordingMBID: nil, releaseGroupMBID: nil, lengthMs: nil, score: 0.9)
        let match: AppliedMatch = AppliedMatch(candidate)
        XCTAssertEqual(match.title, "Quiet Harbor")
        XCTAssertEqual(match.artists, [
            ArtistCredit(name: "Lena Fox"), ArtistCredit(name: "Tom Reed", role: .featured),
            ArtistCredit(name: "Ada Moss", role: .featured),
        ], "a guest already credited is not repeated")

        // No named artist: nothing moves (the guests alone would replace the track's credits).
        var nameless: StoredCandidate = candidate
        nameless.artist = ""
        nameless.allArtists = []
        XCTAssertEqual(AppliedMatch(nameless).title, "Quiet Harbor (feat. Tom Reed & Ada Moss)")

        // An alias is replayed as stored (a title the user typed keeps its bracket).
        let alias: NameAlias = NameAlias(
            nameKey: "k", artist: "Lena Fox", allArtists: ["Lena Fox"], title: "Quiet Harbor (feat. Ada Moss)",
            version: nil, album: nil, albumArtist: nil, recordingMBID: nil, releaseGroupMBID: nil, createdAt: 0)
        XCTAssertEqual(AppliedMatch(alias).title, "Quiet Harbor (feat. Ada Moss)")
        XCTAssertEqual(AppliedMatch(alias).artists, [ArtistCredit(name: "Lena Fox")])

        var plain: StoredCandidate = candidate
        plain.title = "Quiet Harbor (Live)"
        XCTAssertEqual(AppliedMatch(plain).title, "Quiet Harbor (Live)")
        XCTAssertEqual(AppliedMatch(plain).artists.count, 2)
    }

    /// ADR 0066 #3: a guest is who the catalogue credits after a "feat." or in the title's bracket; the others are not.
    func testOnlyTheGuestsOfTheCatalogueAreFeatured() {
        var candidate: StoredCandidate = StoredCandidate(
            rank: 0, source: CatalogSource.musicBrainzFielded.rawValue, title: "Quiet Harbor", artist: "Lena Fox",
            allArtists: ["Lena Fox", "Tom Reed", "Ada Moss"], score: 0.9, guests: ["Ada Moss"])
        XCTAssertEqual(AppliedMatch(candidate).artists, [
            ArtistCredit(name: "Lena Fox"), ArtistCredit(name: "Tom Reed"), ArtistCredit(name: "Ada Moss", role: .featured),
        ])
        candidate.title = "Quiet Harbor (feat. Nico Vale)"
        XCTAssertEqual(AppliedMatch(candidate).artists, [
            ArtistCredit(name: "Lena Fox"), ArtistCredit(name: "Tom Reed"), ArtistCredit(name: "Ada Moss", role: .featured),
            ArtistCredit(name: "Nico Vale", role: .featured),
        ])
        candidate.guests = ["Lena Fox"]
        XCTAssertEqual(AppliedMatch(candidate).artists.first, ArtistCredit(name: "Lena Fox"), "the first is never a guest")
    }

    func testAnAliasGivesBackItsRoles() {
        var alias: NameAlias = NameAlias(
            nameKey: "k", artist: "Lena Fox", allArtists: ["Lena Fox", "Tom Reed", "Lena Fox"],
            title: "Quiet Harbor", roles: [.producer, .featured, .producer])
        XCTAssertEqual(AppliedMatch(alias).artists, [
            ArtistCredit(name: "Lena Fox"), ArtistCredit(name: "Tom Reed", role: .featured),
            ArtistCredit(name: "Lena Fox", role: .producer),
        ])
        alias.roles = [.primary, .featured]
        XCTAssertEqual(
            AppliedMatch(alias).artists.map { (credit: ArtistCredit) -> ArtistRole in credit.role },
            [.primary, .featured, .primary], "a missing role is primary")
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
