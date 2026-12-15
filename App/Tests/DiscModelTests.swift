import CoreGraphics
import Foundation
import SonanceCore
import XCTest
@testable import Sonance

/// The disc of the track (slice 5.1): what `DiscModel` decides to show, the persisted pressing mode and the
/// background render of a request. Invented titles and code-generated covers only.
final class DiscModelTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        try XCTUnwrap(UserDefaults(suiteName: "sonance-disc-tests-\(UUID().uuidString)"))
    }

    private func track(cover: String?, palette: PressingPalette?) -> DiscTrack {
        DiscTrack(trackID: 1, albumID: 2, title: "Strade di sale", artist: "Le Gru Basse", coverFile: cover,
                  palette: palette)
    }

    @MainActor
    func testEmptyQueueShowsTheBrandDisc() throws {
        let model: DiscModel = DiscModel(lab: VinylLab(), defaults: try makeDefaults())
        XCTAssertEqual(model.currentRequest.source, .brand, "nothing set yet: the brand disc")

        let vivid: PressingPalette = PaletteExtractor().extract(PressingFixture.vivid.image())
        model.setTrack(track(cover: "cover.jpg", palette: vivid))
        XCTAssertEqual(model.currentRequest.source, .cover)
        XCTAssertEqual(model.currentRequest.coverFile, "cover.jpg")
        XCTAssertEqual(model.currentRequest.label.title, "Strade di sale")
        XCTAssertEqual(model.currentRequest.label.artist, "Le Gru Basse")

        model.setTrack(nil)
        let request: DiscRenderRequest = model.currentRequest
        XCTAssertEqual(request.source, .brand)
        XCTAssertNil(request.coverFile)
        XCTAssertEqual(request.label.title, "Sonance")
        XCTAssertEqual(request.palette?.kind, .classicBlack)
    }

    @MainActor
    func testTrackWithoutCoverKeepsItsTitleAroundTheBrandMark() throws {
        let model: DiscModel = DiscModel(lab: VinylLab(), defaults: try makeDefaults())
        model.setTrack(track(cover: nil, palette: nil))
        let request: DiscRenderRequest = model.currentRequest
        XCTAssertEqual(request.source, .noCover)
        XCTAssertNil(request.coverFile)
        XCTAssertEqual(request.label.title, "Strade di sale")
    }

    @MainActor
    func testModeIsPersistedAndReloaded() throws {
        let defaults: UserDefaults = try makeDefaults()
        let model: DiscModel = DiscModel(lab: VinylLab(), defaults: defaults)
        XCTAssertEqual(model.mode, .cover, "default")
        model.setMode(.fixed(.sage))
        XCTAssertEqual(model.mode, .fixed(.sage))
        XCTAssertEqual(defaults.string(forKey: DiscModel.modeKey), "fixed.sage")
        model.setTrack(track(cover: "cover.jpg", palette: nil))
        XCTAssertEqual(model.currentRequest.source, .fixed)
        XCTAssertEqual(model.currentRequest.coverFile, "cover.jpg", "the cover stays on the label")

        let reloaded: DiscModel = DiscModel(lab: VinylLab(), defaults: defaults)
        XCTAssertEqual(reloaded.mode, .fixed(.sage))
        reloaded.setMode(.classicBlack)
        XCTAssertEqual(DiscModel(lab: VinylLab(), defaults: defaults).mode, .classicBlack)
    }

    @MainActor
    func testUnknownStoredModeFallsBackToCover() throws {
        let defaults: UserDefaults = try makeDefaults()
        defaults.set("vivid", forKey: DiscModel.modeKey)  // an old fixture name is not a mode
        XCTAssertEqual(DiscModel(lab: VinylLab(), defaults: defaults).mode, .cover)
    }

    @MainActor
    func testLabFixtureOverridesTheTrackAndIsNotPersisted() throws {
        let defaults: UserDefaults = try makeDefaults()
        let model: DiscModel = DiscModel(lab: VinylLab(), defaults: defaults)
        model.setTrack(track(cover: "cover.jpg", palette: nil))
        model.setLabFixture(.gradient)
        XCTAssertEqual(model.currentRequest.source, .lab)
        XCTAssertEqual(model.currentRequest.labFixture, .gradient)
        XCTAssertNil(model.currentRequest.coverFile)
        XCTAssertNil(defaults.string(forKey: DiscModel.modeKey))
        model.setLabFixture(nil)
        XCTAssertEqual(model.currentRequest.source, .coverLowChroma, "back to the track (palette not computed yet)")
    }

    /// The background render: a texture of the requested size; a cover file that cannot be decoded still gives a
    /// disc (brand mark at the centre) and is reported.
    func testRenderOfARequest() throws {
        let side: String = "Lato A · 33⅓"
        let brand: DiscRenderRequest = DiscModel.request(mode: .cover, track: nil, side: side)
        let rendered: RenderedArtwork = DiscArtwork.render(brand, skin: StandardDiscSkin(), pixels: 256)
        let image: CGImage = try XCTUnwrap(rendered.image)
        XCTAssertEqual(image.width, 256)
        XCTAssertEqual(image.height, 256)
        XCTAssertFalse(rendered.coverMissing)

        let missing: DiscRenderRequest = DiscRenderRequest(
            source: .cover, palette: PressingPalette.classicBlack(),
            coverFile: "no-such-cover-\(UUID().uuidString).jpg", labFixture: nil,
            label: DiscLabelText(title: "Strade di sale", artist: "Le Gru Basse", side: side))
        let fallback: RenderedArtwork = DiscArtwork.render(missing, skin: StandardDiscSkin(), pixels: 256)
        XCTAssertNotNil(fallback.image)
        XCTAssertTrue(fallback.coverMissing)
    }

    func testCoverPixelSizeIsTheLabelCentre() {
        // 1024 px disc: radius 511, label 0.335 of it, cover 0.60 of the label: ~205 px across.
        XCTAssertEqual(DiscArtwork.coverPixelSize(discPixels: 1_024), 206)
        XCTAssertEqual(DiscArtwork.coverPixelSize(discPixels: 16), 16, "floor")
    }
}
