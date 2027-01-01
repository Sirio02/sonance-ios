import SonanceCore
import SonanceData
import XCTest
@testable import Sonance

/// The form of "Modifica dati" (slice 6.6). Every name is invented.
final class TrackDraftTests: XCTestCase {
    private func names(_ draft: TrackDraft) -> [String]? {
        return draft.correction?.artists.map { (artist: ArtistCredit) -> String in artist.name }
    }

    private func roles(_ draft: TrackDraft) -> [ArtistRole]? {
        return draft.correction?.artists.map { (artist: ArtistCredit) -> ArtistRole in artist.role }
    }

    /// The first artist is the main one, whatever it was before the one above went away.
    func testRoles() {
        var draft: TrackDraft = TrackDraft(
            title: "Molo",
            credits: [
                ArtistCredit(name: "Orsa"), ArtistCredit(name: "Faro", role: .featured), ArtistCredit(name: "Marea", role: .producer),
            ])
        XCTAssertEqual(roles(draft), [.primary, .featured, .producer])
        let before: TrackCorrection = draft.values
        draft.artists[1].role = .primary
        XCTAssertNotEqual(draft.values, before, "a role alone is a change")
        draft.artists[1].role = .featured
        draft.removeArtist(id: 0)
        XCTAssertEqual(names(draft), ["Faro", "Marea"])
        XCTAssertEqual(roles(draft), [.primary, .producer])
    }

    func testAProposalFillsTheFormAndKeepsWhatTheCataloguesDoNotKnow() {
        var draft: TrackDraft = TrackDraft(
            title: "molo", version: "Remix",
            credits: [ArtistCredit(name: "orsa"), ArtistCredit(name: "Marea", role: .producer)], album: "Porti")
        let ids: [Int] = draft.artists.map { (artist: TrackDraft.Artist) -> Int in artist.id }
        draft.take(StoredCandidate(
            rank: 0, source: "mb_f", title: "Molo (feat. Faro)", artist: "Orsa", allArtists: ["Orsa"], album: "Fari", score: 0.9))
        XCTAssertEqual(draft.values.title, "Molo")
        XCTAssertEqual(draft.values.version, "Remix")
        XCTAssertEqual(names(draft), ["Orsa", "Faro", "Marea"])
        XCTAssertEqual(roles(draft), [.primary, .featured, .producer])
        XCTAssertEqual(draft.values.album, "Fari")
        XCTAssertTrue(draft.artists.allSatisfy { (artist: TrackDraft.Artist) -> Bool in !ids.contains(artist.id) })
        draft.take(StoredCandidate(
            rank: 0, source: "it", title: "Molo", artist: "Orsa", allArtists: ["Orsa"], album: "Altro", score: 0.9))
        XCTAssertEqual(draft.values.album, "Fari", "from iTunes title and artists only")
    }

    /// Nothing but the words of the form goes to the catalogues, and a " - " in a title does not split it.
    func testTheWordsOfALookup() throws {
        let draft: TrackDraft = TrackDraft(title: "Molo - Parte due", version: "Live", artists: ["Orsa", "Faro"])
        let words: TrackLookup.Words = try XCTUnwrap(draft.lookupWords(durationMs: 1_000))
        XCTAssertEqual(words, TrackLookup.Words(title: "Molo - Parte due", artist: "Orsa", version: "Live", durationMs: 1_000))
        let name: ParsedName = TrackLookup.name(of: words)
        XCTAssertEqual(name.splitPairs.count, 1)
        XCTAssertEqual(name.splitPairs.first?.artist, "Orsa")
        XCTAssertTrue(name.isLive)
        XCTAssertNil(TrackDraft(title: " ", artists: ["Orsa"]).lookupWords(durationMs: nil))
        XCTAssertEqual(name.splitPairs.first?.title, "Molo - Parte due (Live)")
        XCTAssertNil(TrackDraft(title: "Molo", artists: []).lookupWords(durationMs: nil), "an artist is needed too")
        // A name of digits is no track number.
        let digits: ParsedName = TrackLookup.name(of: TrackLookup.Words(title: "Molo (feat. Faro)", artist: "883"))
        XCTAssertTrue(digits.tokens.contains("883"))
        XCTAssertEqual(digits.splitPairs, [NameSplit(artist: "883", title: "Molo")])
    }

    func testWhichCoverGivesWay() {
        let old: String = "11111111-1111-4111-8111-111111111111"
        let new: String = "22222222-2222-4222-8222-222222222222"
        XCTAssertTrue(Recognizer.isCoverOfAnotherGroup(old + ".jpg", than: new))
        XCTAssertFalse(Recognizer.isCoverOfAnotherGroup(new + ".jpg", than: new.uppercased()))
        XCTAssertFalse(Recognizer.isCoverOfAnotherGroup("embedded.jpg", than: new))
        XCTAssertFalse(Recognizer.isCoverOfAnotherGroup(nil, than: new))
    }

    @MainActor
    func testTheLastLookupWins() async throws {
        let first: StoredCandidate = StoredCandidate(rank: 0, source: "mb_f", title: "A", artist: "Orsa", allArtists: [], score: 0.9)
        let second: StoredCandidate = StoredCandidate(rank: 0, source: "mb_f", title: "B", artist: "Orsa", allArtists: [], score: 0.9)
        let model: TrackLookupModel = TrackLookupModel { (words: TrackLookup.Words) -> TrackLookup.Answer in
            if words.title == "A" {
                try? await Task.sleep(for: .milliseconds(200))
                return .found([first])
            }
            return .found([second])
        }
        model.search(TrackLookup.Words(title: "A", artist: "Orsa"))
        model.search(TrackLookup.Words(title: "B", artist: "Orsa"))
        XCTAssertEqual(model.phase, .searching)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(model.proposals, [second])
        model.clear()
        XCTAssertEqual(model.phase, .idle)
    }

    func testTheFormGivesBackCleanValues() {
        var draft: TrackDraft = TrackDraft(title: " Molo ", version: " ", artists: ["Orsa "], album: "")
        draft.addArtist()
        XCTAssertEqual(draft.correction, TrackCorrection(title: "Molo", artists: ["Orsa"]), "an empty field is no artist")
        draft.artists[1].name = "Faro"
        XCTAssertEqual(names(draft), ["Orsa", "Faro"])
    }

    func testATitleAndAnArtistAreNeeded() {
        XCTAssertNil(TrackDraft(title: " ", artists: ["Orsa"]).correction)
        XCTAssertNil(TrackDraft(title: "Molo", artists: []).correction)
        XCTAssertEqual(TrackDraft(title: "Molo", artists: []).artists.count, 1, "a field to type in")
    }

    func testRemovingTheMainArtistLeavesTheNextOne() {
        var draft: TrackDraft = TrackDraft(title: "Molo", artists: ["Orsa", "Faro"])
        draft.removeArtist(id: 0)
        XCTAssertEqual(names(draft), ["Faro"])
        draft.removeArtist(id: 1)
        XCTAssertEqual(draft.artists.count, 1, "the last field stays")
        draft.addArtist()
        XCTAssertEqual(draft.artists.map { (artist: TrackDraft.Artist) -> Int in artist.id }, [1, 2])
    }
}
