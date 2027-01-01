import SonanceCore
import XCTest

final class HandLineTests: XCTestCase {
    private func point(_ x: Double, _ y: Double) -> HandPoint { HandPoint(x: x, y: y) }

    private func assertPoint(_ point: HandPoint, _ x: Double, _ y: Double, accuracy: Double = 1e-9,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(point.x, x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(point.y, y, accuracy: accuracy, file: file, line: line)
    }

    private func area(_ polygons: [[HandPoint]]) -> Double {
        var total: Double = 0
        for polygon in polygons { total += HandLine.signedArea(polygon) }
        return total
    }

    private func highestY(_ polygons: [[HandPoint]]) -> Double {
        polygons.joined().map { (p: HandPoint) -> Double in p.y }.max() ?? 0
    }

    private func lowestY(_ polygons: [[HandPoint]]) -> Double {
        polygons.joined().map { (p: HandPoint) -> Double in p.y }.min() ?? 0
    }

    // MARK: Centre lines

    func testArcGoesClockwiseOnScreenAndShrinks() throws {
        let quarter: [HandPoint] = HandLine.arc(center: point(0, 0), radius: 10, from: 0, sweep: 90)
        XCTAssertEqual(quarter.count, 4)
        assertPoint(try XCTUnwrap(quarter.first), 10, 0)
        assertPoint(try XCTUnwrap(quarter.last), 0, 10)

        let shrinking: [HandPoint] = HandLine.arc(center: point(1, 2), radius: 10, from: 0, sweep: 90, grow: -0.5)
        assertPoint(try XCTUnwrap(shrinking.last), 1, 7)
    }

    func testArcPointCountIsRoundedDownAndNeverUnderThree() {
        XCTAssertEqual(HandLine.arc(center: point(0, 0), radius: 1, from: 0, sweep: 342).count, 12)
        XCTAssertEqual(HandLine.arc(center: point(0, 0), radius: 1, from: 0, sweep: -790, every: 24).count, 33)
        XCTAssertEqual(HandLine.arc(center: point(0, 0), radius: 1, from: 0, sweep: 20).count, 3)
        XCTAssertEqual(HandLine.arc(center: point(0, 0), radius: 1, from: 0, sweep: 20, every: 0).count, 3)
    }

    func testBowedMovesTheMiddleSideways() {
        let long: [HandPoint] = HandLine.bowed(point(0, 0), point(14, 0))
        XCTAssertEqual(long.count, 3)
        assertPoint(long[1], 7, 0.22)
        assertPoint(HandLine.bowed(point(0, 0), point(7, 0))[1], 3.5, 0.11)
        assertPoint(HandLine.bowed(point(0, 0), point(0, 28))[1], -0.22, 14)
        assertPoint(HandLine.bowed(point(3, 3), point(3, 3))[1], 3, 3)
    }

    func testCornersGiveOneSpanPerSide() {
        let spans: [[HandPoint]] = HandLine.corners([point(0, 0), point(14, 0), point(14, 14)])
        XCTAssertEqual(spans.count, 2)
        assertPoint(spans[0][1], 7, 0.16)
        XCTAssertEqual(spans[0][2], spans[1][0])
        XCTAssertTrue(HandLine.corners([point(0, 0)]).isEmpty)
    }

    func testSamplesPassThroughTheControlPoints() {
        let first: [HandPoint] = [point(0, 0), point(5, 3), point(10, 0)]
        let second: [HandPoint] = [point(10, 0), point(10, 8)]
        let samples: [HandPoint] = HandLine.samples([first, second])
        XCTAssertEqual(samples.count, 26, "2 x 8 + 1, then 8 + 1")
        assertPoint(samples[0], 0, 0)
        assertPoint(samples[8], 5, 3)
        assertPoint(samples[16], 10, 0)
        assertPoint(samples[25], 10, 8)
        XCTAssertEqual(HandLine.samples([first], perSpan: 3).count, 7)
        XCTAssertTrue(HandLine.samples([[]]).isEmpty)
    }

    func testLength() {
        XCTAssertEqual(HandLine.length([point(0, 0), point(3, 4), point(3, 10)]), 11, accuracy: 1e-12)
        XCTAssertEqual(HandLine.length([point(1, 1)]), 0)
    }

    func testBlobIsAClosedUnevenCircle() throws {
        let blob: [HandPoint] = HandLine.blob(center: point(50, 50), radius: 20)
        XCTAssertEqual(blob.count, 14 * 8)
        XCTAssertGreaterThan(HandLine.signedArea(blob), 0)
        let radii: [Double] = blob.map { (p: HandPoint) -> Double in HandLine.length([p, HandPoint(x: 50, y: 50)]) }
        let smallest: Double = try XCTUnwrap(radii.min())
        let largest: Double = try XCTUnwrap(radii.max())
        XCTAssertGreaterThan(smallest, 20 * 0.92)
        XCTAssertLessThan(largest, 20 * 1.08)
        XCTAssertGreaterThan(largest - smallest, 0.5)
        let seam: Double = HandLine.length([try XCTUnwrap(blob.last), try XCTUnwrap(blob.first)])
        XCTAssertLessThan(seam, 2 * Double.pi * 20 / 112 * 1.5, "the last point is one step from the first")
    }

    // MARK: Outlines

    func testOutlineIsWoundOneWayAndCoversTheLine() {
        let spans: [[HandPoint]] = [
            HandLine.arc(center: point(12, 12), radius: 8, from: -110, sweep: 342, grow: -0.05),
            [point(12, 12), point(2, 15), point(20, 3)],
        ]
        let samples: [HandPoint] = HandLine.samples(spans)
        let polygons: [[HandPoint]] = HandLine.outline(samples, startWidth: 1, endWidth: 3)
        XCTAssertFalse(polygons.isEmpty)
        for polygon in polygons {
            XCTAssertGreaterThan(HandLine.signedArea(polygon), 0)
            for corner in polygon { XCTAssertTrue(corner.x.isFinite && corner.y.isFinite) }
        }

        let xs: [Double] = polygons.joined().map { (p: HandPoint) -> Double in p.x }
        let ys: [Double] = polygons.joined().map { (p: HandPoint) -> Double in p.y }
        let left: Double = xs.min() ?? 0
        let right: Double = xs.max() ?? 0
        let top: Double = ys.min() ?? 0
        let bottom: Double = ys.max() ?? 0
        let total: Double = HandLine.length(samples)
        var travelled: Double = 0
        for index in samples.indices {
            if index > 0 { travelled += HandLine.length([samples[index - 1], samples[index]]) }
            let half: Double = (1 + 2 * travelled / total) / 2
            XCTAssertLessThanOrEqual(left, samples[index].x - half + 1e-6)
            XCTAssertGreaterThanOrEqual(right, samples[index].x + half - 1e-6)
            XCTAssertLessThanOrEqual(top, samples[index].y - half + 1e-6)
            XCTAssertGreaterThanOrEqual(bottom, samples[index].y + half - 1e-6)
        }
    }

    func testWidthGrowsAlongTheWholeLineAlsoInAPart() {
        let line: [HandPoint] = [point(0, 0), point(4, 0), point(10, 0)]
        let start: [[HandPoint]] = HandLine.outline(line, startWidth: 2, endWidth: 4, from: 0, to: 0.001)
        XCTAssertEqual(highestY(start), 1, accuracy: 0.01)
        XCTAssertEqual(lowestY(start), -1, accuracy: 0.01)
        let middle: [[HandPoint]] = HandLine.outline(line, startWidth: 2, endWidth: 4, from: 0.499, to: 0.5)
        XCTAssertEqual(highestY(middle), 1.5, accuracy: 0.01)
        let whole: [[HandPoint]] = HandLine.outline(line, startWidth: 2, endWidth: 4)
        XCTAssertEqual(highestY(whole), 2, accuracy: 0.01)
        XCTAssertEqual(lowestY(whole), -2, accuracy: 0.01)
    }

    func testAPartIsCutExactlyAtTheFraction() {
        let line: [HandPoint] = [point(0, 0), point(10, 0)]
        let part: [[HandPoint]] = HandLine.outline(line, startWidth: 2, endWidth: 2, from: 0.25, to: 0.5)
        XCTAssertEqual(part.count, 3, "disc, quad, disc")
        let xs: [Double] = part.joined().map { (p: HandPoint) -> Double in p.x }
        XCTAssertEqual(xs.min() ?? 0, 1.5, accuracy: 1e-9)
        XCTAssertEqual(xs.max() ?? 0, 6, accuracy: 1e-9)
    }

    func testHalfALineCoversLessAndAnEmptyPartNothing() {
        let samples: [HandPoint] = HandLine.samples([HandLine.bowed(point(0, 0), point(20, 5))])
        let half: [[HandPoint]] = HandLine.outline(samples, startWidth: 1, endWidth: 2, from: 0, to: 0.5)
        let whole: [[HandPoint]] = HandLine.outline(samples, startWidth: 1, endWidth: 2)
        XCTAssertGreaterThan(area(half), 0)
        XCTAssertLessThan(area(half), area(whole))
        XCTAssertTrue(HandLine.outline(samples, startWidth: 1, endWidth: 2, from: 0.4, to: 0.4).isEmpty)
        XCTAssertTrue(HandLine.outline(samples, startWidth: 1, endWidth: 2, from: 0.6, to: 0.4).isEmpty)
        XCTAssertTrue(HandLine.outline(samples, startWidth: 1, endWidth: 2, from: 0, to: .nan).isEmpty)
        XCTAssertTrue(HandLine.outline([], startWidth: 1, endWidth: 2).isEmpty)
        XCTAssertTrue(HandLine.outline([point(1, 1), point(1, 1)], startWidth: 1, endWidth: 2).isEmpty)
    }

    func testDotsAndPolygons() {
        let dot: [[HandPoint]] = HandLine.outline(HandShape.dot(center: point(5, 5), radius: 2))
        XCTAssertEqual(dot.count, 1)
        XCTAssertGreaterThanOrEqual(dot[0].count, 16)
        XCTAssertEqual(area(dot), 4 * Double.pi, accuracy: 0.2)
        let counterClockwise: [HandPoint] = [point(0, 0), point(0, 4), point(4, 0)]
        let polygon: [[HandPoint]] = HandLine.outline(HandShape.polygon(counterClockwise))
        XCTAssertEqual(area(polygon), 8, accuracy: 1e-12)
        XCTAssertTrue(HandLine.outline(HandShape.polygon([point(0, 0), point(1, 1)])).isEmpty)
    }
}
