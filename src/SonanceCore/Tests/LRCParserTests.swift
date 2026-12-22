import XCTest
import SonanceCore

/// The LRC reader on synthetic texts (every line is invented).
final class LRCParserTests: XCTestCase {
    private func line(_ startMs: Int, _ text: String) -> LyricLine {
        return LyricLine(startMs: startMs, text: text)
    }

    func testEveryStampForm() {
        let text: String = """
            [00:01]uno
            [00:02.5]due
            [00:03.45]tre
            [00:04.567]quattro
            [00:05:89]cinque
            [1:6]sei
            [100:00.00]sette
            """
        XCTAssertEqual(LRCParser.parse(text), [
            line(1000, "uno"), line(2500, "due"), line(3450, "tre"), line(4567, "quattro"), line(5890, "cinque"),
            line(66_000, "sei"), line(6_000_000, "sette"),
        ])
    }

    func testSeveralStampsOnOneLineAreSortedByTime() {
        let text: String = "[00:30.00][00:10.00] [00:50.00]il faro gira\n[00:20.00]la nebbia sale"
        XCTAssertEqual(LRCParser.parse(text), [
            line(10_000, "il faro gira"), line(20_000, "la nebbia sale"), line(30_000, "il faro gira"),
            line(50_000, "il faro gira"),
        ])
    }

    func testEqualTimesKeepTheFileOrder() {
        let text: String = "[00:02.00]b\n[00:01.00]z\n[00:02.00]a\n[00:02.00]c"
        XCTAssertEqual(LRCParser.parse(text), [line(1000, "z"), line(2000, "b"), line(2000, "a"), line(2000, "c")])
    }

    func testAPositiveOffsetShowsTheLyricsSoonerAndNeverBelowZero() {
        let body: String = "[00:00.20]alba\n[00:10.00]brina"
        XCTAssertEqual(LRCParser.parse("[offset:+500]\n" + body), [line(0, "alba"), line(9500, "brina")])
        XCTAssertEqual(LRCParser.parse("[Offset: 500]\n" + body), [line(0, "alba"), line(9500, "brina")])
        XCTAssertEqual(LRCParser.parse(body + "\n[offset:-1500]"), [line(1700, "alba"), line(11_500, "brina")])
    }

    func testABadOffsetIsIgnored() {
        let bad: [String] = [
            "[offset:]", "[offset:+]", "[offset:abc]", "[offset:999999999999999999999]", "[offset:1.5]",
        ]
        for tag: String in bad {
            XCTAssertEqual(LRCParser.parse(tag + "\n[00:10.00]alba"), [line(10_000, "alba")], tag)
        }
    }

    func testTagsAndLinesWithoutAStampAreLeftOut() {
        let text: String = """
            [ar: Banda Inventata]
            [ti:Brano finto]
            [al:Disco finto]
            [length: 03:20]
            [by:nessuno]
            una riga senza tempo

            [00:05.00]la sola riga
            [Coro]
            """
        XCTAssertEqual(LRCParser.parse(text), [line(5000, "la sola riga")])
    }

    func testABracketAfterTheStampBelongsToTheWords() {
        XCTAssertEqual(LRCParser.parse("[00:01.00][Coro] vela"), [line(1000, "[Coro] vela")])
    }

    func testPerWordStampsAreRemoved() {
        let text: String = "[00:01.00]<00:01.00> la <00:01.40> vela <00:01.90>\n[00:03.00]<00:03.00>on<00:03.20>da <3"
        XCTAssertEqual(LRCParser.parse(text), [line(1000, "la vela"), line(3000, "onda <3")])
    }

    func testCRLFByteOrderMarkAndSpaces() {
        let text: String = "\u{FEFF}[00:01.00]  porto   \r\n  [00:02.00]molo\t\r\n[00:03.00]\r[00:04.00]   \n"
        XCTAssertEqual(
            LRCParser.parse(text), [line(1000, "porto"), line(2000, "molo"), line(3000, ""), line(4000, "")])
    }

    func testAccentsAndOtherScriptsSurvive() {
        XCTAssertEqual(LRCParser.parse("[00:01.00]perché già 灯台"), [line(1000, "perché già 灯台")])
    }

    func testImpossibleStampsNeverTrapNorShow() {
        let bad: [String] = [
            "[99999999999:00]x", "[00:60.00]x", "[00:99]x", "[00:00.1234]x", "[00:123]x", "[0:0:0:0]x", "[:10]x",
            "[00:]x", "[-1:00]x", "[00:10.00x", "[", "]", "[]", "[[00:01]]", "00:01 x", "",
        ]
        for text: String in bad {
            XCTAssertEqual(LRCParser.parse(text), [], text)
        }
        XCTAssertEqual(LRCParser.parse("[00:01.00][00:75.00]vela"), [line(1000, "vela")])
        XCTAssertEqual(LRCParser.parse("[00:75.00][00:02.00]vela"), [line(2000, "vela")])
        XCTAssertEqual(LRCParser.parse("[9999:59.999]fine"), [line(599_999_999, "fine")])
    }

    func testTheNumberOfLinesIsBounded() {
        let many: String = String(repeating: "[00:01.00]a\n", count: LRCParser.maxLines + 500)
        XCTAssertEqual(LRCParser.parse(many).count, LRCParser.maxLines)
        let stacked: String = String(repeating: "[00:01.00]", count: LRCParser.maxLines + 500) + "a"
        XCTAssertEqual(LRCParser.parse(stacked).count, LRCParser.maxLines)
    }

    func testTruncatedTextsNeverTrap() {
        let full: [UInt8] = Array("\u{FEFF}[offset:+100]\r\n[00:01.00][00:02:50]<00:01.20>città [x]\n".utf8)
        for length: Int in 0...full.count {
            let parsed: [LyricLine] = LRCParser.parse(String(decoding: full[0..<length], as: UTF8.self))
            XCTAssertLessThanOrEqual(parsed.count, 2)
        }
    }

    func testRandomTextsNeverTrap() {
        var generator: LyricsFuzzGenerator = LyricsFuzzGenerator(state: 63)
        let alphabet: [String] = ["[", "]", "<", ">", ":", ".", "0", "1", "9", "offset", "+", "-", " ", "\n", "\r", "a"]
        for _ in 0..<500 {
            var text: String = ""
            let pieces: Int = Int.random(in: 0...120, using: &generator)
            for _ in 0..<pieces {
                text += alphabet[Int.random(in: 0..<alphabet.count, using: &generator)]
            }
            var previous: Int = 0
            for parsed: LyricLine in LRCParser.parse(text) {
                XCTAssertGreaterThanOrEqual(parsed.startMs, previous)
                previous = parsed.startMs
            }
        }
        for _ in 0..<200 {
            var bytes: [UInt8] = []
            for _ in 0..<200 { bytes.append(UInt8.random(in: 0...255, using: &generator)) }
            XCTAssertLessThanOrEqual(
                LRCParser.parse(String(decoding: bytes, as: UTF8.self)).count, LRCParser.maxLines)
        }
    }
}

/// SplitMix64: the same inputs on every run.
private struct LyricsFuzzGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value: UInt64 = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
