import SonanceCore
import XCTest

final class SearchKeyTests: XCTestCase {
    func testNFDAndNFCGiveTheSameKey() {
        let composed: String = "Perch\u{00E9}"
        let decomposed: String = "Perche\u{0301}"
        XCTAssertNotEqual(Array(composed.unicodeScalars), Array(decomposed.unicodeScalars))
        XCTAssertEqual(SearchKey.make(composed), "perche")
        XCTAssertEqual(SearchKey.make(decomposed), "perche")
    }

    func testItalianAccentsAndCase() {
        XCTAssertEqual(SearchKey.make("\u{00C8} una citt\u{00E0}"), "e una citta")
        XCTAssertEqual(SearchKey.make("Perch\u{00C9}"), "perche")
        XCTAssertEqual(SearchKey.make("PI\u{00D9} FORTE"), "piu forte")
        XCTAssertEqual(SearchKey.make("Citta\u{0300}"), "citta")  // decomposed grave
    }

    func testSlashAndHyphenArePreserved() {
        XCTAssertEqual(SearchKey.make("AC/DC"), "ac/dc")
        XCTAssertEqual(SearchKey.make("Jay-Z"), "jay-z")
    }

    func testTypographicDashesBecomeHyphen() {
        XCTAssertEqual(SearchKey.make("Jay\u{2013}Z"), "jay-z")  // en dash
        XCTAssertEqual(SearchKey.make("Jay\u{2014}Z"), "jay-z")  // em dash
        XCTAssertEqual(SearchKey.make("Jay\u{2010}Z"), "jay-z")  // hyphen
        XCTAssertEqual(SearchKey.make("Jay\u{2212}Z"), "jay-z")  // minus sign
    }

    func testTypographicApostrophesAndQuotes() {
        XCTAssertEqual(SearchKey.make("L\u{2019}amore"), SearchKey.make("L'amore"))
        XCTAssertEqual(SearchKey.make("L\u{2018}amore"), "l'amore")
        XCTAssertEqual(SearchKey.make("\u{201C}Titolo\u{201D}"), "\"titolo\"")
    }

    func testEmojiAreUntouched() {
        XCTAssertEqual(SearchKey.make("\u{1F3B5} Song \u{1F525}"), "\u{1F3B5} song \u{1F525}")
    }

    func testWhitespaceIsCollapsedAndTrimmed() {
        XCTAssertEqual(SearchKey.make("  a   b\u{00A0}c \t\n d  "), "a b c d")
        XCTAssertEqual(SearchKey.make("one\r\ntwo"), "one two")
    }

    func testEmptyAndBlankGiveEmptyKey() {
        XCTAssertEqual(SearchKey.make(""), "")
        XCTAssertEqual(SearchKey.make("   \t\n  "), "")
    }

    func testKeyIsIdempotent() {
        let samples: [String] = ["Perch\u{00E9}?", "L\u{2019}amore \u{2014} Live", "AC/DC", "\u{1F3B5}", "  x  "]
        for sample: String in samples {
            let once: String = SearchKey.make(sample)
            XCTAssertEqual(SearchKey.make(once), once, "key of a key must not change")
        }
    }

    func testDifferentTextsKeepDifferentKeys() {
        XCTAssertNotEqual(SearchKey.make("Anna"), SearchKey.make("Anne"))
        XCTAssertNotEqual(SearchKey.make("ac dc"), SearchKey.make("ac/dc"))
    }

    // MARK: Other scripts keep their marks

    func testJapaneseDakutenIsNotFolded() {
        let ha: String = "\u{30CF}"  // katakana HA
        let ba: String = "\u{30D0}"  // katakana BA (HA + voiced mark)
        let baDecomposed: String = "\u{30CF}\u{3099}"
        XCTAssertNotEqual(SearchKey.make(ha), SearchKey.make(ba))
        XCTAssertEqual(SearchKey.make(ba), SearchKey.make(baDecomposed), "NFD and NFC still agree")
        XCTAssertNotEqual(SearchKey.make("\u{306F}"), SearchKey.make("\u{3070}"))  // hiragana HA / BA
    }

    func testCyrillicBreveIsNotFolded() {
        XCTAssertNotEqual(SearchKey.make("\u{0439}"), SearchKey.make("\u{0438}"))  // short i / i
        XCTAssertEqual(SearchKey.make("\u{0419}"), SearchKey.make("\u{0439}"), "case still folds")
        XCTAssertEqual(SearchKey.make("\u{0438}\u{0306}"), SearchKey.make("\u{0439}"))
    }

    func testDevanagariVowelSignsAreNotFolded() {
        let ka: String = "\u{0915}"
        let kaa: String = "\u{0915}\u{093E}"  // KA + vowel sign AA
        let ki: String = "\u{0915}\u{093F}"  // KA + vowel sign I
        XCTAssertNotEqual(SearchKey.make(ka), SearchKey.make(kaa))
        XCTAssertNotEqual(SearchKey.make(kaa), SearchKey.make(ki))
        XCTAssertNotEqual(SearchKey.make(ka), "")
    }

    func testLatinAndGreekAccentsStillFold() {
        XCTAssertEqual(SearchKey.make("\u{00C0}\u{00C8}\u{00CC}\u{00D2}\u{00D9}"), "aeiou")
        XCTAssertEqual(SearchKey.make("Se\u{00F1}or \u{00C5}ngstr\u{00F6}m"), "senor angstrom")
        XCTAssertEqual(SearchKey.make("\u{1EA0}"), "a")  // Latin Extended Additional
        XCTAssertEqual(SearchKey.make("\u{03AC}\u{03BB}\u{03C6}\u{03B1}"), SearchKey.make("\u{03B1}\u{03BB}\u{03C6}\u{03B1}"))
        XCTAssertEqual(SearchKey.make("\u{0386}"), "\u{03B1}")  // Greek capital alpha with tonos
        XCTAssertEqual(SearchKey.make("a\u{0301}\u{0323}"), "a")  // stacked marks after a Latin base
    }

    // MARK: Invisible format characters

    func testByteOrderMarkAndZeroWidthScalarsAreDropped() {
        let plain: String = SearchKey.make("Perch\u{00E9} Song")
        XCTAssertEqual(SearchKey.make("\u{FEFF}Perch\u{00E9} Song"), plain)
        XCTAssertEqual(SearchKey.make("Per\u{200B}ch\u{00E9}\u{2060} So\u{200C}ng"), plain)
        XCTAssertEqual(SearchKey.make("\u{200E}Perch\u{00E9}\u{200F} Song\u{00AD}"), plain)
        XCTAssertEqual(SearchKey.make("\u{FEFF}"), "")
        XCTAssertEqual(SearchKey.make("\u{200B}\u{200D}"), "")
    }

    func testZeroWidthJoinerIsKeptOnlyInsideEmojiSequences() {
        let family: String = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        XCTAssertEqual(SearchKey.make(family), family)
        XCTAssertEqual(SearchKey.make("x" + family + "x"), "x" + family + "x")
        XCTAssertEqual(SearchKey.make("a\u{200D}b"), "ab")
        XCTAssertEqual(SearchKey.make("1\u{200D}2"), "12")
        XCTAssertEqual(SearchKey.make("\u{200D}\u{1F468}"), "\u{1F468}")
        XCTAssertEqual(SearchKey.make("\u{1F468}\u{200D}"), "\u{1F468}")
    }
}
