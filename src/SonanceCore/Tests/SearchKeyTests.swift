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
}
