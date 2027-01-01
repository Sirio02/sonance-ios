import SonanceCore
import XCTest

/// `GuestBracket`: guests carried at the end of a catalog title. Invented names only.
final class GuestBracketTests: XCTestCase {
    func testSplitsTheTrailingGuestBracket() {
        let round: (title: String, guests: [String])? = GuestBracket.split("Night Road (feat. Beta Duo & Gamma Solo)")
        XCTAssertEqual(round?.title, "Night Road")
        XCTAssertEqual(round?.guests, ["Beta Duo & Gamma Solo"])
        let square: (title: String, guests: [String])? = GuestBracket.split("Night Road [Ft Beta Duo, Delta Band]")
        XCTAssertEqual(square?.title, "Night Road")
        XCTAssertEqual(square?.guests, ["Beta Duo, Delta Band"])
        XCTAssertEqual(GuestBracket.split("Night Road (featuring Beta Duo)")?.guests, ["Beta Duo"])
    }

    func testJoinPhrasesThatSayGuestsFollow() {
        for phrase: String in [" feat. ", " Feat ", " ft. ", " (featuring "] { XCTAssertTrue(GuestBracket.isMarked(phrase), phrase) }
        for phrase: String in ["", " & ", ", ", " with ", " defeat "] { XCTAssertFalse(GuestBracket.isMarked(phrase), phrase) }
    }

    func testLeavesOtherBracketsAndBareBracketsAlone() {
        XCTAssertNil(GuestBracket.split("Night Road (Live)"))
        XCTAssertNil(GuestBracket.split("Night Road (feat. Beta Duo) Reprise"), "the bracket must end the title")
        XCTAssertNil(GuestBracket.split("(feat. Beta Duo)"), "nothing would be left")
        XCTAssertNil(GuestBracket.split("Night Road (Feature Mix)"))
        XCTAssertNil(GuestBracket.split(""))
    }

