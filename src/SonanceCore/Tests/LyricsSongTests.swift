import XCTest
import SonanceCore

/// Every name is invented.
final class LyricsSongTests: XCTestCase {
    private func key(_ title: String, _ version: String? = nil, _ artist: String = "Banda Uno") -> String {
        return LyricsSong.key(title: title, version: version, artist: artist)
    }

    func testAnotherSpellingIsTheSameSong() {
        XCTAssertTrue(LyricsSong.isSame(key("Lanterna"), key("LANTERNA (feat. Ada)")))
        XCTAssertTrue(LyricsSong.isSame(key("Lanterna"), key("Lanterna", "Remastered 2011")))
        XCTAssertTrue(LyricsSong.isSame(key("Lanterna (Live)"), key("Lanterna", "Live")))
        XCTAssertTrue(LyricsSong.isSame(key("Lanterna"), key("Lanterna", nil, "The Banda Uno")))
        XCTAssertTrue(LyricsSong.isSame(key("Lanterna (Live)"), key("Lanterna (feat. Ada) (dal vivo)")))
        XCTAssertTrue(LyricsSong.isSame(key("Lanterna (Remastered 2011)"), key("Lanterna")))
        XCTAssertTrue(LyricsSong.isSame(nil, key("Lanterna")), "unknown: kept")
    }

    func testAnotherTitleArtistOrRecordingIsAnotherSong() {
        XCTAssertFalse(LyricsSong.isSame(key("Lanterna"), key("Ombra")))
        XCTAssertFalse(LyricsSong.isSame(key("Lanterna"), key("Lanterna", nil, "Ada")))
        XCTAssertFalse(LyricsSong.isSame(key("Lanterna"), key("Lanterna", "Live")))
        XCTAssertFalse(LyricsSong.isSame(key("Lanterna"), key("Lanterna", "Remix")))
        XCTAssertFalse(LyricsSong.isSame(key("Lanterna"), key("Lanterna (dal vivo)")))
        XCTAssertFalse(LyricsSong.isSame(key("Live Lanterna"), key("Live Lanterna", "Live")))
        XCTAssertFalse(LyricsSong.isSame(key("Lanterna (Parte 1)"), key("Lanterna (Parte 2)")))
    }
}
