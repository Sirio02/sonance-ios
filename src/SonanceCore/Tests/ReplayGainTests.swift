import SonanceCore
import XCTest

final class ReplayGainTests: XCTestCase {
    func testGainFormats() {
        XCTAssertEqual(ReplayGain.parseGain("-6.54 dB"), -6.54)
        XCTAssertEqual(ReplayGain.parseGain("+1.20 dB"), 1.2)
        XCTAssertEqual(ReplayGain.parseGain("-6.54"), -6.54)
        XCTAssertEqual(ReplayGain.parseGain("6.54"), 6.54)
        XCTAssertEqual(ReplayGain.parseGain("1.2dB"), 1.2)
        XCTAssertEqual(ReplayGain.parseGain("  -6.54 DB  "), -6.54)
        XCTAssertEqual(ReplayGain.parseGain("-6.54 db\u{0}"), -6.54)
        XCTAssertEqual(ReplayGain.parseGain("\u{2212}6.54 dB"), -6.54)  // U+2212 minus
        XCTAssertEqual(ReplayGain.parseGain(".5 dB"), 0.5)
        XCTAssertEqual(ReplayGain.parseGain("5. dB"), 5.0)
        XCTAssertEqual(ReplayGain.parseGain("0.00 dB"), 0.0)
    }

    func testMalformedGains() {
        let bad = [
            "", " ", "dB", "abc", "--5", "+-5", "1.2.3", "6,54 dB", "NaN", "inf", "1e3", "- 5", "0x10",
            "5 dBx", "dB 5", "1.2 d B", ".", "-", "+ dB",
        ]
        for text in bad {
            XCTAssertNil(ReplayGain.parseGain(text), "gain \(text.debugDescription)")
        }
        XCTAssertNil(ReplayGain.parseGain(String(repeating: "9", count: 40)))
    }

    func testPeaks() {
        XCTAssertEqual(ReplayGain.parsePeak("0.988"), 0.988)
        XCTAssertEqual(ReplayGain.parsePeak("0.988000"), 0.988)
        XCTAssertEqual(ReplayGain.parsePeak("1"), 1.0)
        XCTAssertEqual(ReplayGain.parsePeak(" 1.000000 "), 1.0)
        XCTAssertNil(ReplayGain.parsePeak("-0.5"))
        XCTAssertNil(ReplayGain.parsePeak("abc"))
        XCTAssertNil(ReplayGain.parsePeak(""))
    }

    func testITunNormFormula() throws {
        // f0 = 0x64 = 100, f1 = 0x50 = 80: -10 * log10(100 / 1000) = +10 dB.
        let text = " 00000064 00000050 00001A2B 00001A2B 00000100 00000100 00007A12 00007A12 00000100 00000100"
        let gain = try XCTUnwrap(ReplayGain.parseITunNorm(text))
        XCTAssertEqual(gain, 10.0, accuracy: 1e-9)
        // The larger of the first two fields decides.
        let swapped = try XCTUnwrap(ReplayGain.parseITunNorm("00000050 00000064"))
        XCTAssertEqual(swapped, 10.0, accuracy: 1e-9)
        // 0x3E8 = 1000 -> 0 dB.
        XCTAssertEqual(try XCTUnwrap(ReplayGain.parseITunNorm("000003E8 000003E8")), 0.0, accuracy: 1e-9)
        // 0x3E80 = 16000 -> -10 * log10(16) = -12.0412 dB.
        XCTAssertEqual(try XCTUnwrap(ReplayGain.parseITunNorm("00003E80 00003E80")), -12.0412, accuracy: 1e-3)
        // Lower case and no leading space.
        XCTAssertNotNil(ReplayGain.parseITunNorm("0000007b 0000007b 0 0 0 0 0 0 0 0"))
    }

    func testMalformedITunNorm() {
        let bad = [
            "", " ", "ZZZZZZZZ ZZZZZZZZ", "00000064", "00000000 00000000", "000000000 000000001",
            "not a number at all", "00000064 0000005G", "-1 -1",
        ]
        for text in bad {
            XCTAssertNil(ReplayGain.parseITunNorm(text), "iTunNORM \(text.debugDescription)")
        }
    }
}
