import CoreGraphics
import Foundation
import SonanceCore
import XCTest
@testable import Sonance

/// The disc of the track (slice 5.1): what `DiscModel` decides to show and the
/// background render of a request. Invented titles and code-generated covers only.
final class DiscModelTests: XCTestCase {
    /// No listens, no groove (`PatinaAndGrooveTests`, `GrooveTests`).
    @MainActor
    private func makeModel() -> DiscModel {
        DiscModel(lab: VinylLab(), listens: { (_: Int64) in 0 }, shapes: { (_: Int64, _: Bool) in nil })
    }

    private func track(cover: String?, palette: PressingPalette?) -> DiscTrack {
        DiscTrack(trackID: 1, albumID: 2, title: "Strade di sale", artist: "Le Gru Basse", coverFile: cover,
                  palette: palette)
    }

    @MainActor
    func testEmptyQueueShowsTheBrandDisc() {
        let model: DiscModel = makeModel()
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
        XCTAssertEqual(request.label, DiscLabelText.brand)
        XCTAssertEqual(request.palette.kind, .classicBlack)
    }

    @MainActor
    func testTrackWithoutCoverKeepsItsTitleAroundTheBrandMark() {
        let model: DiscModel = makeModel()
        model.setTrack(track(cover: nil, palette: nil))
        let request: DiscRenderRequest = model.currentRequest
        XCTAssertEqual(request.source, .noCover)
        XCTAssertNil(request.coverFile)
        XCTAssertEqual(request.label.title, "Strade di sale")
    }

    /// The background render: a texture of the requested size; a cover file that cannot be decoded still gives a
    /// disc (brand mark at the centre) and is reported.
    func testRenderOfARequest() throws {
        let brand: DiscRenderRequest = DiscModel.request(track: nil)
        let rendered: RenderedArtwork = DiscArtwork.render(brand, skin: StandardDiscSkin(), pixels: 256)
        let image: CGImage = try XCTUnwrap(rendered.image)
        XCTAssertEqual(image.width, 256)
        XCTAssertEqual(image.height, 256)
        XCTAssertFalse(rendered.coverMissing)

        let missing: DiscRenderRequest = DiscRenderRequest(
            source: .cover, palette: PressingPalette.classicBlack(),
            coverFile: "no-such-cover-\(UUID().uuidString).jpg",
            label: DiscLabelText(title: "Strade di sale", artist: "Le Gru Basse"))
        let fallback: RenderedArtwork = DiscArtwork.render(missing, skin: StandardDiscSkin(), pixels: 256)
        XCTAssertNotNil(fallback.image)
        XCTAssertTrue(fallback.coverMissing)
    }

    /// Mean of a channel (0 red, 1 green, 2 blue) on a ring, `radius` in disc radii.
    private func mean(_ image: RGBAImage, channel: Int, radius: Double) -> Double {
        let middle: Double = Double(image.width) / 2
        let values: [Double] = (0..<720).map { (step: Int) -> Double in
            let angle: Double = Double(step) * Double.pi / 360
            let x: Int = Int(middle + cos(angle) * radius * (middle - 1))
            let y: Int = Int(middle + sin(angle) * radius * (middle - 1))
            return Double(image.pixels[(y * image.width + x) * 4 + channel])
        }
        return values.reduce(0, +) / Double(values.count)
    }

    private func texture(_ palette: PressingPalette, patina: DiscPatina? = nil) throws -> RGBAImage {
        let request: DiscRenderRequest = DiscRenderRequest(
            source: .cover, palette: palette, coverFile: nil, label: DiscLabelText(title: "", artist: ""), patina: patina)
        let image: CGImage = try XCTUnwrap(DiscArtwork.render(request, skin: StandardDiscSkin(), pixels: 512).image)
        return try XCTUnwrap(CoverImage.rgbaImage(image))
    }

    /// The disc has the colour of the house press, not a shade of its own (ADR 0061 #7).
    func testTheVinylHasTheBodyOfItsRecord() throws {
        let vivid: PressingPalette = PaletteExtractor().extract(PressingFixture.vivid.image())
        let white: PressingPalette = PaletteExtractor().extract(PressingFixture.white.image())
        let black: PressingPalette = PressingPalette.classicBlack()
        for palette: PressingPalette in [vivid, white, black] {
            let image: RGBAImage = try texture(palette)
            let radii: [Double] = stride(from: 0.40, through: 0.95, by: 0.01).map { (r: Double) -> Double in r }
            let expected: [Double] = [palette.discColor.red, palette.discColor.green, palette.discColor.blue]
            for channel: Int in 0..<3 {
                let shown: Double = radii.map { (r: Double) -> Double in mean(image, channel: channel, radius: r) }
                    .reduce(0, +) / Double(radii.count)
                XCTAssertEqual(shown / 255, expected[channel], accuracy: 0.16, "\(palette.record.kind) \(channel)")
            }
        }
    }

    /// A black record is seen on the app's ink background: its rim is lighter than it.
    func testTheRimOfABlackRecordShows() throws {
        let image: RGBAImage = try texture(.classicBlack())
        XCTAssertGreaterThan(mean(image, channel: 0, radius: 0.994), BrandColor.ink.srgb.red * 255 + 20)
    }

