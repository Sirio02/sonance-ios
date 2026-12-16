import SonanceCore
import XCTest

final class MiniVinylPlacementTests: XCTestCase {
    /// The screen of `MiniVinylLayoutTests`: 393 x 852 pt, safe area below the Dynamic Island, above a 83 pt tab bar.
    private let safe = LayoutRect(x: 0, y: 59, width: 393, height: 852 - 59 - 83)
    private var layout: MiniVinylLayout { MiniVinylLayout(safeRect: safe, diameter: 72, margin: 12) }

    private func assertPoint(
        _ point: DiscPoint, _ x: Double, _ y: Double, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(point.x, x, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(point.y, y, accuracy: 1e-9, file: file, line: line)
    }

    func testSizes() {
        XCTAssertEqual(MiniVinylSize.allCases.map { $0.diameter }, [64, 72, 88])
        XCTAssertEqual(MiniVinylSize.default, .medium)
        XCTAssertEqual(MiniVinylSize(rawValue: "large"), .large)
    }

    func testDragAreaReachesTheSideEdgesOnly() {
        let area = layout.dragArea
        XCTAssertEqual(area.minX, 0, accuracy: 1e-9)
        XCTAssertEqual(area.maxX, 393, accuracy: 1e-9)
        XCTAssertEqual(area.minY, 107, accuracy: 1e-9)
        XCTAssertEqual(area.maxY, 721, accuracy: 1e-9)
        assertPoint(layout.clampForDrag(position: DiscPoint(x: -50, y: 900)), 0, 721)
        assertPoint(layout.clampForDrag(position: DiscPoint(x: .nan, y: 300)), 196.5, 300)
    }

    func testParkedPositionIsOnTheSafeEdge() {
        assertPoint(layout.parkedPosition(edge: .leading, normalizedY: 1), 0, 721)
        assertPoint(layout.parkedPosition(edge: .trailing, normalizedY: 0), 393, 107)
        assertPoint(layout.parkedPosition(edge: .trailing, normalizedY: .nan), 393, 414)
    }

    func testPushingPastTheFreeAreaParks() {
        let still = DiscPoint(x: 0, y: 0)
        XCTAssertEqual(layout.parkingEdge(position: DiscPoint(x: 12, y: 400), velocity: still), .leading)
        XCTAssertNil(layout.parkingEdge(position: DiscPoint(x: 13, y: 400), velocity: still))
        XCTAssertEqual(layout.parkingEdge(position: DiscPoint(x: 381, y: 400), velocity: still), .trailing)
        XCTAssertNil(layout.parkingEdge(position: DiscPoint(x: 380, y: 400), velocity: still))
    }

    func testOnlyAHardHorizontalThrowParks() {
        let corner = DiscPoint(x: 345, y: 721)
        // 345 - 1500 * 0.5 = -405, past -393.
        XCTAssertEqual(
            layout.parkingEdge(position: corner, velocity: DiscPoint(x: -1_500, y: 0), projectionTime: 0.5), .leading)
        // A normal throw to the other corner snaps.
        XCTAssertNil(layout.parkingEdge(position: corner, velocity: DiscPoint(x: -1_000, y: 0), projectionTime: 0.5))
        // Diagonal: not horizontal enough.
        XCTAssertNil(
            layout.parkingEdge(position: corner, velocity: DiscPoint(x: -1_500, y: -800), projectionTime: 0.5))
        XCTAssertNil(layout.parkingEdge(position: corner, velocity: DiscPoint(x: -1_500, y: 0), projectionTime: 0))
        XCTAssertEqual(
            layout.parkingEdge(
                position: DiscPoint(x: 48, y: 400), velocity: DiscPoint(x: 1_700, y: 100), projectionTime: 0.5),
            .trailing)
        XCTAssertNil(layout.parkingEdge(position: DiscPoint(x: .nan, y: 400)))
    }

    func testACollapsedAxisNeverParks() {
        let tiny = MiniVinylLayout(safeRect: LayoutRect(x: 10, y: 20, width: 80, height: 400), diameter: 72, margin: 12)
        XCTAssertNil(tiny.parkingEdge(position: DiscPoint(x: -100, y: 100)))
        XCTAssertEqual(tiny.dragArea, tiny.freeArea)
    }

    func testUnparkReturnsToTheNearestAnchorOnItsSide() {
        XCTAssertEqual(layout.unparkAnchor(edge: .leading, normalizedY: 0.9), .bottomLeading)
        XCTAssertEqual(layout.unparkAnchor(edge: .trailing, normalizedY: 0.4), .middleTrailing)
        XCTAssertEqual(layout.unparkAnchor(edge: .trailing, normalizedY: 0.1), .topTrailing)
        XCTAssertEqual(layout.unparkAnchor(edge: .leading, normalizedY: .nan), .middleLeading)
    }

    func testClearanceAtTheBottomAndTopAnchors() {
        // Bottom corners: disc top - outset = 721 - 36 - 12 = 673; safe bottom 769 - 673 = 96.
        XCTAssertEqual(layout.clearance(center: layout.position(of: .bottomTrailing), outset: 12),
                       MiniVinylClearance(top: 0, bottom: 96))
        XCTAssertEqual(layout.clearance(center: layout.position(of: .bottomLeading), outset: 12),
                       MiniVinylClearance(top: 0, bottom: 96))
        // Top corners: 107 + 48 - 59 = 96.
        XCTAssertEqual(layout.clearance(center: layout.position(of: .topLeading), outset: 12),
                       MiniVinylClearance(top: 96, bottom: 0))
        XCTAssertEqual(layout.clearance(center: layout.position(of: .middleTrailing), outset: 12), .zero)
        // Inside the top band but lower: 200 + 48 - 59.
        XCTAssertEqual(layout.clearance(center: DiscPoint(x: 345, y: 200), outset: 12),
                       MiniVinylClearance(top: 189, bottom: 0))
        // A parked disc keeps the clearance of its height.
        XCTAssertEqual(layout.clearance(center: layout.parkedPosition(edge: .trailing, normalizedY: 1), outset: 12),
                       MiniVinylClearance(top: 0, bottom: 96))
    }

    func testClearanceGrowsWithTheSize() {
        let small = MiniVinylLayout(safeRect: safe, diameter: MiniVinylSize.small.diameter, margin: 12)
        let large = MiniVinylLayout(safeRect: safe, diameter: MiniVinylSize.large.diameter, margin: 12)
        // S: free bottom 769 - 44 = 725, disc top 725 - 32 - 12 = 681 -> 88. L: 713 - 44 - 12 = 657 -> 112.
        XCTAssertEqual(small.clearance(center: small.position(of: .bottomTrailing), outset: 12).bottom, 88, accuracy: 1e-9)
        XCTAssertEqual(large.clearance(center: large.position(of: .bottomTrailing), outset: 12).bottom, 112, accuracy: 1e-9)
    }

    func testClearanceIgnoresNonFiniteInput() {
        XCTAssertEqual(layout.clearance(center: DiscPoint(x: 0, y: .nan), outset: 12), .zero)
        XCTAssertEqual(layout.clearance(center: layout.position(of: .bottomTrailing), outset: .infinity).bottom, 84,
                       accuracy: 1e-9)
    }
}
