import SonanceCore
import XCTest

/// `GuestBracket`: guests carried at the end of a catalog title. Invented names only.
final class GuestBracketTests: XCTestCase {
    func testSplitsTheTrailingGuestBracket() {
        let round: (title: String, guests: [String])? = GuestBracket.split("Night Road (feat. Beta Duo & Gamma Solo)")
        XCTAssertEqual(round?.title, "Night Road")
        XCTAssertEqual(round?.guests, ["Beta Duo", "Gamma Solo"])
        let square: (title: String, guests: [String])? = GuestBracket.split("Night Road [Ft Beta Duo, Delta Band]")
        XCTAssertEqual(square?.title, "Night Road")
        XCTAssertEqual(square?.guests, ["Beta Duo", "Delta Band"])
        XCTAssertEqual(GuestBracket.split("Night Road (featuring Beta Duo)")?.guests, ["Beta Duo"])
    }

    func testLeavesOtherBracketsAndBareBracketsAlone() {
        XCTAssertNil(GuestBracket.split("Night Road (Live)"))
        XCTAssertNil(GuestBracket.split("Night Road (feat. Beta Duo) Reprise"), "the bracket must end the title")
        XCTAssertNil(GuestBracket.split("(feat. Beta Duo)"), "nothing would be left")
        XCTAssertNil(GuestBracket.split("Night Road (Feature Mix)"))
        XCTAssertNil(GuestBracket.split(""))
    }

    func testMergeSkipsGuestsAlreadyCredited() {
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Beta Duo"], guests: ["beta duo", "Gamma Solo", "Gamma Solo"]),
            ["Alpha Trio", "Beta Duo", "Gamma Solo"])
    }
}