    /// The marks of the listens are light on dark vinyl and dark on white vinyl.
    func testPatinaDarkensAWhiteRecord() throws {
        let worn: DiscPatina = try XCTUnwrap(DiscPatina(trackID: 3, level: 6))
        func change(_ palette: PressingPalette) throws -> Int {
            let clean: RGBAImage = try texture(palette)
            let marked: RGBAImage = try texture(palette, patina: worn)
            return zip(clean.pixels, marked.pixels).reduce(0) { (sum: Int, pair: (UInt8, UInt8)) -> Int in
                sum + Int(pair.1) - Int(pair.0)
            }
        }
        XCTAssertGreaterThan(try change(.classicBlack()), 0)
        XCTAssertLessThan(try change(.latte(dominant: OKLCH(l: 0.97, c: 0, h: 0))), 0)
    }

    /// A white cover, no cover, a very long title: a label is always drawn, title and artist only.
    func testLabelsOfEveryKindAreDrawn() throws {
        let long: String = String(repeating: "Strade di sale ", count: 12)
        for palette: PressingPalette in [.classicBlack(), .latte(dominant: OKLCH(l: 0.97, c: 0, h: 0))] {
            let request: DiscRenderRequest = DiscRenderRequest(
                source: .noCover, palette: palette, coverFile: nil, label: DiscLabelText(title: long, artist: long))
            let image: CGImage = try XCTUnwrap(DiscArtwork.render(request, skin: StandardDiscSkin(), pixels: 512).image)
            let pixels: RGBAImage = try XCTUnwrap(CoverImage.rgbaImage(image))
            // Between the two lines, at 3 o'clock: the paper of the label.
            let ring: SRGBColor = DiscLabelColors.make(for: palette).ring.srgb
            let offset: Int = (256 * 512 + 256 + Int(255 * 0.335 * 0.7)) * 4
            XCTAssertEqual(Double(pixels.pixels[offset]) / 255, ring.red, accuracy: 0.03)
            XCTAssertEqual(Double(pixels.pixels[offset + 2]) / 255, ring.blue, accuracy: 0.03)
        }
    }

    /// The brand label: the motto lies on a straight line between the mark and the edge, and nowhere else.
    func testTheMottoIsSetUnderTheMark() throws {
        let size: Int = 1_024
        func pixels(_ label: DiscLabelText) throws -> [UInt8] {
            let request: DiscRenderRequest = DiscRenderRequest(
                source: .noCover, palette: .classicBlack(), coverFile: nil, label: label)
            let image: CGImage = try XCTUnwrap(DiscArtwork.render(request, skin: StandardDiscSkin(), pixels: size).image)
            return try XCTUnwrap(CoverImage.rgbaImage(image)).pixels
        }
        let brand: [UInt8] = try pixels(.brand)
        let bare: [UInt8] = try pixels(DiscLabelText(title: DiscLabelText.brand.title, artist: ""))
        let radius: Double = 511 * 0.335
        var inked: Int = 0
        for index: Int in 0..<(size * size) where abs(Int(brand[index * 4]) - Int(bare[index * 4])) > 40 {
            inked += 1
            let x: Double = (Double(index % size) - 511.5) / radius
            let y: Double = (Double(index / size) - 511.5) / radius
            XCTAssertTrue(abs(x) < 0.66 && y > 0.44 && y < 0.92, "ink at \(x), \(y)")
        }
        XCTAssertGreaterThan(inked, 300)
    }

    /// At launch the brand disc is on screen while the restored track is still being read: the accent of the last launch stays.
    /// It goes when the queue is known to be empty.
    @MainActor
    func testTheAccentWaitsForTheQueue() async throws {
        let theme: ThemeStore = ThemeStore.shared
        defer { theme.setRecord(nil) }
        let vivid: PressingPalette = PaletteExtractor().extract(PressingFixture.vivid.image())
        theme.setRecord(vivid.record)
        let saved: ThemeColors = theme.colors
        XCTAssertNotEqual(saved.palette, Themes.notte)

        let model: DiscModel = makeModel()
        model.requestTexture(pixels: 256)
        for _ in 0..<300 where model.image == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(model.image, "the brand disc")
        XCTAssertEqual(theme.colors, saved, "the queue is not known yet")
        model.setTrack(nil)
        XCTAssertEqual(theme.colors.palette, Themes.notte, "nothing plays")

        let white: PressingPalette = PaletteExtractor().extract(PressingFixture.white.image())
        model.setTrack(track(cover: nil, palette: white))
        for _ in 0..<300 where theme.colors.palette == Themes.notte { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(theme.colors.palette, Themes.record(accent: HousePress.latteAccent))
    }

    func testCoverPixelSizeIsTheLabelCentre() {
        // 1024 px disc: radius 511, label 0.335 of it, cover 0.42 of the label: ~144 px across.
        XCTAssertEqual(DiscArtwork.coverPixelSize(discPixels: 1_024), 144)
        XCTAssertEqual(DiscArtwork.coverPixelSize(discPixels: 16), 16, "floor")
    }
}
