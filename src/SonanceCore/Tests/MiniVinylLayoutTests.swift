import SonanceCore
import XCTest

final class MiniVinylLayoutTests: XCTestCase {
    /// A 393 x 852 pt screen: safe area below the Dynamic Island, above a 83 pt tab bar.
    private let layout = MiniVinylLayout(
        safeRect: LayoutRect(x: 0, y: 59, width: 393, height: 852 - 59 - 83), diameter: 72, margin: 12)

    private func assertPoint(
        _ point: DiscPoint, _ x: Double, _ y: Double, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(point.x, x, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(point.y, y, accuracy: 1e-9, file: file, line: line)
    }

    func testFreeAreaKeepsTheWholeDiscAndItsMarginInside() {
        let area = layout.freeArea
        XCTAssertEqual(area.minX, 48, accuracy: 1e-9)  // radius 36 + margin 12
        XCTAssertEqual(area.maxX, 393 - 48, accuracy: 1e-9)
        XCTAssertEqual(area.minY, 59 + 48, accuracy: 1e-9)
        XCTAssertEqual(area.maxY, 852 - 83 - 48, accuracy: 1e-9)
    }

    func testAnchorsAreTheCornersAndTheMiddleOfTheSideEdges() {
        assertPoint(layout.position(of: .topLeading), 48, 107)
        assertPoint(layout.position(of: .topTrailing), 345, 107)
        assertPoint(layout.position(of: .middleLeading), 48, (107 + 721) / 2)
        assertPoint(layout.position(of: .middleTrailing), 345, (107 + 721) / 2)
        assertPoint(layout.position(of: .bottomLeading), 48, 721)
        assertPoint(layout.position(of: .bottomTrailing), 345, 721)
        XCTAssertEqual(layout.anchors.count, 6)
        XCTAssertEqual(layout.anchors.map { $0.anchor }, MiniVinylAnchor.allCases)
        XCTAssertEqual(MiniVinylAnchor.corners.count, 4)
        XCTAssertFalse(MiniVinylAnchor.corners.contains(.middleLeading))
    }

    func testNearestAnchorWithoutVelocity() {
        let still = DiscPoint(x: 0, y: 0)
        XCTAssertEqual(layout.nearestAnchor(position: DiscPoint(x: 60, y: 120), velocity: still), .topLeading)
        XCTAssertEqual(layout.nearestAnchor(position: DiscPoint(x: 330, y: 700), velocity: still), .bottomTrailing)
        XCTAssertEqual(layout.nearestAnchor(position: DiscPoint(x: 100, y: 420), velocity: still), .middleLeading)
        XCTAssertEqual(layout.nearestAnchor(position: DiscPoint(x: 300, y: 400), velocity: still), .middleTrailing)
    }

    func testAFlickIsProjectedBeforeChoosingTheAnchor() {
        // Released near the top-left corner but flicked down-right at 1500 pt/s.
        let start = DiscPoint(x: 60, y: 130)
        XCTAssertEqual(layout.nearestAnchor(position: start, velocity: DiscPoint(x: 0, y: 0)), .topLeading)
        let flick = DiscPoint(x: 1_500, y: 1_500)
        XCTAssertEqual(layout.nearestAnchor(position: start, velocity: flick), .bottomTrailing)
        // A gentle push sideways only crosses to the other edge with enough speed.
        XCTAssertEqual(layout.nearestAnchor(position: start, velocity: DiscPoint(x: 200, y: 0)), .topLeading)
        XCTAssertEqual(layout.nearestAnchor(position: start, velocity: DiscPoint(x: 800, y: 0)), .topTrailing)
        // Zero projection time ignores the velocity.
        XCTAssertEqual(layout.nearestAnchor(position: start, velocity: flick, projectionTime: 0), .topLeading)
    }

    func testProjectionTimeMatchesTheUIKitDecelerationFormula() {
        XCTAssertEqual(MiniVinylLayout.defaultProjectionTime, 0.998 / (1_000 * 0.002), accuracy: 1e-9)
        XCTAssertEqual(MiniVinylLayout.projectionTime(decelerationRate: 0.99), 0.99 / 10, accuracy: 1e-9)
        XCTAssertEqual(MiniVinylLayout.projectionTime(decelerationRate: 1), 0)
        XCTAssertEqual(MiniVinylLayout.projectionTime(decelerationRate: 0), 0)
    }

    func testProjectionStaysInsideAndIgnoresNonFiniteVelocity() {
        let projected = layout.projected(
            position: DiscPoint(x: 200, y: 400), velocity: DiscPoint(x: -10_000, y: 10_000), projectionTime: 0.5)
        assertPoint(projected, 48, 721)
        let safe = layout.projected(
            position: DiscPoint(x: 200, y: 400), velocity: DiscPoint(x: .nan, y: .infinity), projectionTime: 0.5)
        assertPoint(safe, 200, 400)
    }

    func testClampKeepsTheDiscInsideTheSafeRect() {
        assertPoint(layout.clamp(position: DiscPoint(x: -100, y: 2_000)), 48, 721)
        assertPoint(layout.clamp(position: DiscPoint(x: 1_000, y: 0)), 345, 107)
        assertPoint(layout.clamp(position: DiscPoint(x: 200, y: 300)), 200, 300)
        let rect = layout.discRect(center: layout.clamp(position: DiscPoint(x: -100, y: -100)))
        XCTAssertGreaterThanOrEqual(rect.minX, layout.safeRect.minX)
        XCTAssertGreaterThanOrEqual(rect.minY, layout.safeRect.minY)
        XCTAssertEqual(rect.width, 72)
    }

    func testNormalizedRoundTripAndSurvivesASafeRectChange() {
        let point = DiscPoint(x: 345, y: 721)
        let normalized = layout.normalized(position: point)
        assertPoint(normalized, 1, 1)
        assertPoint(layout.position(normalized: normalized), 345, 721)
        let middle = layout.normalized(position: DiscPoint(x: 196.5, y: 414))
        assertPoint(middle, 0.5, 0.5)

        // A taller tab bar: the bottom-right corner stays the bottom-right corner.
        let taller = MiniVinylLayout(
            safeRect: LayoutRect(x: 0, y: 59, width: 393, height: 852 - 59 - 120), diameter: 72, margin: 12)
        assertPoint(taller.position(normalized: normalized), 345, 852 - 120 - 48)
        XCTAssertEqual(taller.nearestAnchor(position: taller.position(normalized: normalized)), .bottomTrailing)
    }

    func testNormalizedInputIsClamped() {
        assertPoint(layout.position(normalized: DiscPoint(x: -3, y: 7)), 48, 721)
        assertPoint(layout.position(normalized: DiscPoint(x: .nan, y: 0)), 196.5, 107)
        assertPoint(layout.normalized(position: DiscPoint(x: -500, y: 5_000)), 0, 1)
    }

    func testATooSmallSafeRectCollapsesToItsMiddle() {
        let tiny = MiniVinylLayout(safeRect: LayoutRect(x: 10, y: 20, width: 80, height: 400), diameter: 72, margin: 12)
        let area = tiny.freeArea
        XCTAssertEqual(area.width, 0)
        XCTAssertEqual(area.minX, 50, accuracy: 1e-9)
        assertPoint(tiny.clamp(position: DiscPoint(x: 0, y: 0)), 50, 68)
        XCTAssertEqual(tiny.normalized(position: DiscPoint(x: 0, y: 0)).x, 0.5)
        assertPoint(tiny.position(of: .topTrailing), 50, 68)
    }
}
