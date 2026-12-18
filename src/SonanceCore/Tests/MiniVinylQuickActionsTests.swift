import SonanceCore
import XCTest

final class MiniVinylQuickActionsTests: XCTestCase {
    /// A 393 x 852 pt iPhone: mini area under the top reserve, above the tab bar.
    private let area = LayoutRect(x: 0, y: 155, width: 393, height: 545)
    private let button: Double = 48

    /// Areas to cover: the one above, then the real safe rects (148 pt reserved at the top, 80 pt above the tab bar)
    /// of a 393 x 852 and of a 375 x 667 pt screen.
    private let areas: [LayoutRect] = [
        LayoutRect(x: 0, y: 155, width: 393, height: 545),
        LayoutRect(x: 0, y: 207, width: 393, height: 482),
        LayoutRect(x: 0, y: 168, width: 375, height: 370),
    ]

    private struct Resting {
        let area: LayoutRect
        let center: DiscPoint
        /// Diameter the overlay passes: the disc and its ring (+ 8).
        let diameter: Double
    }

    private func distance(_ a: DiscPoint, _ b: DiscPoint) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    /// Every anchor, and both parking edges at 21 heights, for every size and area.
    private func restingDiscs() -> [Resting] {
        var result: [Resting] = []
        for area in areas {
            for size in MiniVinylSize.allCases {
                let layout = MiniVinylLayout(safeRect: area, diameter: size.diameter, margin: 12)
                var centers: [DiscPoint] = MiniVinylAnchor.allCases.map { layout.position(of: $0) }
                for edge in MiniVinylEdge.allCases {
                    for step in 0...20 {
                        centers.append(layout.parkedPosition(edge: edge, normalizedY: Double(step) / 20))
                    }
                }
                for center in centers {
                    result.append(Resting(area: area, center: center, diameter: size.diameter + 8))
                }
            }
        }
        return result
    }

    private func arc(_ disc: Resting) -> MiniVinylQuickActionPlacement {
        MiniVinylQuickActionPlacement.arc(
            center: disc.center, discDiameter: disc.diameter, area: disc.area, buttonDiameter: button)
    }

    private func points(_ placement: MiniVinylQuickActionPlacement) -> [DiscPoint] {
        MiniVinylQuickAction.allCases.map { placement.point(for: $0) }
    }

    func testActionsInReadingOrder() {
        XCTAssertEqual(MiniVinylQuickAction.allCases, [.previous, .like, .queue, .sleep, .next])
    }

    func testButtonsStayInsideTheAreaClearOfTheDiscAndOfEachOther() {
        for disc in restingDiscs() {
            let area: LayoutRect = disc.area
            let centers: [DiscPoint] = points(arc(disc))
            for point in centers {
                XCTAssertGreaterThanOrEqual(point.x, area.minX + button / 2 - 1e-6, "\(disc)")
                XCTAssertLessThanOrEqual(point.x, area.maxX - button / 2 + 1e-6, "\(disc)")
                XCTAssertGreaterThanOrEqual(point.y, area.minY + button / 2 - 1e-6, "\(disc)")
                XCTAssertLessThanOrEqual(point.y, area.maxY - button / 2 + 1e-6, "\(disc)")
                let clear: Double = disc.diameter / 2 + 10 + button / 2
                XCTAssertGreaterThanOrEqual(distance(point, disc.center), clear - 1e-6, "\(disc)")
            }
            for i in 0..<centers.count {
                for j in (i + 1)..<centers.count {
                    XCTAssertGreaterThanOrEqual(distance(centers[i], centers[j]), button + 10 - 1e-6, "\(disc)")
                }
            }
        }
    }

    /// On one circle and evenly spaced in reading order: the clamping fallback was not used.
    func testButtonsAreEvenlySpacedOnOneCircleAroundTheDisc() {
        for disc in restingDiscs() {
            let centers: [DiscPoint] = points(arc(disc))
            let radius: Double = distance(centers[0], disc.center)
            XCTAssertLessThanOrEqual(radius, 160, "\(disc)")
            for point in centers {
                XCTAssertEqual(distance(point, disc.center), radius, accuracy: 1e-6, "\(disc)")
            }
            for i in 1..<centers.count {
                XCTAssertEqual(distance(centers[i - 1], centers[i]), button + 10, accuracy: 1e-6, "\(disc)")
            }
        }
    }

    func testMidEdgeDiscKeepsACompactArc() {
        for area in areas {
            for size in MiniVinylSize.allCases {
                let layout = MiniVinylLayout(safeRect: area, diameter: size.diameter, margin: 12)
                let center: DiscPoint = layout.position(of: .middleTrailing)
                let disc = Resting(area: area, center: center, diameter: size.diameter + 8)
                let placement: MiniVinylQuickActionPlacement = arc(disc)
                XCTAssertLessThanOrEqual(distance(placement.point(for: .queue), center), 82 + 1e-6, "\(disc)")
            }
        }
    }

