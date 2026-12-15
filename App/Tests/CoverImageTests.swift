import CoreGraphics
import Foundation
import SonanceCore
import XCTest
@testable import Sonance

/// The palette computed at the first play of an album (slice 5.1) and the disc's view of a track.
final class CoverImageTests: XCTestCase {
    /// A decoded cover gives the same palette the import computes from the same pixels.
    func testPaletteOfADecodedCoverMatchesTheImportPalette() throws {
        for fixture in PressingFixture.allCases {
            let image: CGImage = try XCTUnwrap(DiscArtwork.cgImage(fixture.image(size: 64)), fixture.rawValue)
            let rgba: RGBAImage = try XCTUnwrap(CoverImage.rgbaImage(image), fixture.rawValue)
            XCTAssertEqual(rgba.width, 64)
            XCTAssertEqual(rgba.height, 64)
            let decoded: PressingPalette = PaletteExtractor().extract(rgba)
            let direct: PressingPalette = PaletteExtractor().extract(fixture.image(size: 64))
            XCTAssertEqual(decoded.kind, direct.kind, fixture.rawValue)
            XCTAssertEqual(decoded.disc.l, direct.disc.l, accuracy: 0.02, fixture.rawValue)
            XCTAssertEqual(decoded.disc.c, direct.disc.c, accuracy: 0.02, fixture.rawValue)
        }
    }

    func testMissingCoverFileGivesNoImageAndNoPalette() {
        XCTAssertNil(CoverImage.cgImage(file: "no-such-cover-\(UUID().uuidString).jpg", pixels: 64))
        XCTAssertNil(CoverImage.palette(file: "no-such-cover-\(UUID().uuidString).jpg"))
    }

    @MainActor
    func testDiscTrackCarriesWhatThePressingNeeds() {
        let palette: PressingPalette = PaletteExtractor().extract(PressingFixture.vivid.image())
        let row: TrackRow = TrackRow(
            id: 7, title: "Brano", artist: "Artista", albumID: 3, coverFile: "cover.jpg", sortKey: "brano",
            palette: palette)
        let track: DiscTrack = DiscTrack(row)
        XCTAssertEqual(track.trackID, 7)
        XCTAssertEqual(track.albumID, 3)
        XCTAssertEqual(track.pressingInput, PressingTrackInput(hasCover: true, palette: palette))
        let bare: DiscTrack = DiscTrack(TrackRow(id: 8, title: "Altro", artist: nil, sortKey: "altro"))
        XCTAssertEqual(bare.pressingInput, PressingTrackInput(hasCover: false, palette: nil))
        XCTAssertEqual(row.with(palette: nil).palette, nil)
        XCTAssertEqual(row.with(palette: nil).coverFile, "cover.jpg")
    }
}
