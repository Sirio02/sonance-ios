import SonanceCore
import XCTest

/// The numbers of docs/DESIGN.md "Brand"; the icon script in `tools/brand/` carries the same ones.
final class BrandMarkGeometryTests: XCTestCase {
    private func fromCentre(_ point: HandPoint) -> Double { HandLine.length([point, BrandMarkGeometry.center]) }

    func testTheConstants() {
        XCTAssertEqual(BrandMarkGeometry.grid, 1024)
        XCTAssertEqual(BrandMarkGeometry.evenCenterX, 493)
        XCTAssertEqual(BrandMarkGeometry.oddCenterX, 531)
        XCTAssertEqual(BrandMarkGeometry.innerRadius, 165)
        XCTAssertEqual(BrandMarkGeometry.radiusStep, 38)
        XCTAssertEqual(BrandMarkGeometry.halfTurns, 8)
        XCTAssertEqual(BrandMarkGeometry.grooveStartWidth, 8.5)
        XCTAssertEqual(BrandMarkGeometry.grooveEndWidth, 30)
        XCTAssertEqual(BrandMarkGeometry.ringStartWidth, 16)
        XCTAssertEqual(BrandMarkGeometry.ringEndWidth, 34)
    }

    func testTheGrooveWindsFromTheEastTowardTheCentre() throws {
        let groove: [HandPoint] = BrandMarkGeometry.groove
        XCTAssertEqual(groove.count, 8 * 48 + 1)
        let first: HandPoint = try XCTUnwrap(groove.first)
        let last: HandPoint = try XCTUnwrap(groove.last)
        XCTAssertEqual(first.x, 962, accuracy: 1e-9)
        XCTAssertEqual(first.y, 512, accuracy: 1e-9)
        XCTAssertEqual(last.x, 658, accuracy: 1e-9)
        XCTAssertEqual(last.y, 512, accuracy: 1e-9)
        XCTAssertLessThan(groove[24].y, 512, "counter-clockwise on screen: the first half turn goes over the top")
        for turn in 1...8 {
            let before: Double = fromCentre(groove[(turn - 1) * 48])
            let after: Double = fromCentre(groove[turn * 48])
            XCTAssertEqual(before - after, 38, accuracy: 1e-6, "half turn \(turn)")
        }
    }

    func testTheRingShrinksAndOverlapsItself() throws {
        let ring: [HandPoint] = BrandMarkGeometry.ring
        XCTAssertEqual(ring.count, 50 * 8 + 1)
        XCTAssertEqual(fromCentre(try XCTUnwrap(ring.first)), 104, accuracy: 1e-6)
        XCTAssertEqual(fromCentre(try XCTUnwrap(ring.last)), 87.36, accuracy: 0.1)
    }

    func testTheDotIsSmall() {
        XCTAssertEqual(BrandMarkGeometry.dot.count, 64)
        XCTAssertGreaterThan(HandLine.signedArea(BrandMarkGeometry.dot), 0)
        for point in BrandMarkGeometry.dot {
            XCTAssertLessThan(HandLine.length([point, BrandMarkGeometry.dotCenter]), 26)
        }
    }

    func testOutlinesStayOnTheGridAndCanBeDrawnInPart() {
        let whole: [[HandPoint]] = BrandMarkGeometry.grooveOutline() + BrandMarkGeometry.ringOutline()
        for polygon in whole {
            XCTAssertGreaterThan(HandLine.signedArea(polygon), 0)
            for corner in polygon {
                XCTAssertTrue((0...1024).contains(corner.x) && (0...1024).contains(corner.y))
            }
        }
        XCTAssertLessThan(BrandMarkGeometry.grooveOutline(to: 0.5).count, BrandMarkGeometry.grooveOutline().count)
        XCTAssertLessThan(BrandMarkGeometry.ringOutline(from: 0.5).count, BrandMarkGeometry.ringOutline().count)
        XCTAssertTrue(BrandMarkGeometry.ringOutline(from: 0, to: 0).isEmpty)
    }
}
