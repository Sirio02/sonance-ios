import SonanceCore
import XCTest

/// A `width` x `height` image filled by `color(x, y)`.
private func makeImage(width: Int = 64, height: Int = 64, _ color: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)) -> RGBAImage {
    var pixels: [UInt8] = []
    pixels.reserveCapacity(width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let c = color(x, y)
            pixels += [c.0, c.1, c.2, c.3]
        }
    }
    return RGBAImage(width: width, height: height, pixels: pixels)
}

private func assertInGamut(_ color: SRGBColor, file: StaticString = #filePath, line: UInt = #line) {
    for value in [color.red, color.green, color.blue] {
        XCTAssertGreaterThanOrEqual(value, 0, file: file, line: line)
        XCTAssertLessThanOrEqual(value, 1, file: file, line: line)
    }
}

final class PaletteExtractorTests: XCTestCase {
    private let extractor = PaletteExtractor()

    // MARK: Colour spaces

    func testOKLabReferenceValues() {
        let white = ColorSpaces.oklab(SRGBColor(red: 1, green: 1, blue: 1))
        XCTAssertEqual(white.l, 1, accuracy: 1e-4)
        XCTAssertEqual(white.a, 0, accuracy: 1e-4)
        XCTAssertEqual(white.b, 0, accuracy: 1e-4)
        // Published OKLab value of sRGB red.
        let red = ColorSpaces.oklab(SRGBColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(red.l, 0.62796, accuracy: 1e-3)
        XCTAssertEqual(red.a, 0.22486, accuracy: 1e-3)
        XCTAssertEqual(red.b, 0.12585, accuracy: 1e-3)
    }

    func testRoundTripThroughOKLCH() {
        let colors = [
            SRGBColor(red: 0.2, green: 0.5, blue: 0.8), SRGBColor(red: 0.9, green: 0.3, blue: 0.1),
            SRGBColor(red: 0.05, green: 0.05, blue: 0.05), SRGBColor(red: 0.6, green: 0.6, blue: 0.2),
        ]
        for color in colors {
            let back = ColorSpaces.srgb(ColorSpaces.lab(ColorSpaces.lch(ColorSpaces.oklab(color))))
            XCTAssertEqual(back.red, color.red, accuracy: 1e-6)
            XCTAssertEqual(back.green, color.green, accuracy: 1e-6)
            XCTAssertEqual(back.blue, color.blue, accuracy: 1e-6)
        }
    }

    func testGamutMappingKeepsLightnessAndHue() {
        let neon = OKLCH(l: 0.6, c: 0.5, h: 2.5)
        XCTAssertFalse(ColorSpaces.isInGamut(ColorSpaces.lab(neon)))
        let mapped = ColorSpaces.gamutMapped(neon)
        XCTAssertTrue(ColorSpaces.isInGamut(ColorSpaces.lab(mapped)))
        XCTAssertEqual(mapped.l, 0.6, accuracy: 1e-12)
        XCTAssertEqual(mapped.h, 2.5, accuracy: 1e-12)
        XCTAssertLessThan(mapped.c, 0.5)
        XCTAssertGreaterThan(mapped.c, 0.05)
    }

    // MARK: Fixtures (SPEC 7.2: monochrome, white, black, vivid, gradient)

    func testWhiteAndBlackCoversGiveWhiteAndBlackRecords() {
        let white: PressingPalette = extractor.extract(PressingFixture.white.image())
        XCTAssertEqual(white.record, HousePress.latte)
        XCTAssertEqual(white.kind, .pressing)
        XCTAssertGreaterThan(white.dominant?.l ?? 0, HousePress.whiteLightness)
        let black: PressingPalette = extractor.extract(PressingFixture.black.image())
        XCTAssertEqual(black.record, HousePress.black)
        XCTAssertEqual(black.kind, .classicBlack)
    }

    func testMonochromeCoverKeepsItsHue() {
        let palette = extractor.extract(PressingFixture.monochrome.image())
        XCTAssertEqual(palette.kind, .pressing)
        let hue = palette.disc.hueDegrees
        XCTAssertGreaterThan(hue, 240)
        XCTAssertLessThan(hue, 290)
    }

    func testVividCoverIsPressedByTheHouse() {
        let palette = extractor.extract(PressingFixture.vivid.image())
        XCTAssertEqual(palette.record.kind, .colour)
        let dominant = palette.dominant
        XCTAssertNotNil(dominant)
        XCTAssertGreaterThan(dominant?.hueDegrees ?? 0, 20)   // the orange-red field
        XCTAssertLessThan(dominant?.hueDegrees ?? 0, 50)
        XCTAssertGreaterThan(dominant?.c ?? 0, HousePress.bodyChroma.upperBound)  // raw colour is too vivid...
        XCTAssertEqual(palette.record, HousePress.press(cover: dominant))  // ...the record is the house's
        XCTAssertEqual(palette.disc, palette.record.body)
        XCTAssertEqual(palette.accents.count, 2)
        for accent in palette.accents {
            XCTAssertLessThanOrEqual(accent.c, extractor.accentMaximumChroma + 1e-9)
            XCTAssertGreaterThanOrEqual(accent.l, extractor.accentLightness.lowerBound - 1e-9)
            XCTAssertLessThanOrEqual(accent.l, extractor.accentLightness.upperBound + 1e-9)
        }
    }

    func testGradientCoverGivesAPressing() {
        let palette = extractor.extract(PressingFixture.gradient.image())
        XCTAssertEqual(palette.kind, .pressing)
        XCTAssertEqual(palette.accents.count, 2)
    }

    func testEveryFixtureIsDeterministicAndInGamut() {
        for fixture in PressingFixture.allCases {
            let image = fixture.image()
            XCTAssertEqual(image.pixels.count, 64 * 64 * 4)
            let first = extractor.extract(image)
            let second = extractor.extract(image)
            XCTAssertEqual(first, second, "\(fixture)")
            XCTAssertTrue(ColorSpaces.isInGamut(ColorSpaces.lab(first.disc), tolerance: 1e-6), "\(fixture)")
            assertInGamut(first.discColor)
            first.accents.forEach { assertInGamut(ColorSpaces.srgb(ColorSpaces.lab($0))) }
        }
    }

    // MARK: Rules

    /// A square of `color` on a ground of `ground`, `share` of the image wide.
    private func cover(_ color: (UInt8, UInt8, UInt8), share: Double, on ground: (UInt8, UInt8, UInt8)) -> RGBAImage {
        let count: Int = Int((share * 4_096).rounded())
        return makeImage { x, y in
            let c: (UInt8, UInt8, UInt8) = y * 64 + x < count ? color : ground
            return (c.0, c.1, c.2, 255)
        }
    }

    private let white: (UInt8, UInt8, UInt8) = (245, 245, 245)
    private let ink: (UInt8, UInt8, UInt8) = (16, 14, 13)
    private let red: (UInt8, UInt8, UInt8) = (200, 40, 40)

    func testTheSharesAreMeasuredBeforeAnyFilter() {
        let shares: CoverShares = extractor.shares(of: cover(red, share: 0.25, on: white))
        XCTAssertEqual(shares.white, 0.75, accuracy: 1e-9)
        XCTAssertEqual(shares.black, 0, accuracy: 1e-9)
        XCTAssertEqual(shares.coloured, 0.25, accuracy: 1e-9)
        let greys: CoverShares = extractor.shares(of: cover((120, 120, 120), share: 0.5, on: ink))
        XCTAssertEqual(greys.black, 1, accuracy: 1e-9, "grey and near-black together")
        XCTAssertEqual(extractor.shares(of: RGBAImage(width: 0, height: 0, pixels: [])), CoverShares(white: 0, black: 0))
    }

    func testAWhiteCoverWithARedPatchIsAWhiteRecord() {
        let palette = extractor.extract(cover(red, share: 0.15, on: white))
        XCTAssertEqual(palette.record.kind, .latte)
        XCTAssertTrue(palette.record.isLight)
        XCTAssertEqual(palette.disc, HousePress.latteBody)
        XCTAssertGreaterThan(palette.dominant?.l ?? 0, 0.95, "the white, not the red")
    }

    func testARedCoverWithAWhiteBorderIsARedRecord() {
        let image = makeImage { x, y in
            x < 6 || y < 6 || x >= 58 || y >= 58 ? (245, 245, 245, 255) : (200, 40, 40, 255)
        }
        let palette = extractor.extract(image)
        XCTAssertEqual(palette.record.kind, .colour)
        XCTAssertEqual(palette.disc.hueDegrees, 27, accuracy: 5)
    }

    func testTheThresholdsOfWhiteAndBlack() {
        XCTAssertEqual(PaletteExtractor.whiteShare, 0.60)
        XCTAssertEqual(PaletteExtractor.blackShare, 0.60)
        XCTAssertEqual(extractor.extract(cover(red, share: 0.39, on: white)).record.kind, .latte)
        XCTAssertEqual(extractor.extract(cover(red, share: 0.41, on: white)).record.kind, .colour)
        XCTAssertEqual(extractor.extract(cover(red, share: 0.39, on: ink)).record.kind, .black)
        XCTAssertEqual(extractor.extract(cover(red, share: 0.41, on: ink)).record.kind, .colour)
    }

    /// Half white and half black, with a thread of red: the larger half decides, not the red.
    func testACoverWithHardlyAnyColourIsWhiteOrBlack() {
        func halves(white rows: Int) -> RGBAImage {
            makeImage { x, y in
                if y < rows { return (245, 245, 245, 255) }
                return y == 63 ? (200, 40, 40, 255) : (16, 14, 13, 255)
            }
        }
        XCTAssertEqual(extractor.extract(halves(white: 35)).record.kind, .latte)
        XCTAssertEqual(extractor.extract(halves(white: 28)).record.kind, .black)
    }

    func testALightPastelCoverIsPressedAtTheLightestBody() {
        let image = makeImage { _, _ in (250, 180, 200, 255) }
        let palette = extractor.extract(image)
        XCTAssertEqual(palette.record.kind, .colour)
        XCTAssertEqual(palette.disc.l, HousePress.bodyLightness.upperBound, accuracy: 1e-9)
    }

    func testGreyCoverGivesClassicBlack() {
        let image = makeImage { x, _ in
            let v = UInt8(60 + x * 2)
            return (v, v, v, 255)
        }
        XCTAssertEqual(extractor.extract(image).record, HousePress.black)
    }

    func testEmptyOrTransparentImageGivesClassicBlack() {
        XCTAssertEqual(extractor.extract(RGBAImage(width: 0, height: 0, pixels: [])), .classicBlack())
        let transparent = makeImage { _, _ in (255, 0, 0, 0) }
        XCTAssertEqual(extractor.extract(transparent), .classicBlack())
    }

    func testLargeImagesAreSubsampled() {
        let image = makeImage(width: 256, height: 200) { _, _ in (0, 120, 200, 255) }
        let palette = extractor.extract(image)
        XCTAssertEqual(palette.kind, .pressing)
        XCTAssertEqual(palette, extractor.extract(image))
    }
}
