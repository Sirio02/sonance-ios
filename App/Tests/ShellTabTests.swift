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

    /// Tab titles are looked up from a runtime key: every one needs an English entry in the catalog.
    func testTitlesHaveEnglish() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "en", ofType: "lproj"), "no en.lproj in the app")
        let english = try XCTUnwrap(Bundle(path: path))
        for tab in ShellTab.allCases {
            let value = english.localizedString(forKey: tab.titleKey, value: "<missing>", table: nil)
            XCTAssertNotEqual(value, "<missing>", "no English for \(tab.titleKey)")
        }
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
