import SonanceCore
import XCTest

final class ListeningBarShapeTests: XCTestCase {
    private let widths: [Double] = [1, 6.8, 9, 12, 17.5, 25.7, 36]
    private let heights: [Double] = [0.4, 3, 18, 60, 160]

    private func each(_ check: (_ width: Double, _ height: Double, _ variant: Int, _ points: [HandPoint]) -> Void) {
        for width: Double in widths {
            for height: Double in heights {
                for variant: Int in 0..<ListeningBarShape.variants {
                    check(width, height, variant,
                          ListeningBarShape.outline(width: width, height: height, variant: variant))
                }
            }
        }
    }

    /// The top is the value and the foot is the axis, whatever the drawing.
    func testTheHeightIsExact() {
        each { (width: Double, height: Double, variant: Int, points: [HandPoint]) -> Void in
            let ys: [Double] = points.map { (p: HandPoint) -> Double in p.y }
            XCTAssertEqual(ys.min() ?? -1, 0, accuracy: 1e-9, "\(width) \(height) \(variant)")
            XCTAssertEqual(ys.max() ?? -1, height, accuracy: 1e-9, "\(width) \(height) \(variant)")
            XCTAssertEqual(points.first?.y ?? -1, height, accuracy: 1e-9)
            XCTAssertEqual(points.last?.y ?? -1, height, accuracy: 1e-9)
        }
    }

    func testABarStaysInItsColumn() {
        each { (width: Double, height: Double, variant: Int, points: [HandPoint]) -> Void in
            for point: HandPoint in points {
                XCTAssertGreaterThanOrEqual(point.x, -1e-9, "\(width) \(height) \(variant)")
                XCTAssertLessThanOrEqual(point.x, width + 1e-9, "\(width) \(height) \(variant)")
            }
        }
    }

    /// Below the round top a flank is never further than the drift from the side of its column.
    func testTheFlanksDriftByAPointAtMost() {
        each { (width: Double, height: Double, variant: Int, points: [HandPoint]) -> Void in
            for point: HandPoint in points where point.y >= height * 0.6 {
                let away: Double = min(point.x, width - point.x)
                XCTAssertLessThanOrEqual(away, ListeningBarShape.drift + 1e-9, "\(width) \(height) \(variant)")
            }
        }
    }

    func testANarrowBarIsPlainlyRounded() {
        for width: Double in [1, 6.8, ListeningBarShape.plainUpTo] {
            let first: [HandPoint] = ListeningBarShape.outline(width: width, height: 50, variant: 0)
            for variant: Int in 1..<ListeningBarShape.variants {
                XCTAssertEqual(ListeningBarShape.outline(width: width, height: 50, variant: variant), first)
            }
            let count: Int = first.count
            for index: Int in 0..<count {
                let mirrored: HandPoint = first[count - 1 - index]
                XCTAssertEqual(first[index].x, width - mirrored.x, accuracy: 1e-9)
                XCTAssertEqual(first[index].y, mirrored.y, accuracy: 1e-9)
            }
        }
    }

    func testAWideBarHasADrawingOfItsOwnPerPlace() {
        for variant: Int in 0..<ListeningBarShape.variants {
            let points: [HandPoint] = ListeningBarShape.outline(width: 26, height: 80, variant: variant)
            XCTAssertEqual(ListeningBarShape.outline(width: 26, height: 80, variant: variant), points)
            XCTAssertEqual(
                ListeningBarShape.outline(width: 26, height: 80, variant: variant + ListeningBarShape.variants), points)
            XCTAssertNotEqual(ListeningBarShape.outline(width: 26, height: 80, variant: variant + 1), points)
        }
        XCTAssertFalse(ListeningBarShape.outline(width: 26, height: 80, variant: -1).isEmpty)
    }

    /// The same value fills almost the same surface: no bar looks heavier than its neighbour.
    func testTheDrawingsWeighTheSame() {
        let areas: [Double] = (0..<ListeningBarShape.variants).map { (variant: Int) -> Double in
            HandLine.signedArea(ListeningBarShape.outline(width: 26, height: 80, variant: variant)) / (26 * 80)
        }
        XCTAssertGreaterThan(areas.min() ?? 0, 0.9)
        XCTAssertLessThan((areas.max() ?? 1) - (areas.min() ?? 0), 0.02)
    }

    func testAZeroIsNothing() {
        XCTAssertTrue(ListeningBarShape.outline(width: 26, height: 0, variant: 0).isEmpty)
        XCTAssertTrue(ListeningBarShape.outline(width: 0, height: 10, variant: 0).isEmpty)
        XCTAssertTrue(ListeningBarShape.outline(width: Double.nan, height: 10, variant: 0).isEmpty)
        XCTAssertTrue(ListeningBarShape.outline(width: 26, height: Double.infinity, variant: 0).isEmpty)
    }
}