    func testMergeSplitsAtCommaAndAmpersandAndSkipsCreditedGuests() {
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Beta Duo"], guestText: "beta duo, Gamma Solo & Gamma Solo"),
            ["Alpha Trio", "Beta Duo", "Gamma Solo"])
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio"], guestText: "Beta Duo and Gamma Solo"),
            ["Alpha Trio", "Beta Duo", "Gamma Solo"])
    }

    func testABandNameWithSeparatorsIsNotBrokenUp() {
        // Already credited as a whole: nothing added.
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Sun, Rain & Snow"], guestText: "Sun, Rain & Snow"),
            ["Alpha Trio", "Sun, Rain & Snow"])
        // Italian "e" and "x" never split.
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio"], guestText: "Lino e le Onde Chete"), ["Alpha Trio", "Lino e le Onde Chete"])
        XCTAssertEqual(GuestBracket.merge(["Alpha Trio"], guestText: "Beta x Gamma"), ["Alpha Trio", "Beta x Gamma"])
        // A piece equal to a credited name is skipped.
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Sun Rain Snow Band"], guestText: "Sun Rain Snow Band, Delta"),
            ["Alpha Trio", "Sun Rain Snow Band", "Delta"])
    }

    func testACreditedBandAmongOtherGuestsStaysWhole() {
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Sun & Rain"], guestText: "Sun & Rain, Delta"),
            ["Alpha Trio", "Sun & Rain", "Delta"])
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Sun & Rain"], guestText: "Delta & SUN & RAIN"),
            ["Alpha Trio", "Sun & Rain", "Delta"])
        // Not between separators: not taken out ("Sun & Rainbow" is another name).
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Sun & Rain"], guestText: "Sun & Rainbow"),
            ["Alpha Trio", "Sun & Rain", "Sun", "Rainbow"])
    }

    func testACreditedBandSpelledDifferentlyStaysWhole() {
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Sun, Rain & Snow"], guestText: "Sun Rain & Snow & Delta"),
            ["Alpha Trio", "Sun, Rain & Snow", "Delta"])
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Sun & Rain"], guestText: "Sun  &  Rain, Delta"),
            ["Alpha Trio", "Sun & Rain", "Delta"])
    }

    func testACreditedNameWithAndStaysWhole() {
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Lumen and the Tide"], guestText: "Lumen and the Tide"),
            ["Alpha Trio", "Lumen and the Tide"])
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Lumen and the Tide"], guestText: "Lumen and the Tide, Delta"),
            ["Alpha Trio", "Lumen and the Tide", "Delta"])
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Sun, Rain and Snow"], guestText: "Sun, Rain & Snow"),
            ["Alpha Trio", "Sun, Rain and Snow"])
    }

    func testAndAtTheEdgesOfANameCounts() {
        XCTAssertEqual(GuestBracket.merge(["Alpha Trio", "And Delta"], guestText: "Delta"), ["Alpha Trio", "And Delta", "Delta"])
        XCTAssertEqual(GuestBracket.merge(["Alpha Trio"], guestText: "Delta, AND"), ["Alpha Trio", "Delta", "AND"])
    }

    func testListCommaAndOddSpacingAroundAnd() {
        // English list comma.
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio"], guestText: "Beta, Gamma, and Delta"), ["Alpha Trio", "Beta", "Gamma", "Delta"])
        // No space after the comma, or a no-break space before "and": still cut.
        XCTAssertEqual(GuestBracket.merge(["Alpha Trio", "Gamma"], guestText: "Beta,and Gamma"), ["Alpha Trio", "Gamma", "Beta"])
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Sun and Rain"], guestText: "Sun\u{00A0}and Rain"), ["Alpha Trio", "Sun and Rain"])
        // A credited "And …" name after a comma is recognised.
        XCTAssertEqual(GuestBracket.merge(["Alpha Trio", "And Delta"], guestText: "Beta, And Delta"), ["Alpha Trio", "And Delta", "Beta"])
    }

    func testAndAndAmpersandInUnusualPlaces() {
        // The first guest keeps a leading "And".
        XCTAssertEqual(GuestBracket.merge(["Alpha Trio"], guestText: "And Delta"), ["Alpha Trio", "And Delta"])
        // The word after a cut starts the next guest.
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "And Delta"], guestText: "Beta & And Delta"), ["Alpha Trio", "And Delta", "Beta"])
        // A dropped "and" still lets the first piece match a credited "And …" name.
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "And Delta"], guestText: "Beta, and Delta & Gamma"),
            ["Alpha Trio", "And Delta", "Beta", "Gamma"])
        // A leading "&" after a comma goes like "and".
        XCTAssertEqual(GuestBracket.merge(["Alpha Trio"], guestText: "Beta, & Gamma"), ["Alpha Trio", "Beta", "Gamma"])
        // A guest that is just "AND" is never folded away inside a run.
        XCTAssertEqual(
            GuestBracket.merge(["Alpha Trio", "Beta Gamma"], guestText: "Beta, AND, Gamma"),
            ["Alpha Trio", "Beta Gamma", "Beta", "AND", "Gamma"])
    }

    func testALongGuestListIsBounded() {
        let text: String = (0..<5_000).map { (number: Int) -> String in "Guest \(number)" }.joined(separator: ", ")
        let merged: [String] = GuestBracket.merge(["Alpha Trio"], guestText: text)
        XCTAssertEqual(merged.count, 1 + GuestBracket.maxPieces)
    }

    func testAnUnspacedAmpersandIsPartOfTheName() {
        XCTAssertEqual(GuestBracket.merge(["Alpha Trio", "Rain"], guestText: "Sun&Rain"), ["Alpha Trio", "Rain", "Sun&Rain"])
    }

    func testPunctuationOnlyCreditsAreIgnored() {
        XCTAssertEqual(GuestBracket.merge(["Alpha Trio", ",", "&"], guestText: "Delta"), ["Alpha Trio", ",", "&", "Delta"])
    }

    func testAGuestWhoseNameIsInsideACreditedNameIsKept() {
        XCTAssertEqual(GuestBracket.merge(["DJ Kaleo"], guestText: "Kaleo"), ["DJ Kaleo", "Kaleo"])
        XCTAssertEqual(GuestBracket.merge(["Queen Lumen"], guestText: "Queen"), ["Queen Lumen", "Queen"])
    }
}
