import Foundation
import SonanceCore
import XCTest

final class DiscLabelLayoutTests: XCTestCase {
    private func distanceOfCentre(_ p: ArcGlyphPlacement, advance: Double) -> Double {
        // Baseline centre = origin + advance / 2 along the rotated baseline.
        let x = p.originX + advance / 2 * cos(p.rotation)
        let y = p.originY + advance / 2 * sin(p.rotation)
        return (x * x + y * y).squareRoot()
    }

    func testSingleGlyphSitsUprightAtTopAndBottom() {
        let glyph = [ArcText.Glyph(x: 0, advance: 10)]
        let top = ArcText.place(glyph, lineWidth: 10, baselineRadius: 100, side: .top)
        XCTAssertEqual(top.count, 1)
        XCTAssertEqual(top[0].rotation, 0, accuracy: 1e-12)
        XCTAssertEqual(top[0].originX, -5, accuracy: 1e-9)
        XCTAssertEqual(top[0].originY, -100, accuracy: 1e-9)

        let bottom = ArcText.place(glyph, lineWidth: 10, baselineRadius: 100, side: .bottom)
        XCTAssertEqual(bottom[0].rotation, 0, accuracy: 1e-12)
        XCTAssertEqual(bottom[0].originX, -5, accuracy: 1e-9)
        XCTAssertEqual(bottom[0].originY, 100, accuracy: 1e-9)
    }

    /// Every glyph centre is on the baseline circle; the line reads left to right on both halves and is
    /// symmetric about the vertical axis.
    func testLineFollowsTheCircleAndReadsLeftToRight() {
        let glyphs = (0..<7).map { ArcText.Glyph(x: Double($0) * 12, advance: 10) }
        let width = 6 * 12.0 + 10
        for side in [ArcText.Side.top, .bottom] {
            let placed = ArcText.place(glyphs, lineWidth: width, baselineRadius: 80, side: side)
            XCTAssertEqual(placed.count, 7)
            for p in placed {
                XCTAssertEqual(distanceOfCentre(p, advance: 10), 80, accuracy: 1e-9)
            }
            for (a, b) in zip(placed, placed.dropFirst()) {
                XCTAssertLessThan(a.originX, b.originX, "\(side) reads left to right")
            }
            // Mirror symmetry: first and last glyph rotations are opposite.
            XCTAssertEqual(placed[0].rotation, -placed[6].rotation, accuracy: 1e-9)
            XCTAssertEqual(placed[3].rotation, 0, accuracy: 1e-9)
        }
        let top = ArcText.place(glyphs, lineWidth: width, baselineRadius: 80, side: .top)
        XCTAssertLessThan(top[0].rotation, 0, "top line starts left of 12 o'clock")
        let bottom = ArcText.place(glyphs, lineWidth: width, baselineRadius: 80, side: .bottom)
        XCTAssertGreaterThan(bottom[0].rotation, 0, "bottom line starts left of 6 o'clock, tilted the other way")
    }

    func testSweepAndAvailableWidth() {
        XCTAssertEqual(ArcText.sweep(width: 100, radius: 50), 2, accuracy: 1e-12)
        XCTAssertEqual(ArcText.sweep(width: 100, radius: 0), 0)
        XCTAssertEqual(ArcText.availableWidth(radius: 50, maximumSweep: 2), 100, accuracy: 1e-12)
        XCTAssertEqual(ArcText.availableWidth(radius: 50, maximumSweep: 100), 100 * Double.pi, accuracy: 1e-9)
        XCTAssertEqual(ArcText.availableWidth(radius: -1, maximumSweep: 1), 0)
    }

    func testALineShrinksOnlyWhenThatIsEnough() {
        XCTAssertEqual(ArcText.fitScale(width: 90, available: 100, minimum: 0.9), 1)
        let scale = ArcText.fitScale(width: 105, available: 100, minimum: 0.9)
        XCTAssertLessThan(105 * scale, 100)
        XCTAssertGreaterThanOrEqual(scale, 0.9)
        XCTAssertEqual(ArcText.fitScale(width: 140, available: 100, minimum: 0.9), 1, "truncated at full size")
        XCTAssertEqual(ArcText.fitScale(width: 140, available: 0, minimum: 0.9), 1)
        XCTAssertEqual(ArcText.fitScale(width: .infinity, available: 100, minimum: 0.9), 1)
    }

    func testDegenerateInputGivesNoGlyphs() {
        let glyphs = [ArcText.Glyph(x: 0, advance: 10)]
        XCTAssertTrue(ArcText.place(glyphs, lineWidth: 10, baselineRadius: 0, side: .top).isEmpty)
        XCTAssertTrue(ArcText.place(glyphs, lineWidth: .nan, baselineRadius: 10, side: .top).isEmpty)
        XCTAssertTrue(ArcText.place([ArcText.Glyph(x: .infinity, advance: 1)], lineWidth: 1, baselineRadius: 10,
                                    side: .bottom).isEmpty)
        XCTAssertTrue(ArcText.place([], lineWidth: 0, baselineRadius: 10, side: .top).isEmpty)
    }

    // MARK: The label (ADR 0061 #8)

