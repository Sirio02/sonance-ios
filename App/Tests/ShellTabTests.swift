import UIKit
import XCTest
@testable import Sonance

/// The own tab bar (ADR 0004, 0018): four tabs in SPEC 6 order, each with a label and a real SF Symbol.
final class ShellTabTests: XCTestCase {
    func testFourTabsInOrder() {
        XCTAssertEqual(ShellTab.allCases, [.home, .library, .discover, .settings])
    }

    func testTitlesAreUniqueAndNotEmpty() {
        let titles = ShellTab.allCases.map(\.titleKey)
        XCTAssertFalse(titles.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty })
        XCTAssertEqual(Set(titles).count, titles.count)
    }

    func testSymbolsExist() {
        for tab in ShellTab.allCases {
            XCTAssertNotNil(UIImage(systemName: tab.symbol), "missing SF Symbol for \(tab)")
        }
    }

    /// The UI smoke test finds tabs by identifier: the raw values must stay stable.
    func testRawValuesAreStableIdentifiers() {
        XCTAssertEqual(ShellTab.allCases.map(\.rawValue), ["home", "library", "discover", "settings"])
    }
}
