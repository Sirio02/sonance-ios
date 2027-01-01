import SonanceCore
import XCTest

final class MiniVinylQuickActionsTests: XCTestCase {
    /// A 393 x 852 pt iPhone: mini area under the top reserve, above the tab bar.
    private let area = LayoutRect(x: 0, y: 155, width: 393, height: 545)
    private let button: Double = 48

    /// Areas for discs anywhere: the arc takes any place, not only the well of the app.
    private let areas: [LayoutRect] = [
        LayoutRect(x: 0, y: 155, width: 393, height: 545),
        LayoutRect(x: 0, y: 207, width: 393, height: 482),
        LayoutRect(x: 0, y: 168, width: 375, height: 370),
    ]

    private struct Resting {
        let area: LayoutRect
        let center: DiscPoint
        /// Diameter the buttons keep clear of: for the app, the well.
        let diameter: Double
    }

    private func distance(_ a: DiscPoint, _ b: DiscPoint) -> Double {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    /// Three diameters, for the same reason.
    private let diameters: [Double] = [64, 72, 88]

    /// A disc of `diameter` in `area`, 12 pt from its edges: `x` and `y` 0...1 over the room that leaves.
    private func center(_ x: Double, _ y: Double, diameter: Double, in area: LayoutRect) -> DiscPoint {
        let inset: Double = diameter / 2 + 12
        return DiscPoint(
            x: area.minX + inset + x * (area.width - 2 * inset), y: area.minY + inset + y * (area.height - 2 * inset))
    }

    /// The app's own disc, docked in its well, on five phones: width, height, top and bottom safe area.
    private func dockedDiscs() -> [Resting] {
        let phones: [[Double]] = [
            [390, 844, 47, 34], [393, 852, 59, 34], [402, 874, 62, 34], [440, 956, 62, 34], [375, 667, 20, 0],
        ]
        return phones.map { (phone: [Double]) -> Resting in
            let window = LayoutRect(x: 0, y: 0, width: phone[0], height: phone[1])
            return Resting(
                area: MiniVinylLayout.quickActionArea(in: window, safeTop: phone[2], safeBottom: phone[3]),
                center: MiniVinylLayout.restingCenter(in: window, safeBottom: phone[3]),
                diameter: TabBarMetrics.wellDiameter)
        }
    }

    /// The docked discs, then the corners, the middle of the side edges, and discs half past a side edge at 21 heights, for
    /// every diameter and area.
    private func restingDiscs() -> [Resting] {
        var result: [Resting] = dockedDiscs()
        for area in areas {
            for diameter in diameters {
                var centers: [DiscPoint] = []
                for x in [0.0, 1.0] {
                    for y in [0.0, 0.5, 1.0] { centers.append(center(x, y, diameter: diameter, in: area)) }
                    for step in 0...20 {
                        let height: Double = center(x, Double(step) / 20, diameter: diameter, in: area).y
                        centers.append(DiscPoint(x: x == 0 ? area.minX : area.maxX, y: height))
                    }
                }
                for center in centers {
                    result.append(Resting(area: area, center: center, diameter: diameter + 8))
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
            XCTAssertLessThanOrEqual(radius, 186, "\(disc)")
            for point in centers {
                XCTAssertEqual(distance(point, disc.center), radius, accuracy: 1e-6, "\(disc)")
            }
            for i in 1..<centers.count {
                XCTAssertEqual(distance(centers[i - 1], centers[i]), button + 10, accuracy: 1e-6, "\(disc)")
            }
        }
    }

    /// From the well the arc is less than a quarter of a circle, within reach of the thumb: "previous" at the left, above the
    /// capsule, "next" above the disc.
    func testTheDockedDiscKeepsItsActionsInReach() {
        for disc in dockedDiscs() {
            let placement: MiniVinylQuickActionPlacement = arc(disc)
            let previous: DiscPoint = placement.point(for: .previous)
            let next: DiscPoint = placement.point(for: .next)
            XCTAssertLessThanOrEqual(distance(previous, disc.center), 186, "\(disc)")
            XCTAssertLessThan(previous.x, disc.center.x - 100, "\(disc)")
            XCTAssertLessThan(next.y, disc.center.y - 100, "\(disc)")
        }
    }

    /// The first action used to lie on the labels of the tabs, the last one 2 points from the edge of the screen.
    func testTheDockedActionsClearTheTabsAndTheEdges() {
        for disc in dockedDiscs() {
            let barTop: Double = disc.center.y - TabBarMetrics.capsuleHeight / 2
            let screenEnd: Double = disc.center.x + TabBarMetrics.wellDiameter / 2 + TabBarMetrics.sideMargin
            for point in points(arc(disc)) {
                XCTAssertLessThanOrEqual(point.y + button / 2, barTop - 8 + 1e-6, "\(disc)")
                XCTAssertLessThanOrEqual(point.x + button / 2, screenEnd - 8 + 1e-6, "\(disc)")
                XCTAssertGreaterThanOrEqual(point.x - button / 2, 8 - 1e-6, "\(disc)")
            }
        }
    }

    func testMidEdgeDiscKeepsACompactArc() {
        for area in areas {
            for diameter in diameters {
                let edge: DiscPoint = center(1, 0.5, diameter: diameter, in: area)
                let disc = Resting(area: area, center: edge, diameter: diameter + 8)
                let placement: MiniVinylQuickActionPlacement = arc(disc)
                XCTAssertLessThanOrEqual(distance(placement.point(for: .queue), edge), 82 + 1e-6, "\(disc)")
            }
        }
    }

    func testPreviousComesFirstInReadingOrder() {
        for area in areas {
            for diameter in diameters {
                // A corner arc is nearly square: previous is the left end, whatever the size and the screen.
                for x in [0.0, 1.0] {
                    for y in [0.0, 1.0] {
                        let disc = Resting(
                            area: area, center: center(x, y, diameter: diameter, in: area), diameter: diameter + 8)
                        let corner: MiniVinylQuickActionPlacement = arc(disc)
                        XCTAssertLessThan(corner.point(for: .previous).x, corner.point(for: .next).x, "\(disc)")
                    }
                }
                // Half past the trailing edge: a vertical arc, previous on top, queue toward the middle.
                for y in [0.0, 0.5, 1.0] {
                    let edge = DiscPoint(x: area.maxX, y: center(1, y, diameter: diameter, in: area).y)
                    let disc = Resting(area: area, center: edge, diameter: diameter + 8)
                    let vertical: MiniVinylQuickActionPlacement = arc(disc)
                    XCTAssertLessThan(vertical.point(for: .previous).y, vertical.point(for: .next).y, "\(disc)")
                    XCTAssertLessThan(vertical.point(for: .queue).x, edge.x, "\(disc)")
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

    /// The disc has one place: a finger that slides away before the hold is neither a tap nor a request for the menu.
    func testMovePastTheSlopBeforeTheHoldCallsThePressOff() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 0)
        press.moved(translation: DiscPoint(x: 9, y: 2), over: nil)
        XCTAssertEqual(press.mode, .pressing, "under the slop: still a tap")
        press.moved(translation: DiscPoint(x: 10, y: 2), over: nil)
        XCTAssertEqual(press.mode, .strayed)
        press.moved(translation: DiscPoint(x: 1, y: 0), over: nil)
        XCTAssertEqual(press.mode, .strayed, "going back does not bring the tap back")
        XCTAssertFalse(press.holdElapsed(press: press.pressID), "no menu either")
        XCTAssertEqual(press.touchUp(translation: DiscPoint(x: 1, y: 0), over: nil, at: 0.2), .ignored)
        XCTAssertFalse(press.pendingTapExpired(endedAt: 0.2), "no tap is waiting")
        XCTAssertEqual(press.mode, .idle)
    }

    func testAnUnsteadyTapIsATap() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 0)
        press.moved(translation: DiscPoint(x: 6, y: -7), over: nil)
        XCTAssertEqual(press.touchUp(translation: DiscPoint(x: 6, y: -7), over: nil, at: 0.2), .tap)
    }

    func testAMoveFirstSeenAtReleaseIsNoTap() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 0)
        XCTAssertEqual(press.touchUp(translation: DiscPoint(x: 30, y: 0), over: nil, at: 0.2), .ignored)
    }

    func testAStrayedSecondPressIsNoDoubleTapAndTheNextTapIsSingle() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 10)
        XCTAssertEqual(press.touchUp(translation: still, over: nil, at: 10.1), .tap)
        XCTAssertFalse(press.touchDown(at: 10.2))
        XCTAssertEqual(press.touchUp(translation: DiscPoint(x: 0, y: 40), over: nil, at: 10.3), .ignored)
        XCTAssertFalse(press.touchDown(at: 10.4))
        XCTAssertEqual(press.touchUp(translation: still, over: nil, at: 10.5), .tap)
    }

    func testHoldThenSlideOntoAnActionPerformsIt() {
        var press = MiniVinylPress()
        _ = press.touchDown(at: 0)
        press.moved(translation: DiscPoint(x: 1, y: 1), over: nil)
        XCTAssertTrue(press.holdElapsed(press: press.pressID))
        XCTAssertEqual(press.mode, .menu)
        // Over a button without having moved yet: not highlighted.
        press.moved(translation: DiscPoint(x: 2, y: 1), over: .queue)
        XCTAssertNil(press.highlighted)
        press.moved(translation: DiscPoint(x: -40, y: -30), over: .previous)
        XCTAssertEqual(press.highlighted, .previous)
        press.moved(translation: DiscPoint(x: -10, y: -60), over: nil)
        XCTAssertNil(press.highlighted)
        press.moved(translation: DiscPoint(x: 0, y: -70), over: .queue)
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
        press.moved(translation: DiscPoint(x: 30, y: 30), over: nil)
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
        press.moved(translation: DiscPoint(x: 12, y: 0), over: nil)
        XCTAssertEqual(press.cancel(), .strayed)
        XCTAssertEqual(press.mode, .idle)
        _ = press.touchDown(at: 3)
        _ = press.holdElapsed(press: press.pressID)
        XCTAssertEqual(press.cancel(), .menu)
        XCTAssertEqual(press.touchUp(translation: still, over: nil, at: 4), .ignored)
    }
}
