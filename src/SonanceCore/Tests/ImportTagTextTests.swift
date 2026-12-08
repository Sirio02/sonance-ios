import SonanceCore
import XCTest

final class ImportTagTextTests: XCTestCase {
    func testCleanTrimsAndDropsEmptyText() {
        XCTAssertEqual(ImportTagText.clean("  Title \n"), "Title")
        XCTAssertEqual(ImportTagText.clean("\u{0}Name\u{0}\u{0}"), "Name")
        XCTAssertEqual(ImportTagText.clean("Two  words"), "Two  words")
        XCTAssertNil(ImportTagText.clean(""))
        XCTAssertNil(ImportTagText.clean(" \t\n\u{0}"))
        XCTAssertNil(ImportTagText.clean(nil))
        XCTAssertEqual(ImportTagText.clean("Caf\u{00E9}"), "Caf\u{00E9}")  // nothing is normalized
        XCTAssertEqual(ImportTagText.clean("Cafe\u{0301}"), "Cafe\u{0301}")
    }

    func testArtistNamesSplitOnSemicolons() {
        XCTAssertEqual(ImportTagText.artistNames(from: "Alpha Trio; Beta Quartet"), ["Alpha Trio", "Beta Quartet"])
        XCTAssertEqual(ImportTagText.artistNames(from: " Solo "), ["Solo"])
        XCTAssertEqual(ImportTagText.artistNames(from: "A;;B; ;A"), ["A", "B"])
        XCTAssertEqual(ImportTagText.artistNames(from: ""), [])
        XCTAssertEqual(ImportTagText.artistNames(from: nil), [])
        XCTAssertEqual(ImportTagText.artistNames(from: "Jay-Z & Friends"), ["Jay-Z & Friends"])
    }

    func testBaseName() {
        XCTAssertEqual(ImportTagText.baseName(ofFileName: "01 Song.m4a"), "01 Song")
        XCTAssertEqual(ImportTagText.baseName(ofFileName: "a.b.mp3"), "a.b")
        XCTAssertEqual(ImportTagText.baseName(ofFileName: "noext"), "noext")
        XCTAssertEqual(ImportTagText.baseName(ofFileName: ".hidden"), ".hidden")
        XCTAssertEqual(ImportTagText.baseName(ofFileName: ""), "")
    }
}
