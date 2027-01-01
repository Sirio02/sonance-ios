import SonanceCore
import XCTest

/// The splash "one line" (ADR 0061 #12): curves, times, places.
final class SplashTests: XCTestCase {
    private typealias Line = MotionToken.SplashLine

    /// Every hundredth of a second up to a little after the limit.
    private var moments: [Double] { (0...260).map { (index: Int) -> Double in Double(index) / 100 } }

    private func distance(_ a: HandPoint, _ b: HandPoint) -> Double { HandLine.length([a, b]) }

    // MARK: Curves

    func testACurveStartsAtZeroAndEndsAtOne() {
        let curve: CubicBezier = CubicBezier(0.3, 0.12, 0.3, 1)
        XCTAssertEqual(curve.value(at: 0), 0)
        XCTAssertEqual(curve.value(at: -1), 0)
        XCTAssertEqual(curve.value(at: .nan), 0)
        XCTAssertEqual(curve.value(at: 1), 1)
        XCTAssertEqual(curve.value(at: 7), 1)
    }

    func testKnownValuesOfCurves() {
        for x in [0.1, 0.25, 0.5, 0.9] {
            XCTAssertEqual(CubicBezier.linear.value(at: x), x, accuracy: 1e-9)
        }
        // Symmetric around the middle.
        let inOut: CubicBezier = CubicBezier(0.42, 0, 0.58, 1)
        XCTAssertEqual(inOut.value(at: 0.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(inOut.value(at: 0.2) + inOut.value(at: 0.8), 1, accuracy: 1e-9)
        // At the parameter 1/2: x = (3 * 0.3 + 3 * 0.5 + 1) / 8, y = (3 * 1.5 + 3 + 1) / 8.
        XCTAssertEqual(Line.dot.curve.value(at: 0.425), 1.0625, accuracy: 1e-9)
    }

    func testAWindowIsExactAtItsEnds() {
        let window: MotionToken.Window = MotionToken.Window(from: 1.95, to: 2.40)
        XCTAssertEqual(window.progress(at: 1.95), 0)
        XCTAssertEqual(window.progress(at: 2.40), 1)
        XCTAssertEqual(window.progress(at: 2.175), 0.5, accuracy: 1e-9)
    }

    // MARK: Times

    func testEverythingHappensWithinTheLimit() {
        XCTAssertLessThanOrEqual(Line.limit, 2.4)
        let windows: [MotionToken.Window] = [Line.thread, Line.motto, Line.pen, Line.pull, Line.wordmark, Line.dot]
        for window: MotionToken.Window in windows {
            XCTAssertGreaterThan(window.start, 0)
            XCTAssertGreaterThan(window.end, window.start)
            XCTAssertLessThanOrEqual(window.end, Line.limit)
        }
        XCTAssertEqual(Line.thread.end, Line.motto.start, "the motto starts when the thread arrives")
        XCTAssertEqual(Line.motto.end, Line.pen.start, "the pen leaves when the motto is written")
    }

    func testNothingIsDrawnAtFirst() {
        XCTAssertEqual(SplashTimeline.state(at: 0), SplashState.empty)
        XCTAssertEqual(SplashTimeline.state(at: -1), SplashState.empty)
        XCTAssertEqual(SplashTimeline.state(at: .nan), SplashState.empty)
    }

    func testFromTheLimitOnThePictureIsTheFinishedOne() {
        for time: Double in [Line.limit, Line.limit + 0.01, 60] {
            XCTAssertEqual(SplashTimeline.state(at: time), SplashState.finished)
        }
        XCTAssertNotEqual(SplashTimeline.state(at: Line.limit - 0.05), SplashState.finished)
    }

    func testNothingGoesBack() {
        var before: SplashState = SplashState.empty
        for time: Double in moments {
            let now: SplashState = SplashTimeline.state(at: time)
            let pairs: [(Double, Double)] = [
                (before.threadStart, now.threadStart), (before.threadEnd, now.threadEnd), (before.motto, now.motto),
                (before.lineOut, now.lineOut), (before.groove, now.groove), (before.ring, now.ring),
                (before.wordmark, now.wordmark),
            ]
            for (earlier, later) in pairs {
                XCTAssertGreaterThanOrEqual(later, earlier - 1e-9, "at \(time)")
                XCTAssertTrue((0...1).contains(later), "at \(time)")
            }
            XCTAssertLessThanOrEqual(now.threadStart, now.threadEnd)
            before = now
        }
    }

    /// The dot is the only thing that goes over its measure, a little, then rests.
    func testTheDotPops() {
        let scales: [Double] = moments.map { (time: Double) -> Double in SplashTimeline.state(at: time).dotScale }
        let largest: Double = scales.max() ?? 0
        XCTAssertGreaterThan(largest, 1.02)
        XCTAssertLessThan(largest, 1.12)
        XCTAssertEqual(scales.last, 1)
    }

    // MARK: Pen

    func testThePenFinishesALineBeforeItStartsTheNext() {
        for time: Double in moments {
            let state: SplashState = SplashTimeline.state(at: time)
            if state.groove > 0 { XCTAssertEqual(state.lineOut, 1, "at \(time)") }
            if state.ring > 0 { XCTAssertEqual(state.groove, 1, "at \(time)") }
        }
    }

    func testThePartsAddUpToTheWay() {
        let pen: SplashPen = SplashGeometry.pen
        for step in 0...100 {
            let progress: Double = Double(step) / 100
            let parts: (lineOut: Double, groove: Double, ring: Double) = pen.parts(at: progress)
            let drawn: Double = parts.lineOut * pen.lineOut + parts.groove * pen.groove + parts.ring * pen.ring
            XCTAssertEqual(drawn, progress * pen.total, accuracy: 1e-6)
        }
    }

    func testAPenWithoutALineSkipsIt() {
        let pen: SplashPen = SplashPen(lineOut: 10, groove: 0, ring: 10)
        let parts: (lineOut: Double, groove: Double, ring: Double) = pen.parts(at: 0.75)
        XCTAssertEqual(parts.lineOut, 1)
        XCTAssertEqual(parts.groove, 1)
        XCTAssertEqual(parts.ring, 0.5, accuracy: 1e-12)
    }

    // MARK: Places

    func testTheLineOutEndsWhereTheGrooveBegins() throws {
        let end: HandPoint = try XCTUnwrap(SplashGeometry.lineOut.last)
        let begin: HandPoint = SplashGeometry.onCanvas(try XCTUnwrap(BrandMarkGeometry.groove.first))
        XCTAssertLessThan(distance(end, begin), 0.5)
        XCTAssertEqual(end.x, 282.9, accuracy: 0.05)
        XCTAssertEqual(end.y, 250, accuracy: 0.05)
    }

    func testTheThreadFallsFromAboveTheScreenIntoTheMotto() throws {
        let start: HandPoint = try XCTUnwrap(SplashGeometry.thread.first)
        let end: HandPoint = try XCTUnwrap(SplashGeometry.thread.last)
        XCTAssertLessThan(start.y, -SplashGeometry.lineWidth)
        XCTAssertEqual(end, HandPoint(x: 108, y: 600.6))
        XCTAssertLessThan(abs(end.y - SplashGeometry.mottoBaseline), 3)
        // What stays after the pull is on the motto's line, not on its way down.
        let rest: [[HandPoint]] = SplashGeometry.threadOutline(from: Line.pulledTo, to: 1)
        XCTAssertFalse(rest.isEmpty)
        for corner: HandPoint in rest.joined() {
            XCTAssertGreaterThan(corner.y, 575)
        }
    }

    func testPartsOfTheLinesCanBeDrawn() {
        XCTAssertTrue(SplashGeometry.threadOutline(from: 0, to: 0).isEmpty)
        XCTAssertTrue(SplashGeometry.lineOutOutline(to: 0).isEmpty)
        XCTAssertLessThan(
            SplashGeometry.lineOutOutline(to: 0.5).count, SplashGeometry.lineOutOutline(to: 1).count)
    }

    func testTheCanvasFitsTheScreen() {
        XCTAssertEqual(SplashGeometry.fit(width: 390, height: 844), SplashFit(scale: 1, offsetX: 0, offsetY: 0))
        let wide: SplashFit = SplashGeometry.fit(width: 1000, height: 844)
        XCTAssertEqual(wide, SplashFit(scale: 1, offsetX: 305, offsetY: 0))
        let tall: SplashFit = SplashGeometry.fit(width: 780, height: 2000)
        XCTAssertEqual(tall, SplashFit(scale: 2, offsetX: 0, offsetY: 156))
        XCTAssertEqual(SplashGeometry.fit(width: 0, height: 844).scale, 0)
    }

    // MARK: Wipe

    func testTheWipeCoversTheBoxOnlyAtItsEnd() {
        func wipe(_ progress: Double) -> [HandPoint] {
            SplashGeometry.wipe(minX: 10, minY: 20, width: 100, height: 50, progress: progress)
        }
        XCTAssertTrue(wipe(0).isEmpty)
        // The edge has not left the left side yet: a triangle.
        XCTAssertEqual(wipe(1e-9).count, 3)

        let middle: [HandPoint] = wipe(0.5)
        XCTAssertEqual(middle.count, 4)
        XCTAssertEqual(middle[1].x, 65, accuracy: 1e-9)
        XCTAssertEqual(middle[2].x, 57, accuracy: 1e-9, "the top leads")

        let whole: [HandPoint] = wipe(1)
        XCTAssertEqual(whole[1].x, 118, accuracy: 1e-9)
        XCTAssertEqual(whole[2].x, 110, accuracy: 1e-9)
        XCTAssertEqual(whole[2].y, 70, accuracy: 1e-9)
    }
}
