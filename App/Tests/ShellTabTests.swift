import SonanceCore
import XCTest
@testable import Sonance

/// The own tab bar (ADR 0004, 0018): four tabs in SPEC 6 order, each with a label and its own glyph.
final class ShellTabTests: XCTestCase {
    func testFourTabsInOrder() {
        XCTAssertEqual(ShellTab.allCases, [.home, .library, .discover, .listens])
    }

    func testTitlesAreUniqueAndNotEmpty() {
        let titles = ShellTab.allCases.map(\.titleKey)
        XCTAssertFalse(titles.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty })
        XCTAssertEqual(Set(titles).count, titles.count)
    }

    func testEachTabHasItsOwnGlyph() {
        let glyphs: [Glyph] = ShellTab.allCases.map(\.glyph)
        XCTAssertEqual(glyphs, [.home, .library, .discover, .listens])
    }

    /// The UI smoke test finds tabs by identifier: the raw values must stay stable.
    func testRawValuesAreStableIdentifiers() {
        XCTAssertEqual(ShellTab.allCases.map(\.rawValue), ["home", "library", "discover", "listens"])
    }
}
