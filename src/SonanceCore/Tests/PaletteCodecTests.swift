import SonanceCore
import XCTest

final class PaletteCodecTests: XCTestCase {
    private let tolerance: Double = 6e-5  // half of the 1e-4 storage grid, plus slack

    private func assertClose(_ a: OKLCH?, _ b: OKLCH?, file: StaticString = #filePath, line: UInt = #line) {
        guard let x: OKLCH = a, let y: OKLCH = b else {
            XCTAssertNil(a, file: file, line: line)
            XCTAssertNil(b, file: file, line: line)
            return
        }
        XCTAssertEqual(x.l, y.l, accuracy: tolerance, file: file, line: line)
        XCTAssertEqual(x.c, y.c, accuracy: tolerance, file: file, line: line)
        XCTAssertEqual(x.h, y.h, accuracy: tolerance, file: file, line: line)
    }

    private func assertRoundTrip(_ palette: PressingPalette, file: StaticString = #filePath, line: UInt = #line) {
        let text: String = PaletteCodec.encode(palette)
        XCTAssertTrue(text.hasPrefix("v2;"), file: file, line: line)
        XCTAssertFalse(text.contains("\n"), file: file, line: line)
        guard let decoded: PressingPalette = PaletteCodec.decode(text) else {
            XCTFail("decode failed for \(text)", file: file, line: line)
            return
        }
        XCTAssertEqual(decoded.record.kind, palette.record.kind, file: file, line: line)
        XCTAssertFalse(decoded.isOutdated, file: file, line: line)
        assertClose(decoded.dominant, palette.dominant, file: file, line: line)
        assertClose(decoded.disc, palette.disc, file: file, line: line)
        XCTAssertEqual(decoded.accents.count, palette.accents.count, file: file, line: line)
        for (index, accent) in palette.accents.enumerated() where index < decoded.accents.count {
            assertClose(decoded.accents[index], accent, file: file, line: line)
        }
        // Encoding is idempotent on the grid.
        XCTAssertEqual(PaletteCodec.encode(decoded), text, file: file, line: line)
    }

    func testEveryFixturePaletteRoundTrips() {
        let extractor: PaletteExtractor = PaletteExtractor()
        for fixture: PressingFixture in PressingFixture.allCases {
            assertRoundTrip(extractor.extract(fixture.image()))
        }
    }

    func testClassicBlackWithAndWithoutDominant() {
        assertRoundTrip(PressingPalette.classicBlack())
        assertRoundTrip(PressingPalette.classicBlack(dominant: OKLCH(l: 0.5, c: 0.01, h: 1.25)))
    }

    private func coloured(_ dominant: OKLCH, accents: [OKLCH]) -> PressingPalette {
        PressingPalette(record: HousePress.press(cover: dominant), dominant: dominant, accents: accents)
    }

    func testNoAccentsAndManyAccents() {
        assertRoundTrip(coloured(OKLCH(l: 0.4, c: 0.1, h: 3), accents: []))
        let accents: [OKLCH] = (0..<5).map { OKLCH(l: 0.5 + Double($0) * 0.05, c: 0.1, h: Double($0)) }
        assertRoundTrip(coloured(OKLCH(l: 0.4, c: 0.1, h: 3), accents: accents))
    }

    func testAccentsAreCappedAtEight() {
        let accents: [OKLCH] = (0..<12).map { OKLCH(l: 0.5, c: 0.1, h: Double($0) / 4) }
        let palette: PressingPalette = coloured(OKLCH(l: 0.4, c: 0.1, h: 3), accents: accents)
        let decoded: PressingPalette? = PaletteCodec.decode(PaletteCodec.encode(palette))
        XCTAssertEqual(decoded?.accents.count, PaletteCodec.maximumAccents)
    }

    /// A coloured record without its dominant is stored with its body, which is pressed into itself.
    func testARecordWithoutADominantKeepsItsBody() {
        let record: RecordPress = HousePress.press(cover: OKLCH(l: 0.7, c: 0.2, h: 2))
        let palette: PressingPalette = PressingPalette(record: record, dominant: nil, accents: [])
        let decoded: PressingPalette? = PaletteCodec.decode(PaletteCodec.encode(palette))
        assertClose(decoded?.disc, record.body)
    }

    func testNonFiniteNumbersEncodeAsZero() {
        let palette: PressingPalette = PressingPalette(
            record: HousePress.black, dominant: OKLCH(l: Double.nan, c: Double.infinity, h: -Double.infinity), accents: [])
        XCTAssertEqual(PaletteCodec.encode(palette), "v2;k;0,0,0;")
        XCTAssertNotNil(PaletteCodec.decode(PaletteCodec.encode(palette)))
    }

