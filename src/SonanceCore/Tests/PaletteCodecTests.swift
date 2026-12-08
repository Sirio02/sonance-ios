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
        XCTAssertTrue(text.hasPrefix("v1;"), file: file, line: line)
        XCTAssertFalse(text.contains("\n"), file: file, line: line)
        guard let decoded: PressingPalette = PaletteCodec.decode(text) else {
            XCTFail("decode failed for \(text)", file: file, line: line)
            return
        }
        XCTAssertEqual(decoded.kind, palette.kind, file: file, line: line)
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

    func testNoAccentsAndManyAccents() {
        assertRoundTrip(PressingPalette(kind: .pressing, dominant: nil, disc: OKLCH(l: 0.3, c: 0.05, h: 2), accents: []))
        let accents: [OKLCH] = (0..<5).map { OKLCH(l: 0.5 + Double($0) * 0.05, c: 0.1, h: Double($0)) }
        assertRoundTrip(PressingPalette(kind: .pressing, dominant: OKLCH(l: 0.4, c: 0.1, h: 3), disc: OKLCH(l: 0.3, c: 0.05, h: 2), accents: accents))
    }

    func testAccentsAreCappedAtEight() {
        let accents: [OKLCH] = (0..<12).map { OKLCH(l: 0.5, c: 0.1, h: Double($0) / 4) }
        let palette: PressingPalette = PressingPalette(kind: .pressing, dominant: nil, disc: OKLCH(l: 0.3, c: 0.05, h: 2), accents: accents)
        let decoded: PressingPalette? = PaletteCodec.decode(PaletteCodec.encode(palette))
        XCTAssertEqual(decoded?.accents.count, PaletteCodec.maximumAccents)
    }

    func testNonFiniteNumbersEncodeAsZero() {
        let palette: PressingPalette = PressingPalette(
            kind: .pressing, dominant: nil, disc: OKLCH(l: Double.nan, c: Double.infinity, h: -Double.infinity), accents: [])
        XCTAssertEqual(PaletteCodec.encode(palette), "v1;p;-;0,0,0;")
        XCTAssertNotNil(PaletteCodec.decode(PaletteCodec.encode(palette)))
    }

    func testKnownEncoding() {
        let palette: PressingPalette = PressingPalette(
            kind: .classicBlack, dominant: nil, disc: OKLCH(l: 0.17, c: 0, h: 0),
            accents: [OKLCH(l: 0.62, c: 0, h: 0), OKLCH(l: 0.8, c: 0, h: 0)])
        XCTAssertEqual(PaletteCodec.encode(palette), "v1;k;-;1700,0,0;6200,0,0|8000,0,0")
    }

    func testJunkDecodesToNil() {
        let nineAccents: String = Array(repeating: "1,2,3", count: 9).joined(separator: "|")
        let junk: [String] = [
            "", "v1", "v1;", "v2;p;-;1,2,3;", "V1;p;-;1,2,3;", "v1;x;-;1,2,3;", "v1;p;-;1,2;", "v1;p;-;1,2,3,4;",
            "v1;p;-;a,b,c;", "v1;p;-;1,2,3", "v1;p;-;1,2,3;;", "v1;p;;1,2,3;", "v1;p;-;1,,3;", "v1;p;-;1.5,2,3;",
            "v1;p;-;99999999999,0,0;", "v1;p;-;2000000,0,0;", "v1;p;-;1,2,3;1,2", "v1;p;-;1,2,3;1,2,3|", "v1;p;-;1,2,3;|1,2,3",
            "v1;p;1,2;1,2,3;", "v1;p;-;1,2,3;" + nineAccents,
            "\u{0}", "v1;p;-;\u{1F3B5};",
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
        let alphabet: [Character] = Array("v1;pk-,|0123456789.+x \u{1F3B5}")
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
