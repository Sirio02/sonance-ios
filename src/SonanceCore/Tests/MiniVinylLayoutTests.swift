import SonanceCore
import XCTest

final class MiniVinylLayoutTests: XCTestCase {
    private func assertPoint(
        _ point: DiscPoint, _ x: Double, _ y: Double, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(point.x, x, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(point.y, y, accuracy: 1e-9, file: file, line: line)
    }

    private let window = LayoutRect(x: 0, y: 0, width: 390, height: 844)

    /// 390 x 844 with a home indicator: the bar's bottom edge is 34 - 8 = 26 pt from the bottom of the screen.
    func testTheDiscRestsInTheMiddleOfTheWell() {
        assertPoint(MiniVinylLayout.restingCenter(in: window, safeBottom: 34), 339, 783)
        XCTAssertEqual(
            MiniVinylLayout.well(in: window, safeBottom: 34), LayoutRect(x: 304, y: 748, width: 70, height: 70))
        XCTAssertEqual(MiniVinylLayout.diameter, 54)
    }

    func testTheCapsuleIsBesideTheWellAtTheSameHeight() {
        let capsule: LayoutRect = MiniVinylLayout.capsule(in: window, safeBottom: 34)
        let well: LayoutRect = MiniVinylLayout.well(in: window, safeBottom: 34)
        XCTAssertEqual(capsule, LayoutRect(x: 16, y: 748, width: 278, height: 70))
        XCTAssertEqual(well.minX - capsule.maxX, TabBarMetrics.gap, accuracy: 1e-9)
        XCTAssertEqual(capsule.midY, well.midY, accuracy: 1e-9)
    }

    /// A phone with a home button: no safe area to go into, the bar keeps 12 pt from the edge.
    func testWithoutABottomSafeAreaTheBarKeepsItsMinimum() {
        let small = LayoutRect(x: 0, y: 0, width: 375, height: 667)
        XCTAssertEqual(MiniVinylLayout.barBottomGap(safeBottom: 0), 12, accuracy: 1e-9)
        XCTAssertEqual(MiniVinylLayout.barBottomGap(safeBottom: 19), 12, accuracy: 1e-9)
        assertPoint(MiniVinylLayout.restingCenter(in: small, safeBottom: 0), 324, 620)
        XCTAssertEqual(MiniVinylLayout.capsule(in: small, safeBottom: 0).maxY, 667 - 12, accuracy: 1e-9)
    }

    func testAPageEndsWhereTheBarBegins() {
        XCTAssertEqual(MiniVinylLayout.pageInset(safeBottom: 34), 96, accuracy: 1e-9)
        XCTAssertEqual(MiniVinylLayout.pageInset(safeBottom: 0), 82, accuracy: 1e-9)
        let capsule: LayoutRect = MiniVinylLayout.capsule(in: window, safeBottom: 34)
        XCTAssertEqual(window.maxY - MiniVinylLayout.pageInset(safeBottom: 34), capsule.minY, accuracy: 1e-9)
    }

    func testContentEndsAboveTheFade() {
        let capsule: LayoutRect = MiniVinylLayout.capsule(in: window, safeBottom: 34)
        let end: Double = window.maxY - MiniVinylLayout.contentInset(safeBottom: 34)
        XCTAssertEqual(capsule.minY - end, TabBarMetrics.contentGap, accuracy: 1e-9)
        XCTAssertGreaterThanOrEqual(TabBarMetrics.contentGap, 16)
        XCTAssertGreaterThanOrEqual(TabBarMetrics.fadeAtBarTop, 0.8)
        XCTAssertLessThanOrEqual(TabBarMetrics.fadeOpaqueAfter, TabBarMetrics.capsuleHeight / 4)
    }

    func testTheWindowsOriginMovesEverything() {
        let moved = LayoutRect(x: 10, y: 20, width: 390, height: 844)
        assertPoint(MiniVinylLayout.restingCenter(in: moved, safeBottom: 34), 349, 803)
        XCTAssertEqual(MiniVinylLayout.capsule(in: moved, safeBottom: 34).minX, 26, accuracy: 1e-9)
    }

    /// Before the window has a size nothing is negative.
    func testAnEmptyWindowGivesNoCapsule() {
        let empty = LayoutRect(x: 0, y: 0, width: 0, height: 0)
        XCTAssertEqual(MiniVinylLayout.capsule(in: empty, safeBottom: 0).width, 0)
        XCTAssertEqual(MiniVinylLayout.quickActionArea(in: empty, safeTop: 47, safeBottom: 34).height, 0)
    }

    func testTheQuickActionsStayAboveTheBarAndOffTheEdges() {
        XCTAssertEqual(
            MiniVinylLayout.quickActionArea(in: window, safeTop: 47, safeBottom: 34),
            LayoutRect(x: 8, y: 47, width: 374, height: 844 - 47 - 96 - 8))
    }
}