    func testKnownEncoding() {
        XCTAssertEqual(PaletteCodec.encode(PressingPalette.classicBlack()), "v2;k;-;")
        let white: PressingPalette = PressingPalette.latte(dominant: OKLCH(l: 0.97, c: 0.01, h: 1.5))
        XCTAssertEqual(PaletteCodec.encode(white), "v2;l;9700,100,15000;")
        XCTAssertEqual(PaletteCodec.decode("v2;l;9700,100,15000;"), white)
        let palette: PressingPalette = coloured(
            OKLCH(l: 0.5, c: 0.12, h: 2), accents: [OKLCH(l: 0.62, c: 0.1, h: 0), OKLCH(l: 0.8, c: 0, h: 0)])
        XCTAssertEqual(PaletteCodec.encode(palette), "v2;c;5000,1200,20000;6200,1000,0|8000,0,0")
    }

    /// What builds up to 67 stored: pressed at once from the old dominant, marked to be computed again.
    func testTheOldFormIsReadAsOutdated() {
        let coloured: PressingPalette? = PaletteCodec.decode("v1;p;5000,1200,20000;4000,1100,20000;6200,1000,0|8000,0,0")
        XCTAssertEqual(coloured?.record, HousePress.press(cover: OKLCH(l: 0.5, c: 0.12, h: 2)))
        XCTAssertEqual(coloured?.accents.count, 2)
        XCTAssertEqual(coloured?.isOutdated, true)
        XCTAssertTrue(PressingPalette.needsComputing(coloured))

        let white: PressingPalette? = PaletteCodec.decode("v1;k;9700,20,15000;1700,0,0;6200,0,0|8000,0,0")
        XCTAssertEqual(white?.record, HousePress.latte, "a white cover was black vinyl")
        XCTAssertEqual(white?.accents, [])
        let none: PressingPalette? = PaletteCodec.decode("v1;k;-;1700,0,0;6200,0,0|8000,0,0")
        XCTAssertEqual(none?.record, HousePress.press(cover: nil))

        XCTAssertTrue(PressingPalette.needsComputing(nil))
        XCTAssertFalse(PressingPalette.needsComputing(PaletteCodec.decode("v2;k;-;")))
    }

    func testJunkDecodesToNil() {
        let nineAccents: String = Array(repeating: "1,2,3", count: 9).joined(separator: "|")
        let junk: [String] = [
            "", "v2", "v2;", "v3;c;1,2,3;", "V2;c;1,2,3;", "v2;x;1,2,3;", "v2;c;1,2;", "v2;c;1,2,3,4;", "v2;c;-;", "v2;p;1,2,3;",
            "v2;c;a,b,c;", "v2;c;1,2,3", "v2;c;1,2,3;;", "v2;c;;", "v2;c;1,,3;", "v2;c;1.5,2,3;",
            "v2;c;99999999999,0,0;", "v2;c;2000000,0,0;", "v2;c;1,2,3;1,2", "v2;c;1,2,3;1,2,3|", "v2;c;1,2,3;|1,2,3",
            "v2;c;1,2,3;" + nineAccents,
            "v1", "v1;", "v1;x;-;1,2,3;", "v1;c;-;1,2,3;", "v1;p;-;1,2;", "v1;p;-;1,2,3", "v1;p;;1,2,3;", "v1;p;1,2;1,2,3;",
            "v1;p;-;1,2,3;" + nineAccents,
            "\u{0}", "v2;c;\u{1F3B5};",
        ]
        for text: String in junk {
            XCTAssertNil(PaletteCodec.decode(text), "should reject \(text.debugDescription)")
        }
    }

    func testTruncationAndRandomBytesNeverTrap() {
        let valid: String = PaletteCodec.encode(PaletteExtractor().extract(PressingFixture.vivid.image()))
        var prefix: String = ""
        for character: Character in valid {
            prefix.append(character)
            _ = PaletteCodec.decode(prefix)
        }
        var state: UInt64 = 42
        let alphabet: [Character] = Array("v12;pckl-,|0123456789.+x \u{1F3B5}")
        for _ in 0..<3000 {
            var text: String = ""
            for _ in 0..<(Int(truncatingIfNeeded: state >> 59) &+ 20) {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                text.append(alphabet[Int(truncatingIfNeeded: state >> 33) % alphabet.count])
            }
            _ = PaletteCodec.decode(text)
        }
    }
}
