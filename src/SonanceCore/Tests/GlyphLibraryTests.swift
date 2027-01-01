import SonanceCore
import XCTest

final class GlyphLibraryTests: XCTestCase {
    func testEveryGlyphIsDrawnInsideTheGridAndWoundOneWay() {
        XCTAssertEqual(Glyph.allCases.count, 64)
        let allowed: ClosedRange<Double> = -0.6...(GlyphLibrary.grid + 0.6)
        for glyph in Glyph.allCases {
            let polygons: [[HandPoint]] = GlyphLibrary.outline(glyph)
            XCTAssertFalse(polygons.isEmpty, glyph.rawValue)
            for polygon in polygons {
                XCTAssertGreaterThan(HandLine.signedArea(polygon), 0, glyph.rawValue)
                for corner in polygon {
                    XCTAssertTrue(corner.x.isFinite && corner.y.isFinite, glyph.rawValue)
                    XCTAssertTrue(allowed.contains(corner.x) && allowed.contains(corner.y),
                                  "\(glyph.rawValue): \(corner.x), \(corner.y)")
                }
            }
        }
    }

    /// The active tab: heavier, never outside the grid, and the turns of "Ascolti" stay apart.
    func testTheActiveTabIsDrawnWithAFirmerHand() {
        for glyph: Glyph in [.home, .library, .discover, .listens] {
            let light: [[HandPoint]] = GlyphLibrary.outline(glyph)
            let firm: [[HandPoint]] = GlyphLibrary.outline(glyph, extraWidth: GlyphLibrary.activeExtraWidth)
            func area(_ polygons: [[HandPoint]]) -> Double {
                var total: Double = 0
                for polygon: [HandPoint] in polygons { total += abs(HandLine.signedArea(polygon)) }
                return total
            }
            XCTAssertGreaterThan(area(firm), area(light), glyph.rawValue)
            for polygon: [HandPoint] in firm {
                for corner in polygon {
                    XCTAssertTrue((0...GlyphLibrary.grid).contains(corner.x), "\(glyph.rawValue): \(corner.x)")
                    XCTAssertTrue((0...GlyphLibrary.grid).contains(corner.y), "\(glyph.rawValue): \(corner.y)")
                }
            }
        }
        // The spiral of "Ascolti": 9.4 shrinking by 70 % in 790 degrees.
        let pitch: Double = 9.4 * 0.7 / (790.0 / 360)
        XCTAssertLessThan(2.3 + GlyphLibrary.activeExtraWidth, pitch)
    }

    /// Play, and the two signs that say "on": the liked heart and the moon of a running timer.
    func testOnlyThreeGlyphsAreFilled() {
        let filled: Set<Glyph> = [.play, .heartFilled, .timerRunning]
        for glyph in Glyph.allCases {
            let isFilled: Bool = GlyphLibrary.shapes(glyph).contains { (shape: HandShape) -> Bool in
                if case .polygon = shape { return true }
                return false
            }
            XCTAssertEqual(isFilled, filled.contains(glyph), glyph.rawValue)
        }
    }

    /// A filled sign is the line of the empty one with its inside: both stand on the same place.
    func testAFilledSignGrowsFromTheSameLine() {
        let pairs: [(Glyph, Glyph)] = [(.heart, .heartFilled), (.timer, .timerRunning)]
        for (empty, full) in pairs {
            let line: [HandShape] = GlyphLibrary.shapes(empty)
            let whole: [HandShape] = GlyphLibrary.shapes(full)
            XCTAssertEqual(Array(whole.prefix(line.count)), line, full.rawValue)
            XCTAssertEqual(whole.count, line.count + 1, full.rawValue)
            let lineBox: (low: HandPoint, high: HandPoint) = Self.box(GlyphLibrary.outline(empty))
            let wholeBox: (low: HandPoint, high: HandPoint) = Self.box(GlyphLibrary.outline(full))
            XCTAssertEqual(lineBox.low, wholeBox.low, full.rawValue)
            XCTAssertEqual(lineBox.high, wholeBox.high, full.rawValue)
        }
    }

