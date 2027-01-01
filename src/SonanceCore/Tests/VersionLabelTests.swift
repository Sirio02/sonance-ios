import SonanceCore
import XCTest

/// `VersionLabel` (ADR 0066 #6). Every title is invented.
final class VersionLabelTests: XCTestCase {
    func testTheVersionIsShownTrimmed() {
        XCTAssertEqual(VersionLabel.shown(title: "Molo", version: " Live "), "Live")
        XCTAssertNil(VersionLabel.shown(title: "Molo", version: nil))
        XCTAssertNil(VersionLabel.shown(title: "Molo", version: ""))
        XCTAssertNil(VersionLabel.shown(title: "Molo", version: " \n"))
        XCTAssertEqual(VersionLabel.shown(title: "", version: "Live"), "Live")
        XCTAssertEqual(VersionLabel.shown(title: "Molo", version: "!"), "!", "no word to look for")
    }

    func testNotWhenABracketSaysIt() {
        XCTAssertNil(VersionLabel.shown(title: "Molo (Zeno Remix)", version: "Remix"))
        XCTAssertNil(VersionLabel.shown(title: "Molo (ZENO remix) [2004]", version: "Zeno Remix"))
        XCTAssertNil(VersionLabel.shown(title: "Molo [Live in Porto, 2004] parte due", version: "Live 2004"))
        XCTAssertNil(VersionLabel.shown(title: "Molo (Versi\u{00F3}n Ac\u{00FA}stica)", version: "acustica"))
        XCTAssertNil(VersionLabel.shown(title: "Molo (Live (2004))", version: "Live 2004"))
        XCTAssertEqual(VersionLabel.shown(title: "Molo (Remix Zeno)", version: "Zeno Remix"), "Zeno Remix", "another order")
        XCTAssertEqual(VersionLabel.shown(title: "Molo (Zeno) [Remix]", version: "Zeno Mix"), "Zeno Mix")
        XCTAssertEqual(VersionLabel.shown(title: "Molo (Olive)", version: "Live"), "Live", "whole words only")
        XCTAssertEqual(VersionLabel.shown(title: "Molo (Remix", version: "Remix 2"), "Remix 2")
    }

    func testNotWhenTheTitleEndsWithIt() {
        XCTAssertNil(VersionLabel.shown(title: "Molo - Live", version: "live"))
        XCTAssertNil(VersionLabel.shown(title: "Molo (Zeno) Remix", version: "Zeno Remix"))
        XCTAssertNil(VersionLabel.shown(title: "Molo (Remix", version: "Remix"))
        XCTAssertEqual(VersionLabel.shown(title: "Live nel porto", version: "Live"), "Live")
        XCTAssertEqual(VersionLabel.shown(title: "Live", version: "Live"), "Live", "that is the song's name")
    }
}