    /// Fraunces at a size of 1: capitals about 0.70 high, ascenders 0.76, descenders 0.26.
    func testTheTwoLinesStayBetweenTheCoverAndTheEdge() {
        let edge: [HandPoint] = DiscLabelLayout.edge(radius: 1)
        let radii: [Double] = edge.map { (p: HandPoint) -> Double in (p.x * p.x + p.y * p.y).squareRoot() }
        let nearest: Double = radii.min() ?? 0
        XCTAssertGreaterThan(nearest, 0.96)
        XCTAssertLessThan(radii.max() ?? 2, 1.035)
        // Up to the first groove of the disc: 0.355 of its radius, the label 0.335.
        XCTAssertLessThan((radii.max() ?? 2) * 0.335, 0.355)

        let title: Double = DiscLabelLayout.titleSize
        let artist: Double = DiscLabelLayout.artistSize
        XCTAssertGreaterThan(DiscLabelLayout.titleBaseline - 0.26 * title, DiscLabelLayout.coverRadius + 0.02)
        XCTAssertLessThan(DiscLabelLayout.titleBaseline + 0.76 * title, nearest - 0.02)
        XCTAssertGreaterThan(DiscLabelLayout.artistBaseline - 0.76 * artist, DiscLabelLayout.coverRadius + 0.02)
        XCTAssertLessThan(DiscLabelLayout.artistBaseline + 0.26 * artist, nearest - 0.02)
    }

    /// The box of "Let it spin." in Sacramento, in fractions of its size: 3.72 wide, 0.72 above the baseline, 0.50 under it
    /// (the tail of the "p", near the middle).
    func testTheMottoFitsBetweenTheMarkAndTheEdge() {
        let size: Double = DiscLabelLayout.mottoSize
        let baseline: Double = DiscLabelLayout.mottoBaseline
        let half: Double = 3.72 * size / 2
        XCTAssertGreaterThan(baseline - 0.72 * size, DiscLabelLayout.coverRadius + 0.04)
        XCTAssertLessThan((half * half + baseline * baseline).squareRoot(), 0.94)
        XCTAssertLessThan(baseline + 0.50 * size, 0.94)
    }

    func testTheTwoLinesNeverMeet() {
        XCTAssertEqual(DiscLabelLayout.maximumSweep, 150 * Double.pi / 180, accuracy: 1e-12)
        XCTAssertLessThan(2 * DiscLabelLayout.maximumSweep, 2 * Double.pi - 0.5)
        // Room for a title of 12 letters half as wide as they are high, before it is made smaller or cut.
        let room: Double = ArcText.availableWidth(
            radius: DiscLabelLayout.titleBaseline, maximumSweep: DiscLabelLayout.maximumSweep)
        XCTAssertGreaterThan(room / (DiscLabelLayout.titleSize * 0.5), 12)
    }

    // MARK: Colours

    private func assertReadable(_ pressing: PressingPalette, _ name: String, file: StaticString = #filePath,
                                line: UInt = #line) {
        let colours: DiscLabelColors = DiscLabelColors.make(for: pressing)
        XCTAssertGreaterThanOrEqual(
            Contrast.ratio(colours.text, colours.ring), DiscLabelColors.minimumContrast, name, file: file, line: line)
        // The mark is a drawing: 3:1.
        XCTAssertGreaterThanOrEqual(Contrast.ratio(colours.markGroove, colours.ring), 3, name, file: file, line: line)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(colours.markRing, colours.ring), 3, name, file: file, line: line)
    }

    /// Text and mark read on the label of any record.
    func testLabelColoursMeetAAForAnyPressing() {
        for step in 0..<36 {
            let hue = Double(step) * 10
            for chroma in [0, 0.03, 0.08, 0.14, 0.30] as [Double] {
                for lightness in [0.1, 0.35, 0.6, 0.8, 0.95] as [Double] {
                    let cover = OKLCH(l: lightness, c: chroma, degrees: hue)
                    let accent = OKLCH(l: 0.7, c: chroma / 2, degrees: hue + 120)
                    let record: RecordPress = HousePress.press(cover: cover)
                    assertReadable(
                        PressingPalette(record: record, dominant: cover, accents: record.kind == .colour ? [cover, accent] : []),
                        "hue \(hue) chroma \(chroma) L \(lightness)")
                }
            }
        }
        for fixture in PressingFixture.allCases {
            assertReadable(PaletteExtractor().extract(fixture.image()), fixture.rawValue)
        }
    }

    func testABlackRecordHasTheBrandLabel() {
        XCTAssertEqual(DiscLabelColors.make(for: .classicBlack()), DiscLabelColors.brand)
        XCTAssertEqual(DiscLabelColors.make(for: .classicBlack(dominant: OKLCH(l: 0.1, c: 0, h: 0))), DiscLabelColors.brand)
        let faint = PressingPalette(record: HousePress.press(cover: OKLCH(l: 0.5, c: 0.016, h: 0)),
                                    dominant: OKLCH(l: 0.5, c: 0.016, h: 0), accents: [OKLCH(l: 0.6, c: 0.01, h: 0)])
        XCTAssertEqual(DiscLabelColors.make(for: faint), DiscLabelColors.brand, "no usable colour: brand label")
    }

    /// Cream on the brand's terracotta is about 3.4:1: the label of a white record is darker, by no more than needed.
    func testAWhiteRecordHasATerracottaLabelDarkEnoughForCream() {
        XCTAssertLessThan(Contrast.ratio(BrandColor.cream, BrandColor.terracotta), 4.5)
        let label: DiscLabelColors = DiscLabelColors.make(for: .latte(dominant: OKLCH(l: 0.97, c: 0, h: 0)))
        XCTAssertEqual(label, DiscLabelColors.light)
        XCTAssertEqual(label.text, BrandColor.cream)
        let ratio: Double = Contrast.ratio(label.text, label.ring)
        XCTAssertGreaterThanOrEqual(ratio, 4.5)
        XCTAssertLessThan(ratio, 5)
        XCTAssertEqual(label.ring.hueDegrees, BrandColor.terracotta.hueDegrees, accuracy: 0.1)
        XCTAssertEqual(label.markGroove, BrandColor.cream)
        XCTAssertEqual(DiscLabelColors.brand.markGroove, BrandColor.ink)
    }
}
