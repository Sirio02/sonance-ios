import Foundation
import SonanceCore
import XCTest

final class FTSQueryTests: XCTestCase {
    func testPlainWordsAreQuotedAndLastIsPrefix() {
        XCTAssertEqual(FTSQuery.make(from: "hello"), "\"hello\"*")
        XCTAssertEqual(FTSQuery.make(from: "hello world"), "\"hello\" AND \"world\"*")
        XCTAssertEqual(FTSQuery.make(from: "  one   two  three "), "\"one\" AND \"two\" AND \"three\"*")
    }

    func testEmptyOrPunctuationOnlyGivesNil() {
        XCTAssertNil(FTSQuery.make(from: ""))
        XCTAssertNil(FTSQuery.make(from: "   \t\n"))
        XCTAssertNil(FTSQuery.make(from: "\""))
        XCTAssertNil(FTSQuery.make(from: "\"\"\""))
        XCTAssertNil(FTSQuery.make(from: "*"))
        XCTAssertNil(FTSQuery.make(from: "- + ( ) : ^ ~ , ."))
        XCTAssertNil(FTSQuery.make(from: "\u{1F3B5}\u{1F525}"))
        XCTAssertNil(FTSQuery.make(from: "\u{0301}"))  // a lone combining mark
    }

    func testOperatorWordsAreLiteral() {
        XCTAssertEqual(FTSQuery.make(from: "a AND b"), "\"a\" AND \"AND\" AND \"b\"*")
        XCTAssertEqual(FTSQuery.make(from: "NOT x"), "\"NOT\" AND \"x\"*")
        XCTAssertEqual(FTSQuery.make(from: "x OR y"), "\"x\" AND \"OR\" AND \"y\"*")
        XCTAssertEqual(FTSQuery.make(from: "NEAR("), "\"NEAR\"*")
        XCTAssertEqual(FTSQuery.make(from: "NEAR(a b, 3)"), "\"NEAR\" AND \"a\" AND \"b\" AND \"3\"*")
    }

    func testSyntaxCharactersAreSeparators() {
        XCTAssertEqual(FTSQuery.make(from: "title:foo"), "\"title\" AND \"foo\"*")
        XCTAssertEqual(FTSQuery.make(from: "-foo"), "\"foo\"*")
        XCTAssertEqual(FTSQuery.make(from: "foo*"), "\"foo\"*")
        XCTAssertEqual(FTSQuery.make(from: "^foo"), "\"foo\"*")
        XCTAssertEqual(FTSQuery.make(from: "\"abc"), "\"abc\"*")
        XCTAssertEqual(FTSQuery.make(from: "\"abc def\" ghi\""), "\"abc\" AND \"def\" AND \"ghi\"*")
        XCTAssertEqual(FTSQuery.make(from: "Jay-Z"), "\"Jay\" AND \"Z\"*")
        XCTAssertEqual(FTSQuery.make(from: "AC/DC"), "\"AC\" AND \"DC\"*")
        XCTAssertEqual(FTSQuery.make(from: "L'amore"), "\"L\" AND \"amore\"*")
    }

    func testAccentsAndNumbersAreKept() {
        XCTAssertEqual(FTSQuery.make(from: "Perch\u{00E9}"), "\"Perch\u{00E9}\"*")
        XCTAssertEqual(FTSQuery.make(from: "Perche\u{0301}"), "\"Perche\u{0301}\"*")
        XCTAssertEqual(FTSQuery.make(from: "track 07"), "\"track\" AND \"07\"*")
    }

    func testCaps() {
        let many: String = (0..<40).map { "w\($0)" }.joined(separator: " ")
        let query: String = FTSQuery.make(from: many) ?? ""
        XCTAssertEqual(query.components(separatedBy: " AND ").count, FTSQuery.maximumTokens)
        let long: String = String(repeating: "a", count: 500)
        XCTAssertEqual(FTSQuery.make(from: long), "\"" + String(repeating: "a", count: FTSQuery.maximumTokenLength) + "\"*")
    }

    /// Random strings over a nasty alphabet: the result is nil or a well-formed list of quoted words.
    func testRandomInputNeverProducesSyntax() {
        let alphabet: [Character] = Array("ab Z9\"*:()^-+~,.{}[]<>\\'/\t\n\u{00E9}\u{0301}\u{1F3B5}ORANDNEAR")
        var state: UInt64 = 0x1234_5678_9ABC_DEF0
        func next() -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int(truncatingIfNeeded: state >> 33)
        }
        for _ in 0..<2000 {
            var text: String = ""
            let length: Int = next() % 40
            for _ in 0..<length {
                text.append(alphabet[next() % alphabet.count])
            }
            guard let query: String = FTSQuery.make(from: text) else { continue }
            let quotes: Int = query.filter { $0 == "\"" }.count
            XCTAssertEqual(quotes % 2, 0, "unbalanced quotes for \(text.debugDescription)")
            XCTAssertTrue(query.hasPrefix("\""))
            XCTAssertTrue(query.hasSuffix("\"*"))
            // Outside the quoted words only " AND " may appear.
            var inside: Bool = false
            var outside: String = ""
            for character: Character in query {
                if character == "\"" { inside.toggle(); continue }
                if !inside { outside.append(character) }
            }
            let stripped: String = outside.replacingOccurrences(of: " AND ", with: "").replacingOccurrences(of: "*", with: "")
            XCTAssertEqual(stripped, "", "syntax outside quotes for \(text.debugDescription): \(query)")
            for forbidden: Character in ["(", ")", ":", "^", "+", "-", "~", "{", "}"] {
                XCTAssertFalse(query.contains(forbidden))
            }
        }
    }
}
