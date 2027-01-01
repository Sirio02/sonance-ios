import SonanceCore
import XCTest

final class LayoutTokensTests: XCTestCase {
    func testTheProgressRunsBetweenTheDiscAndTheEdgeOfTheWell() {
        let half: Double = GlyphLibrary.progressArc.endWidth / 2
        XCTAssertLessThanOrEqual(TabBarMetrics.arcRadius + half, TabBarMetrics.wellDiameter / 2)
        XCTAssertGreaterThan(TabBarMetrics.arcRadius - half, TabBarMetrics.discDiameter / 2)
    }

    func testTheCapsuleEndsWhereTheWellBegins() {
        XCTAssertEqual(TabBarMetrics.sideMargin + TabBarMetrics.wellDiameter + TabBarMetrics.gap, 96)
        XCTAssertEqual(TabBarMetrics.capsuleHeight, TabBarMetrics.wellDiameter)
    }

    func testAPageStartsWhereTheCapsuleDoes() {
        XCTAssertEqual(PageMetrics.margin, TabBarMetrics.sideMargin)
    }

    func testTheUnderlineHasItsLength() {
        let samples: [HandPoint] = HandLine.samples(GlyphLibrary.tabUnderline.spans)
        XCTAssertEqual(HandLine.length(samples), TabBarMetrics.underlineLength, accuracy: 0.1)
    }
}
