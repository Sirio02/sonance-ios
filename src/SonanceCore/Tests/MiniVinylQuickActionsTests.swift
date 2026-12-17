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

    // MARK: Hit test

    /// Three buttons in a row, 58 pt apart (button 48 + spacing 10), as the arc spaces them.
    private let row = MiniVinylQuickActionPlacement(
        previous: DiscPoint(x: 100, y: 300), queue: DiscPoint(x: 158, y: 300), next: DiscPoint(x: 216, y: 300))

    func testHitAtTheCenterOfEachButton() {
        for action in MiniVinylQuickAction.allCases {
            XCTAssertEqual(row.action(at: row.point(for: action)), action)
        }
    }

    func testHitAtTheEdgeOfTheRadius() {
        XCTAssertEqual(row.action(at: DiscPoint(x: 158, y: 300 - 32), hitRadius: 32), .queue)
        XCTAssertNil(row.action(at: DiscPoint(x: 158, y: 300 - 32.5), hitRadius: 32))
        XCTAssertEqual(row.action(at: DiscPoint(x: 216 + 31, y: 300)), .next)
    }

    func testBetweenTwoButtonsTheNearestWins() {
        XCTAssertEqual(row.action(at: DiscPoint(x: 130, y: 300)), .queue)
        XCTAssertEqual(row.action(at: DiscPoint(x: 128, y: 300)), .previous)
        // The exact middle: the first in reading order.
        XCTAssertEqual(row.action(at: DiscPoint(x: 129, y: 300)), .previous)
        // Between them but off the row, outside both radii.
        XCTAssertNil(row.action(at: DiscPoint(x: 129, y: 300 + 20)))
    }

    func testFarAwayAndInvalidInputHitNothing() {
        XCTAssertNil(row.action(at: DiscPoint(x: 0, y: 0)))
        XCTAssertNil(row.action(at: DiscPoint(x: 158, y: 400)))
        XCTAssertNil(row.action(at: DiscPoint(x: .nan, y: 300)))
        XCTAssertNil(row.action(at: DiscPoint(x: 158, y: 300), hitRadius: 0))
    }

    func testTheRealArcButtonsAreHitAndTheDiscIsNot() {
        let layout = MiniVinylLayout(safeRect: area, diameter: 72, margin: 12)
        let center = layout.position(of: .bottomTrailing)
        let arc = MiniVinylQuickActionPlacement.arc(center: center, discDiameter: 80, area: area)
        for action in MiniVinylQuickAction.allCases {
            XCTAssertEqual(arc.action(at: arc.point(for: action)), action)
        }
        XCTAssertNil(arc.action(at: center))
    }

    // MARK: Press state machine

    private let still = DiscPoint(x: 0, y: 0)

    func testQuickReleaseIsAPendingTapThatExpires() {
        var press = MiniVinylPress()
        XCTAssertFalse(press.touchDown(at: 10))
        XCTAssertEqual(press.touchUp(translation: DiscPoint(x: 2, y: 2), over: nil, at: 10.1), .tap)
        XCTAssertEqual(press.mode, .idle)
        // A cancel after a handled release (the gesture state resetting) keeps the pending tap.
        XCTAssertEqual(press.cancel(), .idle)
        XCTAssertFalse(press.pendingTapExpired(endedAt: 10.2))
        XCTAssertTrue(press.pendingTapExpired(endedAt: 10.1))
        XCTAssertFalse(press.pendingTapExpired(endedAt: 10.1))
    }

    func testSecondQuickTapWithinTheIntervalIsADoubleTap() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 10)
        XCTAssertEqual(press.touchUp(translation: still, over: nil, at: 10.08), .tap)
        XCTAssertFalse(press.touchDown(at: 10.25))
        XCTAssertFalse(press.pendingTapExpired(endedAt: 10.08), "the first tap is consumed by the second press")
        XCTAssertEqual(press.touchUp(translation: still, over: nil, at: 10.33), .doubleTap)
    }

    func testLateSecondPressPerformsTheFirstTapAndIsANewTap() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 10)
        XCTAssertEqual(press.touchUp(translation: still, over: nil, at: 10.1), .tap)
        XCTAssertTrue(press.touchDown(at: 10.5))
        XCTAssertEqual(press.touchUp(translation: still, over: nil, at: 10.6), .tap)
    }

    func testMovePastTheSlopBeforeTheHoldMovesTheDisc() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 0)
        XCTAssertFalse(press.movesDisc(translation: DiscPoint(x: 3, y: 2)))
        XCTAssertFalse(press.moved(translation: DiscPoint(x: 3, y: 2), over: nil))
        XCTAssertTrue(press.movesDisc(translation: DiscPoint(x: 4, y: 2)))
        XCTAssertTrue(press.moved(translation: DiscPoint(x: 4, y: 2), over: nil))
        XCTAssertFalse(press.moved(translation: DiscPoint(x: 1, y: 0), over: nil), "begins once")
        XCTAssertTrue(press.movesDisc(translation: DiscPoint(x: 1, y: 0)), "back under the slop: still moving")
        XCTAssertFalse(press.holdElapsed(press: press.pressID), "no menu once the disc moves")
        XCTAssertEqual(press.touchUp(translation: DiscPoint(x: 80, y: 0), over: nil, at: 1), .settle)
    }

    func testAMoveFirstSeenAtReleaseStillSettles() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 0)
        XCTAssertEqual(press.touchUp(translation: DiscPoint(x: 30, y: 0), over: nil, at: 0.2), .settle)
    }

    func testHoldThenSlideOntoAnActionPerformsIt() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 0)
        _ = press.moved(translation: DiscPoint(x: 1, y: 1), over: nil)
        XCTAssertTrue(press.holdElapsed(press: press.pressID))
        XCTAssertEqual(press.mode, .menu)
        XCTAssertFalse(press.movesDisc(translation: DiscPoint(x: 60, y: 0)))
        // Over a button without having moved yet: not highlighted.
        _ = press.moved(translation: DiscPoint(x: 2, y: 1), over: .queue)
        XCTAssertNil(press.highlighted)
        _ = press.moved(translation: DiscPoint(x: -40, y: -30), over: .previous)
        XCTAssertEqual(press.highlighted, .previous)
        _ = press.moved(translation: DiscPoint(x: -10, y: -60), over: nil)
        XCTAssertNil(press.highlighted)
        _ = press.moved(translation: DiscPoint(x: 0, y: -70), over: .queue)
        XCTAssertEqual(press.highlighted, .queue)
        XCTAssertEqual(press.touchUp(translation: DiscPoint(x: 0, y: -70), over: .queue, at: 1.4), .perform(.queue))
        XCTAssertNil(press.highlighted)
        XCTAssertEqual(press.mode, .idle)
    }

    func testHoldReleasedInPlaceKeepsTheMenuAndMovedAwayClosesIt() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 0)
        XCTAssertTrue(press.holdElapsed(press: press.pressID))
        XCTAssertEqual(press.touchUp(translation: DiscPoint(x: 3, y: 0), over: .next, at: 0.9), .keepMenu)

        _ = press.touchDown(at: 5)
        XCTAssertTrue(press.holdElapsed(press: press.pressID))
        _ = press.moved(translation: DiscPoint(x: 30, y: 30), over: nil)
        XCTAssertEqual(press.touchUp(translation: DiscPoint(x: 30, y: 30), over: nil, at: 6), .closeMenu)
    }

    func testStaleOrLateHoldTimers() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 0)
        let first = press.pressID
        XCTAssertEqual(press.touchUp(translation: still, over: nil, at: 0.1), .tap)
        _ = press.touchDown(at: 2)
        XCTAssertFalse(press.holdElapsed(press: first), "a timer of an older press")
        // The current press's timer has not run yet at release: a still hold, the menu opens and stays.
        XCTAssertEqual(press.touchUp(translation: still, over: nil, at: 2.5), .keepMenu)
    }

    func testCancelReportsTheInterruptedMode() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 0)
        _ = press.moved(translation: DiscPoint(x: 10, y: 0), over: nil)
        XCTAssertEqual(press.cancel(), .moving)
        XCTAssertEqual(press.mode, .idle)
        _ = press.touchDown(at: 3)
        _ = press.holdElapsed(press: press.pressID)
        XCTAssertEqual(press.cancel(), .menu)
        XCTAssertEqual(press.touchUp(translation: still, over: nil, at: 4), .ignored)
    }
}
