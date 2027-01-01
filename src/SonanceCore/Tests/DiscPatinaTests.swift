import XCTest
@testable import SonanceCore

/// The patina of a record (I-05): a slow curve, marks that only grow, never over the label.
final class DiscPatinaTests: XCTestCase {
    private func marks(_ trackID: Int64, _ listens: Int) -> [PatinaMark] {
        DiscPatina(trackID: trackID, level: DiscPatina.level(listens: listens))?.marks ?? []
    }

    func testTheCurveStartsAtTenAndEndsAtTwoHundred() {
        XCTAssertEqual(DiscPatina.level(listens: -1), 0)
        XCTAssertEqual(DiscPatina.level(listens: 0), 0)
        XCTAssertEqual(DiscPatina.level(listens: 9), 0)
        XCTAssertEqual(DiscPatina.level(listens: 10), 1)
        XCTAssertEqual(DiscPatina.level(listens: 199), 5)
        XCTAssertEqual(DiscPatina.level(listens: 200), 6)
        XCTAssertEqual(DiscPatina.level(listens: 100_000), 6)
        XCTAssertEqual(DiscPatina.markCounts.count, DiscPatina.thresholds.count)
        XCTAssertEqual(DiscPatina.thresholds, DiscPatina.thresholds.sorted())
        XCTAssertNil(DiscPatina(trackID: 1, level: 0))
    }

    func testMoreListensKeepTheMarksAndAddSome() {
        for trackID: Int64 in [1, 2, 977, -4, Int64.max] {
            var before: [PatinaMark] = []
            for listens: Int in DiscPatina.thresholds {
                let now: [PatinaMark] = marks(trackID, listens)
                XCTAssertGreaterThan(now.count, before.count)
                XCTAssertEqual(Array(now.prefix(before.count)), before)
                before = now
            }
        }
    }

    func testSameTrackSameMarksOtherTrackOtherMarks() {
        XCTAssertEqual(marks(7, 60), marks(7, 60))
        XCTAssertEqual(marks(7, 60), marks(7, 109), "same level")
        XCTAssertNotEqual(marks(7, 60), marks(8, 60))
    }

    /// Clear of the label and of the rim, thin, never solid.
    func testMarksStayOnTheVinylAndStayDiscreet() {
        for trackID: Int64 in 1...300 {
            for mark: PatinaMark in marks(trackID, 200) {
                for radius: Double in [mark.radius, mark.radius + mark.drift] {
                    XCTAssertGreaterThanOrEqual(radius - mark.width / 2, DiscPatina.innerRadius - 1e-9)
                    XCTAssertLessThanOrEqual(radius + mark.width / 2, DiscPatina.outerRadius + 1e-9)
                }
                XCTAssertGreaterThan(mark.sweep, 0)
                XCTAssertLessThan(mark.sweep, 1.5)
                switch mark.kind {
                case .wear: XCTAssertLessThanOrEqual(mark.strength, 0.07 + 1e-9)
                case .hairline, .scuff:
                    XCTAssertLessThanOrEqual(mark.strength, 0.60 + 1e-9)
                    XCTAssertLessThan(mark.width, 0.0035)
                }
            }
        }
    }
}
