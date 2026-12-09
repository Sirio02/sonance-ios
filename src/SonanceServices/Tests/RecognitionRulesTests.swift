import XCTest
@testable import SonanceServices

/// The pure rules of the recognition worker (version label, per-track retry delay). Invented values only.
final class RecognitionRulesTests: XCTestCase {
    func testVersionTextCapitalizesEachWordAndIsNilWithoutVersions() {
        XCTAssertNil(RecognitionRules.versionText([]))
        XCTAssertEqual(RecognitionRules.versionText(["live"]), "Live")
        XCTAssertEqual(RecognitionRules.versionText(["remastered", "radio"]), "Remastered Radio")
        XCTAssertEqual(RecognitionRules.versionText(["Live"]), "Live")
        XCTAssertEqual(RecognitionRules.versionText([""]), "")
    }

    func testRetryDelayDoublesFromOneMinuteAndStopsAtSixHours() {
        XCTAssertEqual(RecognitionRules.retryDelaySeconds(attempts: 0, retryAfter: nil), 60)
        XCTAssertEqual(RecognitionRules.retryDelaySeconds(attempts: 1, retryAfter: nil), 120)
        XCTAssertEqual(RecognitionRules.retryDelaySeconds(attempts: 2, retryAfter: nil), 240)
        XCTAssertEqual(RecognitionRules.retryDelaySeconds(attempts: 8, retryAfter: nil), 15_360)
        // 60 * 2^9 = 30,720 s is over six hours: the six-hour cap (21,600 s) wins from attempt 9 on.
        XCTAssertEqual(RecognitionRules.retryDelaySeconds(attempts: 9, retryAfter: nil), 21_600)
        XCTAssertEqual(RecognitionRules.retryDelaySeconds(attempts: 50, retryAfter: nil), 21_600)
        XCTAssertLessThanOrEqual(RecognitionRules.retryDelaySeconds(attempts: 50, retryAfter: nil), 6 * 3600)
    }

    func testRetryDelayNeverGoesBelowRetryAfterAndToleratesNegativeAttempts() {
        XCTAssertEqual(RecognitionRules.retryDelaySeconds(attempts: 0, retryAfter: 600), 600)
        XCTAssertEqual(RecognitionRules.retryDelaySeconds(attempts: 3, retryAfter: 10), 480)
        XCTAssertEqual(RecognitionRules.retryDelaySeconds(attempts: -4, retryAfter: nil), 60)
        XCTAssertEqual(RecognitionRules.retryDelaySeconds(attempts: 0, retryAfter: 100_000), 100_000)
    }
}
