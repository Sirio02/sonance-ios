import XCTest
import SonanceCore

final class ArtistImageRulesTests: XCTestCase {
    private let day: Int64 = 86_400_000

    private func needs(_ answer: ArtistImageRules.Answer?, askedDaysAgo: Int64, evidenceDaysAgo: Int64?) -> Bool {
        let now: Int64 = 1_000 * day
        return ArtistImageRules.needsLookup(
            answer: answer, askedAt: answer == nil ? nil : now - askedDaysAgo * day,
            evidenceChangedAt: evidenceDaysAgo.map { (days: Int64) -> Int64 in now - days * day }, now: now)
    }

    func testNothingIsAskedWithoutARecognizedTrack() {
        XCTAssertFalse(needs(nil, askedDaysAgo: 0, evidenceDaysAgo: nil))
        XCTAssertFalse(needs(.found(fileExists: false), askedDaysAgo: 200, evidenceDaysAgo: nil))
        XCTAssertTrue(needs(nil, askedDaysAgo: 0, evidenceDaysAgo: 5))
    }

    func testAPhotoLastsUntilItIsOldOrItsFileIsGone() {
        XCTAssertFalse(needs(.found(fileExists: true), askedDaysAgo: 89, evidenceDaysAgo: 1))
        XCTAssertTrue(needs(.found(fileExists: true), askedDaysAgo: 90, evidenceDaysAgo: 1))
        XCTAssertTrue(needs(.found(fileExists: false), askedDaysAgo: 1, evidenceDaysAgo: 5))
    }

    func testAMissIsAskedAgainLaterOrWithNewEvidence() {
        XCTAssertFalse(needs(.noImage, askedDaysAgo: 10, evidenceDaysAgo: 1), "the artist is known: new tracks change nothing")
        XCTAssertTrue(needs(.noImage, askedDaysAgo: 30, evidenceDaysAgo: 40))
        XCTAssertFalse(needs(.unidentified, askedDaysAgo: 10, evidenceDaysAgo: 11))
        XCTAssertTrue(needs(.unidentified, askedDaysAgo: 10, evidenceDaysAgo: 9))
        XCTAssertTrue(needs(.noImage, askedDaysAgo: -2, evidenceDaysAgo: 1), "the clock went back")
    }
}
