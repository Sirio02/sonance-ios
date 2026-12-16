import SonanceCore
import XCTest

final class MiniVinylQuickActionsTests: XCTestCase {
    /// A 393 x 852 pt iPhone: mini area under the top reserve, above the tab bar.
    private let area = LayoutRect(x: 0, y: 155, width: 393, height: 545)
    private let button: Double = 48

    private func distance(_ a: DiscPoint, _ b: DiscPoint) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    private func centers() -> [(DiscPoint, Double)] {
        var result: [(DiscPoint, Double)] = []
        for size in MiniVinylSize.allCases {
            let layout = MiniVinylLayout(safeRect: area, diameter: size.diameter, margin: 12)
            for anchor in MiniVinylAnchor.allCases {
                result.append((layout.position(of: anchor), size.diameter))
            }
            for edge in MiniVinylEdge.allCases {
                for y in [0.0, 0.5, 1.0] {
                    result.append((layout.parkedPosition(edge: edge, normalizedY: y), size.diameter))
                }
            }
        }
        return result
    }

    func testButtonsStayInsideTheAreaClearOfTheDiscAndOfEachOther() {
        for (center, diameter) in centers() {
            let arc = MiniVinylQuickActionPlacement.arc(
                center: center, discDiameter: diameter, area: area, buttonDiameter: button)
            let points = MiniVinylQuickAction.allCases.map { arc.point(for: $0) }
            for point in points {
                XCTAssertGreaterThanOrEqual(point.x, area.minX + button / 2 - 1e-9, "\(center)")
                XCTAssertLessThanOrEqual(point.x, area.maxX - button / 2 + 1e-9, "\(center)")
                XCTAssertGreaterThanOrEqual(point.y, area.minY + button / 2 - 1e-9, "\(center)")
                XCTAssertLessThanOrEqual(point.y, area.maxY - button / 2 + 1e-9, "\(center)")
                XCTAssertGreaterThanOrEqual(distance(point, center), diameter / 2 + button / 2, "\(center)")
            }
            for i in 0..<points.count {
                for j in (i + 1)..<points.count {
                    XCTAssertGreaterThanOrEqual(distance(points[i], points[j]), button, "\(center)")
                }
            }
        }
    }

    func testPreviousComesFirstInReadingOrder() {
        // Bottom-trailing disc: the arc opens up-left; previous is the left / upper end.
        let layout = MiniVinylLayout(safeRect: area, diameter: 72, margin: 12)
        let corner = MiniVinylQuickActionPlacement.arc(
            center: layout.position(of: .bottomTrailing), discDiameter: 72, area: area)
        XCTAssertLessThan(corner.previous.x, corner.next.x)
        // Parked on the trailing edge, mid-height: a vertical arc, previous on top.
        let parked = MiniVinylQuickActionPlacement.arc(
            center: layout.parkedPosition(edge: .trailing, normalizedY: 0.5), discDiameter: 72, area: area)
        XCTAssertLessThan(parked.previous.y, parked.next.y)
        XCTAssertLessThan(parked.queue.x, layout.parkedPosition(edge: .trailing, normalizedY: 0.5).x)
    }

    func testDiscAtTheMiddleOpensUpward() {
        let center = DiscPoint(x: area.midX, y: area.midY)
        let arc = MiniVinylQuickActionPlacement.arc(center: center, discDiameter: 72, area: area)
        XCTAssertEqual(arc.queue.x, center.x, accuracy: 1e-9)
        XCTAssertLessThan(arc.queue.y, center.y)
        XCTAssertLessThan(arc.previous.x, arc.next.x)
    }

    func testNonFiniteInputGivesTheMiddle() {
        let arc = MiniVinylQuickActionPlacement.arc(
            center: DiscPoint(x: .nan, y: 0), discDiameter: 72, area: area)
        XCTAssertEqual(arc.queue, DiscPoint(x: area.midX, y: area.midY))
        XCTAssertEqual(arc.previous, arc.next)
    }
}