    /// One optical size: in the middle of the grid, with a margin, and as large as the others. Signs that are small by
    /// nature (a chevron, a minus, three dots) are left out.
    func testTheGlyphsShareTheirSizeAndTheirMargins() {
        let small: Set<Glyph> = [.chevronDown, .chevronForward, .more, .minus, .upDown, .play, .pause]
        for glyph in Glyph.allCases {
            let box: (low: HandPoint, high: HandPoint) = Self.box(GlyphLibrary.outline(glyph))
            XCTAssertGreaterThan(min(box.low.x, box.low.y), 1.2, glyph.rawValue)
            XCTAssertLessThan(max(box.high.x, box.high.y), 22.8, glyph.rawValue)
            guard !small.contains(glyph) else { continue }
            let side: Double = max(box.high.x - box.low.x, box.high.y - box.low.y)
            XCTAssertGreaterThan(side, 13, glyph.rawValue)
        }
    }

    /// "Taglia": the stroke passes between the two halves of the line and touches neither, at the firm weight too.
    func testTheTrimStrokeDividesTheLine() {
        let shapes: [HandShape] = GlyphLibrary.shapes(.trim)
        XCTAssertEqual(shapes.count, 3)
        let extra: Double = GlyphLibrary.activeExtraWidth
        let left: (low: HandPoint, high: HandPoint) = Self.box(HandLine.outline(shapes[0]))
        let right: (low: HandPoint, high: HandPoint) = Self.box(HandLine.outline(shapes[1]))
        // The stroke crosses the height of the line at x = 12, about 1.8 wide there.
        XCTAssertLessThan(left.high.x + extra / 2, 12 - (1.8 + extra) / 2 - 1)
        XCTAssertGreaterThan(right.low.x - extra / 2, 12 + (1.8 + extra) / 2 + 1)
    }

    private static func box(_ polygons: [[HandPoint]]) -> (low: HandPoint, high: HandPoint) {
        var low: HandPoint = HandPoint(x: Double.infinity, y: Double.infinity)
        var high: HandPoint = HandPoint(x: -Double.infinity, y: -Double.infinity)
        for polygon: [HandPoint] in polygons {
            for corner: HandPoint in polygon {
                low = HandPoint(x: min(low.x, corner.x), y: min(low.y, corner.y))
                high = HandPoint(x: max(high.x, corner.x), y: max(high.y, corner.y))
            }
        }
        return (low: low, high: high)
    }

    func testTheHeartFillIsClosedInsideTheHeart() throws {
        let fill: [HandPoint] = GlyphLibrary.heartFill
        let first: HandPoint = try XCTUnwrap(fill.first)
        let last: HandPoint = try XCTUnwrap(fill.last)
        XCTAssertLessThan(HandLine.length([last, first]), 1, "one step of the curve")
        XCTAssertEqual(HandLine.signedArea(fill), 172, accuracy: 6)
        for corner in fill {
            XCTAssertTrue((0...GlyphLibrary.grid).contains(corner.x) && (0...GlyphLibrary.grid).contains(corner.y))
        }
        XCTAssertTrue(fill.contains(HandPoint(x: 12, y: 8.2)), "both sides meet at the notch")
    }

    func testTheUnderlineAndTheProgressFitTheirBoxes() throws {
        let underline: [HandPoint] = HandLine.outline(GlyphLibrary.tabUnderline).flatMap { $0 }
        for corner in underline {
            XCTAssertTrue((0...22).contains(corner.x) && (0...6).contains(corner.y), "\(corner.x), \(corner.y)")
        }
        let arc: [HandPoint] = HandLine.samples(GlyphLibrary.progressArc.spans)
        XCTAssertEqual(try XCTUnwrap(arc.first).x, 35, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(arc.first).y, 3, accuracy: 1e-9)
        for corner in HandLine.outline(GlyphLibrary.progressArc).flatMap({ $0 }) {
            XCTAssertTrue((0...70).contains(corner.x) && (0...70).contains(corner.y))
        }
        // A quarter of the track: from 12 to 3 o'clock.
        let quarter: [HandPoint] = HandLine.outline(GlyphLibrary.progressArc, from: 0, to: 0.25).flatMap { $0 }
        let lowest: Double = quarter.map { (p: HandPoint) -> Double in p.y }.max() ?? 0
        XCTAssertEqual(lowest, 35 + 1.15, accuracy: 0.1)
    }
}
