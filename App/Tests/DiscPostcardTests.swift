import CoreGraphics
import Foundation
import ImageIO
import SonanceCore
import UIKit
import XCTest
@testable import Sonance

/// The postcard (ADR 0049 #5): contrast on every paper, words that always fit, the picture and its file. Invented
/// names, no real covers.
final class DiscPostcardTests: XCTestCase {
    private func content(title: String = "Strade di sale", artist: String? = "Le Gru Basse") -> DiscPostcardContent {
        let palette: PressingPalette = PaletteExtractor().extract(PressingFixture.vivid.image(size: 64))
        return DiscPostcardContent.track(
            DiscTrack(trackID: 1, albumID: 2, title: title, artist: artist, coverFile: nil, palette: palette),
            mode: .cover)
    }

    private func text(_ count: Int) -> String {
        String(String(repeating: "strade di sale ", count: count / 15 + 1).prefix(count - 1)) + "e"
    }

    // MARK: Colours

    func testTextReadsOnEveryPaper() {
        var papers: [DiscPostcardColors] = [.neutral]
        for degrees in stride(from: 0, to: 360, by: 10) {
            for chroma in [0.02, 0.05, 0.1, 0.2, 0.32] {
                for lightness in [0.2, 0.5, 0.85] {
                    let dominant: OKLCH = OKLCH(l: lightness, c: chroma, degrees: Double(degrees))
                    papers.append(DiscPostcardColors.make(for: PressingPalette(
                        kind: .pressing, dominant: dominant, disc: dominant, accents: [])))
                }
            }
        }
        for colors in papers {
            XCTAssertGreaterThanOrEqual(Contrast.ratio(colors.text, colors.paper), DiscPostcardColors.textContrast)
            XCTAssertGreaterThanOrEqual(Contrast.ratio(colors.secondary, colors.paper), Contrast.textMinimum)
        }
        XCTAssertEqual(DiscPostcardColors.make(for: .classicBlack()), .neutral)
    }

    // MARK: Words

    func testMessageIsOneLineOfAtMostEightyCharacters() {
        XCTAssertEqual(DiscPostcard.limited("uno\ndue"), "uno due")
        XCTAssertEqual(DiscPostcard.limited(String(repeating: "a", count: 200)).count, 80)
        XCTAssertEqual(DiscPostcard.cleaned("  \n Ascoltala \n"), "Ascoltala")
        XCTAssertEqual(DiscPostcard.cleaned(" \n "), "")
    }

    func testDescriptionIsTheUsersLineOrTheDisc() {
        XCTAssertEqual(DiscPostcard.description(content(), message: " Ascoltala "), "Ascoltala")
        XCTAssertEqual(DiscPostcard.description(content(), message: "  "), "Strade di sale, Le Gru Basse")
        XCTAssertEqual(DiscPostcard.description(content(artist: nil), message: ""), "Strade di sale")
    }

    @MainActor
    private func assertInside(_ layout: DiscPostcardLayout, line: UInt = #line) {
        let area: CGRect = DiscPostcard.textArea.insetBy(dx: -2, dy: -2)
        for block in layout.blocks {
            XCTAssertTrue(area.contains(block.frame), "\(block.frame)", line: line)
        }
        XCTAssertLessThanOrEqual(layout.title.frame.maxY, layout.subtitle.frame.minY + 1.5, line: line)
        XCTAssertLessThan(layout.subtitle.frame.maxX, layout.wordmark.frame.minX, line: line)
        if let message: DiscPostcardLayout.Block = layout.message {
            XCTAssertLessThanOrEqual(layout.subtitle.frame.maxY, message.frame.minY, line: line)
        }
    }

    @MainActor
    func testShortAndLongTitlesFit() {
        let short: DiscPostcardLayout = DiscPostcardLayout(content: content(), message: "", colors: .neutral)
        let long: DiscPostcardLayout = DiscPostcardLayout(content: content(title: text(120)), message: "", colors: .neutral)
        let full: DiscPostcardLayout = DiscPostcardLayout(
            content: content(title: text(90), artist: text(40)), message: text(80), colors: .neutral)
        for layout in [short, long, full] {
            assertInside(layout)
            XCTAssertFalse(layout.title.isTruncated)
        }
        XCTAssertGreaterThan(short.title.fontSize, long.title.fontSize)
        XCTAssertNil(short.message)
        XCTAssertNil(short.rule)
        XCTAssertEqual(full.message?.isTruncated, false)
    }

