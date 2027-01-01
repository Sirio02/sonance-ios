import Foundation
import SonanceCore
import XCTest

/// The gain rule of the even volume (ADR 0050 #3 and #4).
final class LoudnessRulesTests: XCTestCase {
    /// About -20 dBFS: far enough from the ceiling not to matter.
    private let lowPeak: Double = 0.1

    private func gain(
        rg: Double? = nil, rgPeak: Double? = nil, lufs: Double? = nil, peak: Double? = nil, itunnorm: Double? = nil
    ) -> Double {
        return LoudnessRules.gainDB(LoudnessFacts(
            replayGainDB: rg, replayPeak: rgPeak, measuredLUFS: lufs, measuredPeak: peak, itunnormDB: itunnorm))
    }

    // MARK: - Source

    func testNothingKnownIsExactlyZero() {
        XCTAssertEqual(LoudnessRules.gainDB(LoudnessFacts()), 0)
        XCTAssertEqual(gain(rgPeak: 1, peak: 1), 0, "a peak alone asks for nothing")
    }

    func testEachSourceIsBroughtToTheTarget() {
        XCTAssertEqual(gain(rg: -8, rgPeak: lowPeak), -4, accuracy: 1e-9)
        XCTAssertEqual(gain(rg: 1, rgPeak: lowPeak), 5, accuracy: 1e-9)
        XCTAssertEqual(gain(lufs: -9, peak: lowPeak), -5, accuracy: 1e-9)
        XCTAssertEqual(gain(lufs: -18, peak: lowPeak), 4, accuracy: 1e-9)
        XCTAssertEqual(gain(lufs: -14, peak: lowPeak), 0, accuracy: 1e-9)
        XCTAssertEqual(gain(peak: lowPeak, itunnorm: -8), -6, accuracy: 1e-9)
        XCTAssertEqual(gain(peak: lowPeak, itunnorm: 1), 3, accuracy: 1e-9)
    }

    func testTheTagComesBeforeTheMeasureAndTheMeasureBeforeITunNORM() {
        XCTAssertEqual(gain(rg: -8, lufs: -9, peak: lowPeak, itunnorm: -12), -4, accuracy: 1e-9)
        XCTAssertEqual(gain(lufs: -9, peak: lowPeak, itunnorm: -12), -5, accuracy: 1e-9)
        XCTAssertEqual(gain(peak: lowPeak, itunnorm: -12), -10, accuracy: 1e-9)
    }

    func testAnUnusableSourceLeavesTheTurnToTheNext() {
        let bad: [Double] = [Double.nan, Double.infinity, -Double.infinity, 60.01, -60.01, 1e300]
        for value: Double in bad {
            XCTAssertEqual(gain(rg: value, lufs: -9), -5, accuracy: 1e-9, "\(value)")
            XCTAssertEqual(gain(rg: value, itunnorm: -8), -6, accuracy: 1e-9, "\(value)")
            XCTAssertEqual(gain(itunnorm: value), 0, "\(value)")
        }
        let badLoudness: [Double] = [Double.nan, Double.infinity, -Double.infinity, -70.01, 20.01]
        for value: Double in badLoudness {
            XCTAssertEqual(gain(lufs: value, itunnorm: -8), -6, accuracy: 1e-9, "\(value)")
            XCTAssertEqual(gain(lufs: value, peak: lowPeak), 0, "\(value)")
        }
    }

    func testTheEdgesOfTheUsableRangesAreUsable() {
        XCTAssertEqual(gain(rg: -60), -20)
        XCTAssertEqual(gain(rg: 60, rgPeak: lowPeak), 6)
        XCTAssertEqual(gain(lufs: -70, peak: lowPeak), 6)
        XCTAssertEqual(gain(lufs: 20), -20)
    }

    // MARK: - Limits

    func testTheGainStaysBetweenMinusTwentyAndPlusSix() {
        XCTAssertEqual(gain(rg: 2, rgPeak: lowPeak), 6, accuracy: 1e-9)
        XCTAssertEqual(gain(rg: 2.5, rgPeak: lowPeak), 6)
        XCTAssertEqual(gain(lufs: -50, peak: 0.001), 6)
        XCTAssertEqual(gain(rg: -24), -20, accuracy: 1e-9)
        XCTAssertEqual(gain(rg: -24.5), -20)
        XCTAssertEqual(gain(rg: -40, rgPeak: 1), -20)
    }

    func testThePeakStaysUnderMinusOne() {
        XCTAssertEqual(gain(rg: 0, rgPeak: 1), -1, accuracy: 1e-9)
        XCTAssertEqual(gain(lufs: -20, peak: 1), -1, accuracy: 1e-9)
        XCTAssertEqual(gain(rg: 6, rgPeak: 0.5), 5.020599913, accuracy: 1e-6)
        XCTAssertEqual(gain(lufs: -14, peak: 2), -7.020599913, accuracy: 1e-6)
        XCTAssertEqual(gain(rg: -10, rgPeak: 1), -6, accuracy: 1e-9, "already lower than the limit asks")
    }

    func testAnUnknownPeakNeverRaisesTheVolume() {
        XCTAssertEqual(gain(rg: 5), 0)
        XCTAssertEqual(gain(lufs: -30), 0)
        XCTAssertEqual(gain(itunnorm: 5), 0)
        XCTAssertEqual(gain(rg: -6), -2, accuracy: 1e-9)
        let bad: [Double] = [0, -0.5, Double.nan, Double.infinity, -Double.infinity, 8.01, 32_767]
        for value: Double in bad {
            XCTAssertEqual(gain(rg: 5, rgPeak: value), 0, "\(value)")
            XCTAssertEqual(gain(lufs: -30, peak: value), 0, "\(value)")
            XCTAssertEqual(gain(rg: -6, rgPeak: value), -2, accuracy: 1e-9, "\(value)")
        }
    }

    func testTheHigherOfTwoKnownPeaksCounts() {
        XCTAssertEqual(gain(rg: 6, rgPeak: 0.1, peak: 1), -1, accuracy: 1e-9)
        XCTAssertEqual(gain(rg: 6, rgPeak: 1, peak: 0.1), -1, accuracy: 1e-9)
        XCTAssertEqual(gain(rg: 6, rgPeak: 0, peak: 1), -1, accuracy: 1e-9)
        XCTAssertEqual(gain(rgPeak: 1, itunnorm: 6), -1, accuracy: 1e-9)
    }

    func testEveryMixKeepsTheLimits() {
        let values: [Double?] = [nil, Double.nan, Double.infinity, -1e9, -70, -30, -14, -3, 0, 4, 20, 59, 1e9]
        let peaks: [Double?] = [nil, Double.nan, -1, 0, 1e-300, 0.02, 0.7, 1, 1.4, 8, 9]
        for tag: Double? in values {
            for loudness: Double? in values {
                for peak: Double? in peaks {
                    let found: Double = gain(rg: tag, lufs: loudness, peak: peak, itunnorm: tag)
                    XCTAssertTrue(found >= -20 && found <= 6, "\(found)")
                    guard found != 0, let level: Double = peak, level > 0, level <= 8 else { continue }
                    let after: Double = 20 * log10(level) + found
                    XCTAssertLessThanOrEqual(after, -1 + 1e-9, "peak \(level), gain \(found)")
                }
            }
        }
    }
}
