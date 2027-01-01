import SonanceCore
import XCTest

final class AlphaIndexTests: XCTestCase {
    func testLetters() {
        XCTAssertEqual(AlphaIndex.letter(forKey: "aurora"), "A")
        XCTAssertEqual(AlphaIndex.letter(forKey: "Zeta"), "Z")
        XCTAssertEqual(AlphaIndex.letter(forKey: "7 rings"), "#")
        XCTAssertEqual(AlphaIndex.letter(forKey: ""), "#")
        XCTAssertEqual(AlphaIndex.letter(forKey: "\u{00E9}tude"), "#")
        XCTAssertEqual(AlphaIndex.letter(forKey: "\u{65E5}\u{672C}"), "#")
    }

    func testSectionsAreContiguousRuns() {
        let keys: [String] = ["1 a", "2 b", "alba", "albe", "bis", "zed", "\u{65E5}"]
        let sections: [AlphaSection] = AlphaIndex.sections(forKeys: keys)
        XCTAssertEqual(
            sections,
            [
                AlphaSection(letter: "#", start: 0, end: 2), AlphaSection(letter: "A", start: 2, end: 4),
                AlphaSection(letter: "B", start: 4, end: 5), AlphaSection(letter: "Z", start: 5, end: 6),
                AlphaSection(letter: "#", start: 6, end: 7),
            ])
        XCTAssertEqual(AlphaIndex.stripLetters(sections), ["#", "A", "B", "Z"])
        XCTAssertEqual(sections[1].range, 2..<4)
    }

    func testEmptyAndSingle() {
        XCTAssertEqual(AlphaIndex.sections(forKeys: []), [])
        XCTAssertEqual(AlphaIndex.sections(forKeys: ["x"]), [AlphaSection(letter: "X", start: 0, end: 1)])
    }

    func testStripIndex() {
        XCTAssertEqual(AlphaIndex.stripIndex(fraction: 0, count: 4), 0)
        XCTAssertEqual(AlphaIndex.stripIndex(fraction: 0.5, count: 4), 2)
        XCTAssertEqual(AlphaIndex.stripIndex(fraction: 1, count: 4), 3)
        XCTAssertEqual(AlphaIndex.stripIndex(fraction: -3, count: 4), 0)
        XCTAssertEqual(AlphaIndex.stripIndex(fraction: .nan, count: 4), 0)
        XCTAssertEqual(AlphaIndex.stripIndex(fraction: 0.4, count: 0), 0)
    }
}