    /// Absurd input is cut with an ellipsis, never drawn over the edge or the disc.
    @MainActor
    func testNothingLeavesItsArea() {
        let titles: [String] = [
            text(600), String(repeating: "x", count: 300), "", "🎧🎶🎧🎶", String(repeating: "音楽", count: 40),
        ]
        for title in titles {
            for message in ["", String(repeating: "🎧", count: 80), String(repeating: "w", count: 80)] {
                assertInside(DiscPostcardLayout(
                    content: content(title: title, artist: text(200)), message: message, colors: .neutral))
            }
        }
        let cut: DiscPostcardLayout = DiscPostcardLayout(content: content(title: text(600)), message: "", colors: .neutral)
        XCTAssertTrue(cut.title.isTruncated)
    }

    // MARK: Picture

    @MainActor
    func testPictureIsASquareOnItsPaperAndShowsTheMessage() throws {
        let card: DiscPostcardContent = content()
        let plate: DiscPostcardPlate = try XCTUnwrap(DiscPostcard.plate(card))
        let bare: UIImage = try XCTUnwrap(DiscPostcard.render(card, plate: plate))
        XCTAssertEqual(bare.size, CGSize(width: 1_080, height: 1_080))
        XCTAssertEqual(bare.scale, 1)
        let image: CGImage = try XCTUnwrap(bare.cgImage)
        XCTAssertEqual(image.width, 1_080)
        let pixels: RGBAImage = try XCTUnwrap(CoverImage.rgbaImage(image))
        let paper: SRGBColor = plate.colors.paper.srgb
        let corner: Int = ((1_080 - 4) * 1_080 + 4) * 4  // bottom left: no disc, no words
        for (channel, value) in [paper.red, paper.green, paper.blue].enumerated() {
            XCTAssertEqual(Double(pixels.pixels[corner + channel]) / 255, value, accuracy: 0.03)
        }

        let written: UIImage = try XCTUnwrap(DiscPostcard.render(card, message: "Ascoltala stasera", plate: plate))
        let writtenImage: CGImage = try XCTUnwrap(written.cgImage)
        XCTAssertNotEqual(try XCTUnwrap(CoverImage.rgbaImage(writtenImage)), pixels)
    }

    @MainActor
    func testTheRecordOfTheYearIsAPostcardToo() throws {
        let record: YearRecord = YearRecord(
            year: 2026, slices: [YearRecord.Slice(palette: nil, weight: 3)], listens: 318, hours: 21,
            topTrack: "Strade di sale", topArtist: "Le Gru Basse")
        let card: DiscPostcardContent = DiscPostcardContent.year(record)
        XCTAssertTrue(card.title.contains("2026"))
        XCTAssertTrue(card.subtitle.contains("318"))
        XCTAssertEqual(DiscPostcard.render(card)?.size, CGSize(width: 1_080, height: 1_080))
    }

    // MARK: File

    func testFileCarriesTheDescription() async throws {
        let root: URL = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let image: CGImage = try XCTUnwrap(DiscArtwork.cgImage(PressingFixture.vivid.image(size: 64)))
        let file: SharedTrackFile = try await DiscPostcard.file(
            StillImage(image: image), description: "Ascoltala perché è bella", name: "Le Gru Basse - Strade di sale",
            root: root)
        XCTAssertEqual(file.url.lastPathComponent, "Le Gru Basse - Strade di sale.jpg")
        let source: CGImageSource = try XCTUnwrap(CGImageSourceCreateWithURL(file.url as CFURL, nil))
        let properties: [CFString: Any] = try XCTUnwrap(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let caption: [CFString: Any] = try XCTUnwrap(properties[kCGImagePropertyIPTCDictionary] as? [CFString: Any])
        XCTAssertEqual(caption[kCGImagePropertyIPTCCaptionAbstract] as? String, "Ascoltala perché è bella")
        file.delete()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path(percentEncoded: false)))
    }
}
