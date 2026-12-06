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

    /// Turned to 3 o'clock, a top-style line runs down the right edge, ascenders outward.
    func testCenterAngleTurnsTheLine() {
        let placed = ArcText.place([ArcText.Glyph(x: 0, advance: 10)], lineWidth: 10, baselineRadius: 100,
                                   side: .top, centerAngle: Double.pi / 2)
        XCTAssertEqual(placed[0].rotation, Double.pi / 2, accuracy: 1e-12)
        XCTAssertEqual(placed[0].originX, 100, accuracy: 1e-9)
        XCTAssertEqual(placed[0].originY, -5, accuracy: 1e-9)
        XCTAssertTrue(ArcText.place([ArcText.Glyph(x: 0, advance: 1)], lineWidth: 1, baselineRadius: 10, side: .top,
                                    centerAngle: .nan).isEmpty)
    }

    func testSweepAndAvailableWidth() {
        XCTAssertEqual(ArcText.sweep(width: 100, radius: 50), 2, accuracy: 1e-12)
        XCTAssertEqual(ArcText.sweep(width: 100, radius: 0), 0)
        XCTAssertEqual(ArcText.availableWidth(radius: 50, maximumSweep: 2), 100, accuracy: 1e-12)
        XCTAssertEqual(ArcText.availableWidth(radius: 50, maximumSweep: 100), 100 * Double.pi, accuracy: 1e-9)
        XCTAssertEqual(ArcText.availableWidth(radius: -1, maximumSweep: 1), 0)
    }

    func testDegenerateInputGivesNoGlyphs() {
        let glyphs = [ArcText.Glyph(x: 0, advance: 10)]
        XCTAssertTrue(ArcText.place(glyphs, lineWidth: 10, baselineRadius: 0, side: .top).isEmpty)
        XCTAssertTrue(ArcText.place(glyphs, lineWidth: .nan, baselineRadius: 10, side: .top).isEmpty)
        XCTAssertTrue(ArcText.place([ArcText.Glyph(x: .infinity, advance: 1)], lineWidth: 1, baselineRadius: 10,
                                    side: .bottom).isEmpty)
        XCTAssertTrue(ArcText.place([], lineWidth: 0, baselineRadius: 10, side: .top).isEmpty)
    }

    /// The label text reads at AA on its band for any cover colour, and classic black gets the brand label.
    func testLabelColoursMeetAAForAnyPressing() {
        for step in 0..<36 {
            let hue = Double(step) * 10
            for chroma in [0.03, 0.08, 0.14, 0.30] {
                for lightness in [0.35, 0.6, 0.8] {
                    let accent = OKLCH(l: lightness, c: chroma, degrees: hue)
                    let pressing = PressingPalette(kind: .pressing, dominant: accent,
                                                   disc: OKLCH(l: 0.3, c: 0.08, degrees: hue),
                                                   accents: [accent, OKLCH(l: 0.7, c: chroma / 2, degrees: hue)])
                    let colours = DiscLabelColors.make(for: pressing)
                    let ratio = Contrast.ratio(colours.text, colours.ring)
                    XCTAssertGreaterThanOrEqual(ratio, DiscLabelColors.minimumContrast,
                                                "hue \(hue) chroma \(chroma) L \(lightness): \(ratio)")
                    XCTAssertGreaterThan(colours.ring.l, colours.text.l)
                }
            }
        }
        XCTAssertEqual(DiscLabelColors.make(for: .classicBlack()), DiscLabelColors.brand)
        XCTAssertGreaterThanOrEqual(Contrast.ratio(DiscLabelColors.brand.text, DiscLabelColors.brand.ring), 4.5)
        let grey = PressingPalette(kind: .pressing, dominant: OKLCH(l: 0.5, c: 0.005, h: 0),
                                   disc: OKLCH(l: 0.3, c: 0, h: 0), accents: [OKLCH(l: 0.6, c: 0.01, h: 0)])
        XCTAssertEqual(DiscLabelColors.make(for: grey), DiscLabelColors.brand, "no usable colour: brand label")
    }
}
