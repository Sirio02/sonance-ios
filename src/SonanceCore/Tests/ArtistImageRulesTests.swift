import XCTest
import SonanceCore

final class ArtistImageRulesTests: XCTestCase {
    private let day: Int64 = 86_400_000

    private func need(
        _ answer: ArtistImageRules.Answer?, askedDaysAgo: Int64, evidenceDaysAgo: Int64?, identifiedDaysAgo: Int64? = nil
    ) -> ArtistImageRules.Need {
        let now: Int64 = 1_000 * day
        return ArtistImageRules.need(
            answer: answer, askedAt: answer == nil ? nil : now - askedDaysAgo * day,
            identifiedAt: answer == nil ? nil : now - (identifiedDaysAgo ?? askedDaysAgo) * day,
            evidenceChangedAt: evidenceDaysAgo.map { (days: Int64) -> Int64 in now - days * day }, now: now)
    }

    func testAnotherSpellingIsTheSameArtistAndALongerNameIsNot() {
        XCTAssertTrue(ArtistImageRules.isSpelling("Lanterne", of: "The Lanterne"))
        XCTAssertTrue(ArtistImageRules.isSpelling("LANTERNE BLU", of: "Lanterne Blu"))
        XCTAssertTrue(ArtistImageRules.isSpelling("Ada & Orsa", of: "Ada and Orsa"))
        XCTAssertFalse(ArtistImageRules.isSpelling("Lanterna", of: "Lanterne"), "one letter can be another person")
        XCTAssertFalse(ArtistImageRules.isSpelling("Lanterne", of: "Lanterne Latina"))
        XCTAssertFalse(ArtistImageRules.isSpelling("Lanterne", of: "Orsa Minore"))
        XCTAssertFalse(ArtistImageRules.isSpelling("", of: ""))
        XCTAssertTrue(ArtistImageRules.isSpelling("The", of: "The"))
    }

    func testNothingIsAskedWithoutARecognizedTrack() {
        XCTAssertEqual(need(nil, askedDaysAgo: 0, evidenceDaysAgo: nil), .nothing)
        XCTAssertEqual(need(.found(fileExists: false), askedDaysAgo: 200, evidenceDaysAgo: nil), .nothing)
        XCTAssertEqual(need(nil, askedDaysAgo: 0, evidenceDaysAgo: 5), .everything)
    }

    func testAPhotoLastsUntilItIsOldOrItsFileIsGone() {
        XCTAssertEqual(need(.found(fileExists: true), askedDaysAgo: 89, evidenceDaysAgo: 100), .nothing)
        XCTAssertEqual(need(.found(fileExists: true), askedDaysAgo: 90, evidenceDaysAgo: 100), .everything)
        XCTAssertEqual(need(.found(fileExists: false), askedDaysAgo: 1, evidenceDaysAgo: 5), .everything)
    }

    func testChangedTracksOnlyAskWhoTheArtistIs() {
        XCTAssertEqual(need(.found(fileExists: true), askedDaysAgo: 10, evidenceDaysAgo: 1), .identity)
        XCTAssertEqual(need(.noImage, askedDaysAgo: 10, evidenceDaysAgo: 1), .identity)
        XCTAssertEqual(
            need(.found(fileExists: true), askedDaysAgo: 10, evidenceDaysAgo: 2, identifiedDaysAgo: 1), .nothing,
            "already checked after that change")
    }

    func testAMissIsAskedAgainLaterOrWithNewEvidence() {
        XCTAssertEqual(need(.noImage, askedDaysAgo: 30, evidenceDaysAgo: 40), .everything)
        XCTAssertEqual(need(.unidentified, askedDaysAgo: 10, evidenceDaysAgo: 11), .nothing)
        XCTAssertEqual(need(.unidentified, askedDaysAgo: 10, evidenceDaysAgo: 9), .everything)
        XCTAssertEqual(need(.noImage, askedDaysAgo: -2, evidenceDaysAgo: 1), .everything, "the clock went back")
    }
}