    func testPreviousComesFirstInReadingOrder() {
        for area in areas {
            for size in MiniVinylSize.allCases {
                let layout = MiniVinylLayout(safeRect: area, diameter: size.diameter, margin: 12)
                // A corner arc is nearly square: previous is the left end, whatever the size and the screen.
                for anchor in [MiniVinylAnchor.topLeading, .topTrailing, .bottomLeading, .bottomTrailing] {
                    let disc = Resting(area: area, center: layout.position(of: anchor), diameter: size.diameter + 8)
                    let corner: MiniVinylQuickActionPlacement = arc(disc)
                    XCTAssertLessThan(corner.point(for: .previous).x, corner.point(for: .next).x, "\(disc)")
                }
                // Parked on the trailing edge: a vertical arc, previous on top, queue toward the middle.
                for y in [0.0, 0.5, 1.0] {
                    let center: DiscPoint = layout.parkedPosition(edge: .trailing, normalizedY: y)
                    let disc = Resting(area: area, center: center, diameter: size.diameter + 8)
                    let parked: MiniVinylQuickActionPlacement = arc(disc)
                    XCTAssertLessThan(parked.point(for: .previous).y, parked.point(for: .next).y, "\(disc)")
                    XCTAssertLessThan(parked.point(for: .queue).x, center.x, "\(disc)")
                }
            }
        }
    }

    func testDiscAtTheMiddleOpensUpward() {
        let center = DiscPoint(x: area.midX, y: area.midY)
        let arc = MiniVinylQuickActionPlacement.arc(center: center, discDiameter: 72, area: area)
        XCTAssertEqual(arc.point(for: .queue).x, center.x, accuracy: 1e-9)
        XCTAssertLessThan(arc.point(for: .queue).y, center.y)
        XCTAssertLessThan(arc.point(for: .previous).x, arc.point(for: .next).x)
    }

    func testNonFiniteInputGivesTheMiddle() {
        let arc = MiniVinylQuickActionPlacement.arc(
            center: DiscPoint(x: .nan, y: 0), discDiameter: 72, area: area)
        for point in points(arc) {
            XCTAssertEqual(point, DiscPoint(x: area.midX, y: area.midY))
        }
    }

    /// Nothing fits: the buttons are clamped, still inside.
    func testAnAreaTooSmallClampsTheButtons() {
        let small = LayoutRect(x: 0, y: 0, width: 120, height: 100)
        let arc = MiniVinylQuickActionPlacement.arc(
            center: DiscPoint(x: 60, y: 50), discDiameter: 80, area: small)
        for point in points(arc) {
            XCTAssertTrue(point.x >= 24 && point.x <= 96, "\(point)")
            XCTAssertTrue(point.y >= 24 && point.y <= 76, "\(point)")
        }
    }

    // MARK: Hit test

    /// Five buttons in a row, 58 pt apart (button 48 + spacing 10), as the arc spaces them: x = 100, 158, 216, 274,
    /// 332.
    private let row = MiniVinylQuickActionPlacement { (action: MiniVinylQuickAction) -> DiscPoint in
        let index: Int = MiniVinylQuickAction.allCases.firstIndex(of: action) ?? 0
        return DiscPoint(x: 100 + 58 * Double(index), y: 300)
    }

    func testHitAtTheCenterOfEachButton() {
        for action in MiniVinylQuickAction.allCases {
            XCTAssertEqual(row.action(at: row.point(for: action)), action)
        }
    }

    func testHitAtTheEdgeOfTheRadius() {
        XCTAssertEqual(row.action(at: DiscPoint(x: 216, y: 300 - 32), hitRadius: 32), .queue)
        XCTAssertNil(row.action(at: DiscPoint(x: 216, y: 300 - 32.5), hitRadius: 32))
        XCTAssertEqual(row.action(at: DiscPoint(x: 332 + 31, y: 300)), .next)
    }

    func testBetweenTwoButtonsTheNearestWins() {
        let actions: [MiniVinylQuickAction] = MiniVinylQuickAction.allCases
        for i in 1..<actions.count {
            let between: Double = 100 + 58 * Double(i) - 29
            XCTAssertEqual(row.action(at: DiscPoint(x: between + 1, y: 300)), actions[i])
            XCTAssertEqual(row.action(at: DiscPoint(x: between - 1, y: 300)), actions[i - 1])
            // The exact middle: the first in reading order.
            XCTAssertEqual(row.action(at: DiscPoint(x: between, y: 300)), actions[i - 1])
            // Between them but off the row, outside both radii.
            XCTAssertNil(row.action(at: DiscPoint(x: between, y: 300 + 20)))
        }
    }

    func testFarAwayAndInvalidInputHitNothing() {
        XCTAssertNil(row.action(at: DiscPoint(x: 0, y: 0)))
        XCTAssertNil(row.action(at: DiscPoint(x: 216, y: 400)))
        XCTAssertNil(row.action(at: DiscPoint(x: .nan, y: 300)))
        XCTAssertNil(row.action(at: DiscPoint(x: 216, y: 300), hitRadius: 0))
    }

    func testTheRealArcButtonsAreHitAndTheDiscIsNot() {
        for disc in restingDiscs() {
            let placement: MiniVinylQuickActionPlacement = arc(disc)
            for action in MiniVinylQuickAction.allCases {
                XCTAssertEqual(placement.action(at: placement.point(for: action)), action, "\(disc)")
            }
            XCTAssertNil(placement.action(at: disc.center), "\(disc)")
        }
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
