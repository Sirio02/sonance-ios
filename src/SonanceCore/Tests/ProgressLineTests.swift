@testable import SonanceCore
import XCTest

final class ProgressLineTests: XCTestCase {
    private let width: Double = 345

    func testTheCutIsExactlyTheFractionOfTheWidth() {
        for step in 0...200 {
            let fraction: Double = Double(step) / 200
            XCTAssertEqual(ProgressLine.point(at: fraction, width: width).x, fraction * width, accuracy: 1e-9)
        }
    }

    func testTheEndsAreTheEndsOfTheLine() throws {
        let start: HandPoint = ProgressLine.point(at: 0, width: width)
        let end: HandPoint = ProgressLine.point(at: 1, width: width)
        XCTAssertEqual(start.x, 0)
        XCTAssertEqual(start.y, try XCTUnwrap(ProgressLine.drift.first), accuracy: 1e-9)
        XCTAssertEqual(end.x, width)
        XCTAssertEqual(end.y, try XCTUnwrap(ProgressLine.drift.last), accuracy: 1e-9)
        XCTAssertEqual(ProgressLine.point(at: -1, width: width), start)
        XCTAssertEqual(ProgressLine.point(at: 7, width: width), end)
        XCTAssertEqual(ProgressLine.point(at: Double.nan, width: width), start)
        XCTAssertEqual(ProgressLine.point(at: Double.infinity, width: width), end)
    }

    /// The line never turns back, so every fraction has one place on it.
    func testTheLineOnlyGoesRight() {
        let samples: [HandPoint] = ProgressLine.samples(width: width)
        XCTAssertEqual(samples.count, ProgressLine.unit.count)
        for index in 1..<samples.count {
            XCTAssertGreaterThan(samples[index].x, samples[index - 1].x)
        }
    }

    /// The knob stands on the line that is drawn, on any width.
    func testThePointIsOnTheDrawnLine() {
        for sample in ProgressLine.samples(width: width) {
            let point: HandPoint = ProgressLine.point(at: sample.x / width, width: width)
            XCTAssertEqual(point.x, sample.x, accuracy: 1e-9)
            XCTAssertEqual(point.y, sample.y, accuracy: 1e-9)
        }
    }

    /// A precise instrument: a second of music never moves the knob up or down by something the eye can see.
    func testTheDriftIsSlow() {
        var before: HandPoint = ProgressLine.point(at: 0, width: width)
        for x in 1...345 {
            let next: HandPoint = ProgressLine.point(at: Double(x) / width, width: width)
            XCTAssertLessThan(abs(next.y - before.y), 0.04)
            XCTAssertLessThan(abs(next.y), 1.1)
            before = next
        }
    }

    func testWhatWasHeardCoversTheRest() {
        XCTAssertGreaterThan(ProgressLine.heardWidth.start, ProgressLine.restWidth.start)
        XCTAssertGreaterThan(ProgressLine.heardWidth.end, ProgressLine.restWidth.end)
        // The knob hides the cut, the ends of the line included.
        XCTAssertGreaterThan(ProgressLine.knobRadius, ProgressLine.heardWidth.end)
        for polygons: [[HandPoint]] in [ProgressLine.rest(width: width), ProgressLine.heard(width: width)] {
            XCTAssertFalse(polygons.isEmpty)
            for polygon: [HandPoint] in polygons {
                XCTAssertGreaterThan(HandLine.signedArea(polygon), 0)
                for corner: HandPoint in polygon {
                    XCTAssertTrue(corner.x > -3 && corner.x < width + 3, "\(corner.x)")
                    XCTAssertTrue(abs(corner.y) < 4, "\(corner.y)")
                }
            }
        }
        XCTAssertTrue(ProgressLine.rest(width: 0).isEmpty)
        XCTAssertTrue(ProgressLine.heard(width: -10).isEmpty)
        XCTAssertTrue(ProgressLine.heard(width: Double.nan).isEmpty)
    }

    /// The middle of the drawn knob is the point it stands for, within a fifth of a point under the finger.
    func testTheKnobIsCentred() {
        let xs: [Double] = ProgressLine.knob.map { (p: HandPoint) -> Double in p.x }
        let ys: [Double] = ProgressLine.knob.map { (p: HandPoint) -> Double in p.y }
        let middleX: Double = xs.reduce(0, +) / Double(xs.count)
        let middleY: Double = ys.reduce(0, +) / Double(ys.count)
        XCTAssertEqual(middleX * ProgressLine.scrubKnobRadius, ProgressLine.scrubKnobRadius, accuracy: 0.2)
        XCTAssertEqual(middleY * ProgressLine.scrubKnobRadius, ProgressLine.scrubKnobRadius, accuracy: 0.2)
    }
}
