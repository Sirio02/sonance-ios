import SonanceCore
import XCTest

final class HousePressTests: XCTestCase {
    private func color(_ hex: UInt32) -> SRGBColor {
        SRGBColor(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }

    private func oklch(_ hex: UInt32) -> OKLCH { ColorSpaces.lch(ColorSpaces.oklab(color(hex))) }

    /// At most 2/255 per channel from the board's colour.
    private func assertColor(_ actual: OKLCH, _ hex: UInt32, _ name: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let a: SRGBColor = actual.srgb
        let b: SRGBColor = color(hex)
        let difference: Double = max(abs(a.red - b.red), max(abs(a.green - b.green), abs(a.blue - b.blue)))
        XCTAssertLessThanOrEqual(difference, 2.0 / 255, "\(name): \(a.hex)", file: file, line: line)
    }

    private func assertPress(_ cover: UInt32, _ kind: RecordPress.Kind, body: UInt32, accent: UInt32,
                             file: StaticString = #filePath, line: UInt = #line) {
        let press: RecordPress = HousePress.press(cover: oklch(cover))
        XCTAssertEqual(press.kind, kind, file: file, line: line)
        XCTAssertEqual(press.isLight, kind == .latte, file: file, line: line)
        assertColor(press.body, body, "body", file: file, line: line)
        assertColor(press.accent, accent, "accent", file: file, line: line)
    }

    func testTheCoversOfTheBoard() {
        assertPress(0x2E5E63, .colour, body: 0x2E5E63, accent: 0x93C5CA)
        assertPress(0x6B3F5B, .colour, body: 0x6B3F5B, accent: 0xD6ACC5)
        assertPress(0x7C8B62, .colour, body: 0x67754D, accent: 0xB2C199)
        assertPress(0xF2EEE6, .latte, body: 0xE9E0CF, accent: 0xEFE7D8)
        assertPress(0x7A2E33, .colour, body: 0x723638, accent: 0xDEACAC)
        assertPress(0x141210, .black, body: 0x1D1815, accent: 0xD9CDB9)
    }

    func testNothingPlayingIsABlackRecordWithTheAccentAtRest() {
        let press: RecordPress = HousePress.press(cover: nil)
        XCTAssertEqual(press.kind, .black)
        XCTAssertFalse(press.isLight)
        XCTAssertEqual(press.body, HousePress.blackBody)
        XCTAssertEqual(press.accent, Themes.notte.accent)
    }

    func testGreyCoversAreBlackAndNearWhiteOnesLatte() {
        XCTAssertEqual(HousePress.press(cover: OKLCH(l: 0.5, c: 0.01, degrees: 20)).kind, .black)
        XCTAssertEqual(HousePress.press(cover: OKLCH(l: 0.95, c: 0, degrees: 0)).kind, .latte)
        XCTAssertEqual(HousePress.press(cover: OKLCH(l: 0.95, c: 0.08, degrees: 100)).kind, .colour)
        XCTAssertEqual(HousePress.press(cover: OKLCH(l: 0.15, c: 0.08, degrees: 260)).kind, .black)
    }

    func testAnyCoverGivesAReadableAccentAndABodyOfTheHouse() {
        let background: OKLCH = Themes.notte.background
        let surface: OKLCH = Themes.notte.surface
        let tolerance: Double = 1e-6
        for hueStep in 0..<36 {
            for chromaStep in 0..<6 {
                for lightnessStep in 0..<10 {
                    let cover = OKLCH(l: 0.05 + 0.1 * Double(lightnessStep), c: 0.06 * Double(chromaStep),
                                      degrees: 10 * Double(hueStep))
                    let press: RecordPress = HousePress.press(cover: cover)
                    let name: String = "l\(cover.l) c\(cover.c) h\(cover.hueDegrees)"
                    XCTAssertGreaterThanOrEqual(Contrast.ratio(press.accent, background), 4.5, name)
                    XCTAssertGreaterThanOrEqual(Contrast.ratio(press.accent, surface), 4.5, name)
                    XCTAssertGreaterThanOrEqual(Contrast.ratio(Themes.notte.onAccent, press.accent), 4.5, name)
                    guard press.kind == .colour else { continue }
                    XCTAssertGreaterThanOrEqual(press.body.l, 0.40 - tolerance, name)
                    XCTAssertLessThanOrEqual(press.body.l, 0.54 + tolerance, name)
                    XCTAssertGreaterThanOrEqual(press.body.c, 0.035 - tolerance, name)
                    XCTAssertLessThanOrEqual(press.body.c, 0.085 + tolerance, name)
                }
            }
        }
    }

    func testTheRecordsWithoutAColourAreTheOnesOfTheirCovers() {
        XCTAssertEqual(HousePress.press(cover: OKLCH(l: 0.95, c: 0, degrees: 0)), HousePress.latte)
        XCTAssertEqual(HousePress.press(cover: OKLCH(l: 0.1, c: 0, degrees: 0)), HousePress.black)
    }

    func testTheNowCircleShowsOnALightRecord() {
        XCTAssertGreaterThanOrEqual(Contrast.ratio(HousePress.nowOnLight, HousePress.latteBody), 4.5)
    }
}
