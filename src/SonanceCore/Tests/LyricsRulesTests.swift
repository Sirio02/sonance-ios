import XCTest
import SonanceCore

final class LyricsRulesTests: XCTestCase {
    private let day: Int64 = 86_400_000

    private func needs(_ kind: LyricsKind?, askedDaysAgo: Int64, changedDaysAgo: Int64 = 100) -> Bool {
        let now: Int64 = 1_000 * day
        return LyricsRules.needsLookup(
            kind: kind, askedAt: kind == nil ? nil : now - askedDaysAgo * day, trackChangedAt: now - changedDaysAgo * day,
            now: now)
    }

    func testATextIsKeptForGoodAndAMissIsTriedAgain() {
        XCTAssertTrue(needs(nil, askedDaysAgo: 0))
        for kind: LyricsKind in [.synced, .removed] {
            XCTAssertFalse(needs(kind, askedDaysAgo: 900, changedDaysAgo: 1), "\(kind)")
        }
        XCTAssertFalse(needs(.plain, askedDaysAgo: 29, changedDaysAgo: 1))
        XCTAssertTrue(needs(.plain, askedDaysAgo: 30), "its times may have come")
        XCTAssertFalse(needs(.missing, askedDaysAgo: 13))
        XCTAssertTrue(needs(.missing, askedDaysAgo: 14))
        XCTAssertTrue(needs(.missing, askedDaysAgo: 5, changedDaysAgo: 4), "the track was renamed")
        XCTAssertTrue(needs(.instrumental, askedDaysAgo: -2), "the clock went back")
    }

    func testTheHeardPositionLagsByTheOutputOnlyWhileItPlays() {
        func heard(_ rate: Double, now: Double, latency: Double) -> Double {
            return HeardPosition.seconds(60, rate: rate, hostTime: 100, now: now, outputLatency: latency)
        }
        XCTAssertEqual(heard(1, now: 100.1, latency: 0), 60.1, accuracy: 1e-9)
        XCTAssertEqual(heard(1, now: 100.1, latency: 0.2), 59.9, accuracy: 1e-9)
        XCTAssertEqual(heard(0, now: 160, latency: 0.2), 60, accuracy: 1e-9)
        XCTAssertEqual(heard(1, now: 160, latency: 0), 60.25, accuracy: 1e-9, "a stale state does not run away")
        XCTAssertEqual(HeardPosition.seconds(0, rate: 1, hostTime: 1, now: 1, outputLatency: 0.2), 0)
        XCTAssertEqual(heard(.nan, now: 100, latency: 0.1), 0)
    }

    func testTheOffsetIsBounded() {
        XCTAssertEqual(LyricsRules.clampedOffset(99_999), 10_000)
        XCTAssertEqual(LyricsRules.clampedOffset(-99_999), -10_000)
        XCTAssertEqual(LyricsRules.clampedOffset(-100), -100)
    }
}
