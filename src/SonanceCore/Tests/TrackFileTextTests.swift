import XCTest
@testable import SonanceCore

final class TrackFileTextTests: XCTestCase {
    func testFormatComesFromTheCodecThenTheExtension() {
        XCTAssertEqual(TrackFileText.format(codec: "aac", fileExtension: "m4a"), "AAC")
        XCTAssertEqual(TrackFileText.format(codec: "aach", fileExtension: "m4a"), "AAC")
        XCTAssertEqual(TrackFileText.format(codec: "alac", fileExtension: "m4a"), "ALAC")
        XCTAssertEqual(TrackFileText.format(codec: "lpcm", fileExtension: "wav"), "PCM (WAV)")
        XCTAssertEqual(TrackFileText.format(codec: nil, fileExtension: "flac"), "FLAC")
        XCTAssertNil(TrackFileText.format(codec: nil, fileExtension: ""))
    }

    func testSampleRateKeepsOnlyTheDecimalsItHas() {
        XCTAssertEqual(TrackFileText.sampleRate(44_100, decimalSeparator: ","), "44,1 kHz")
        XCTAssertEqual(TrackFileText.sampleRate(48_000, decimalSeparator: ","), "48 kHz")
        XCTAssertEqual(TrackFileText.sampleRate(22_050, decimalSeparator: "."), "22.05 kHz")
        XCTAssertEqual(TrackFileText.sampleRate(11_025, decimalSeparator: "."), "11.025 kHz")
        XCTAssertNil(TrackFileText.sampleRate(0, decimalSeparator: ","))
        XCTAssertNil(TrackFileText.sampleRate(-1, decimalSeparator: ","))
    }

    func testSharedNameHasArtistAndTitle() {
        XCTAssertEqual(TrackFileText.sharedName(artist: "Marea Alta", title: "Dune"), "Marea Alta - Dune")
        XCTAssertEqual(TrackFileText.sharedName(artist: nil, title: "Dune"), "Dune")
        XCTAssertEqual(TrackFileText.sharedName(artist: " ", title: "Dune"), "Dune")
    }

    func testSharedNameIsAlwaysAUsableFileName() {
        XCTAssertEqual(TrackFileText.sharedName(artist: "A/B", title: "Uno: due?"), "A_B - Uno_ due_")
        XCTAssertEqual(TrackFileText.sharedName(artist: nil, title: "../fuori"), "_fuori")
        XCTAssertEqual(TrackFileText.sharedName(artist: nil, title: "a\n\u{0}b"), "ab")
        XCTAssertEqual(TrackFileText.sharedName(artist: "", title: "..."), "Sonance")
    }

    func testALongNameIsCutOnAWholeCharacter() {
        let name: String = TrackFileText.sharedName(artist: nil, title: String(repeating: "é🎵", count: 200))
        XCTAssertLessThanOrEqual(name.utf8.count, TrackFileText.nameLimit)
        XCTAssertTrue(name.hasPrefix("é🎵"))
        XCTAssertTrue(name.allSatisfy { (c: Character) -> Bool in c == "é" || c == "🎵" })
    }
}
