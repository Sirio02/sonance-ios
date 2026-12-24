import XCTest
@testable import SonanceCore

/// Names in the shapes seen on 400 real items on 2026-12-24; every name is invented.
final class DiscoverNamesTests: XCTestCase {
    private func check(
        _ title: String, by creators: [String] = [], id: String = "item", is expected: String, artist: String?,
        line: UInt = #line
    ) {
        let names: (title: String, artist: String?) = DiscoverNames.record(title: title, creators: creators, id: id)
        XCTAssertEqual(names.title, expected, line: line)
        XCTAssertEqual(names.artist, artist, line: line)
    }

    func testCatalogueNumbersGo() {
        check("[ABC012] Banda Uno - Porto", by: ["Banda Uno"], is: "Porto", artist: "Banda Uno")
        check("(abc label 03-004) Banda Uno - Porto", is: "Porto", artist: "Banda Uno")
        check("Banda Uno - Porto [ABC012]", by: ["Banda Uno"], is: "Porto", artist: "Banda Uno")
        check("Porto (ab-12)", by: ["Banda Uno"], id: "ab12_porto", is: "Porto", artist: "Banda Uno")
        check("ABC012 - Banda Uno - Porto", id: "ABC012-BandaUno-Porto", is: "Porto", artist: "Banda Uno")
        check("ABC012 Porto", by: ["Banda Uno"], id: "Abc012Porto", is: "Porto", artist: "Banda Uno")
        check("[ABC012]_Banda_Uno_-_Porto_ep", is: "Porto ep", artist: "Banda Uno")
    }

    func testTheRestOfTheTitleStays() {
        check("Porto (Vol. 2)", by: ["Banda Uno"], id: "porto-vol-2", is: "Porto (Vol. 2)", artist: "Banda Uno")
        check("Porto (2024)", by: ["Banda Uno"], id: "porto-2024", is: "Porto (2024)", artist: "Banda Uno")
        check("Porto (Part 1 + Part 2)", by: ["Banda Uno"], id: "Porto-Part1Part2", is: "Porto (Part 1 + Part 2)",
              artist: "Banda Uno")
        check("[Live] Porto", by: ["Banda Uno"], is: "[Live] Porto", artist: "Banda Uno")
        check("[ABC012]", by: ["Banda Uno"], is: "[ABC012]", artist: "Banda Uno")
        check("1999 Porto", by: ["Banda Uno"], id: "1999-porto", is: "1999 Porto", artist: "Banda Uno")
    }

    func testTheArtistInFrontGoesOnlyWhenItIsTheArtist() {
        check("banda uno - Porto", by: ["Banda Uno"], is: "Porto", artist: "Banda Uno")
        check("The Banda & Co - Porto", by: ["Banda and Co"], is: "Porto", artist: "Banda and Co")
        check("Porto - Sera", by: ["Banda Uno"], is: "Porto - Sera", artist: "Banda Uno")
        check("Banda-Uno Porto", by: ["Banda"], is: "Banda-Uno Porto", artist: "Banda")
    }

    func testWithoutAnAuthorTheTitleNamesHim() {
        check("Banda Uno \u{2013} Porto - Sera", is: "Porto - Sera", artist: "Banda Uno")
        check("Porto", is: "Porto", artist: nil)
        check("Banda Uno - 2012", is: "Banda Uno - 2012", artist: nil)
        check("Banda Uno - Porto", by: ["", " - "], is: "Porto", artist: "Banda Uno")
    }

    func testVariousArtistsIsOneName() {
        check("V/A - Porto", is: "Porto", artist: "Various Artists")
        check("Various Artists - Porto", by: ["Various"], is: "Porto", artist: "Various Artists")
        check("Porto", by: ["Banda Uno", "Banda Due"], is: "Porto", artist: "Banda Uno, Banda Due")
    }

    func testEntitiesAndABrokenEncodingAreRepaired() {
        XCTAssertEqual(DiscoverNames.clean("Sale &amp; Pepe &quot;Uno&quot;\n"), "Sale & Pepe \"Uno\"")
        XCTAssertEqual(DiscoverNames.clean("\u{C3}\u{BC}ber"), "\u{FC}ber")
        XCTAssertEqual(DiscoverNames.clean("\u{FC}ber caff\u{E8}"), "\u{FC}ber caff\u{E8}", "already right")
        XCTAssertEqual(DiscoverNames.clean("\u{5BC2} Porto"), "\u{5BC2} Porto")
    }

    func testTitlesFromFileNames() {
        func title(_ name: String) -> String? {
            return DiscoverNames.trackTitle(fileName: name, artist: "Banda Uno")
        }
        XCTAssertEqual(title("01 - Banda Uno - Porto_di_Sera.mp3"), "Porto di Sera")
        XCTAssertEqual(title("CD1/Banda Uno - 02 - Porto.mp3"), "Porto")
        XCTAssertEqual(title("03.Porto.mp3"), "Porto")
        XCTAssertEqual(title("7even.mp3"), "7even")
        XCTAssertEqual(title("Altra Banda - Porto.mp3"), "Altra Banda - Porto")
        XCTAssertNil(title("03.mp3"))
        XCTAssertNil(title("Track 03.mp3"))
        XCTAssertNil(title(""))
    }
}
