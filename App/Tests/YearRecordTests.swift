import CoreGraphics
import Foundation
import SonanceCore
import XCTest
@testable import Sonance

/// The record of the year (ADR 0049 #4): weights -> arcs, the words, and the drawing. Invented names, no real covers.
final class YearRecordTests: XCTestCase {
    private let fullTurn: Double = 2 * Double.pi

    private func palette(_ fixture: PressingFixture) -> PressingPalette {
        PaletteExtractor().extract(fixture.image(size: 64))
    }

    /// The arcs follow each other from 12 o'clock and close the turn exactly.
    private func assertClosed(_ arcs: [YearRecordArc], line: UInt = #line) {
        XCTAssertEqual(arcs.first?.start, 0, line: line)
        for index in arcs.indices.dropFirst() {
            XCTAssertEqual(arcs[index].start, arcs[index - 1].end, accuracy: 1e-9, line: line)
        }
        XCTAssertEqual(arcs.last?.end ?? 0, fullTurn, accuracy: 1e-9, line: line)
    }

    // MARK: Arcs

    func testArcsAreAsWideAsTheirShareHeaviestFirst() {
        let arcs: [YearRecordArc] = YearRecordLayout.arcs(weights: [20, 50, 30])
        XCTAssertEqual(arcs.map(\.slice), [1, 2, 0])
        XCTAssertEqual(arcs[0].sweep, fullTurn * 0.5, accuracy: 1e-9)
        XCTAssertEqual(arcs[1].sweep, fullTurn * 0.3, accuracy: 1e-9)
        XCTAssertEqual(arcs[2].sweep, fullTurn * 0.2, accuracy: 1e-9)
        assertClosed(arcs)
    }

    func testTiesKeepTheOrderGiven() {
        XCTAssertEqual(YearRecordLayout.arcs(weights: [4, 7, 4, 7]).map(\.slice), [1, 3, 0, 2])
    }

    func testSmallArcsStayVisibleAndTheOthersKeepTheirProportion() {
        let arcs: [YearRecordArc] = YearRecordLayout.arcs(weights: [600, 300, 1, 1])
        assertClosed(arcs)
        XCTAssertEqual(arcs[2].sweep, YearRecordLayout.minimumSweep, accuracy: 1e-9)
        XCTAssertEqual(arcs[3].sweep, YearRecordLayout.minimumSweep, accuracy: 1e-9)
        XCTAssertEqual(arcs[0].sweep / arcs[1].sweep, 2, accuracy: 1e-9)
    }

    /// Widening the last arc pushes the one before it under the minimum: both are widened.
    func testWideningIsCheckedAgain() {
        let minimum: Double = fullTurn * 0.2
        let arcs: [YearRecordArc] = YearRecordLayout.arcs(weights: [79, 20.5, 0.5], minimumSweep: minimum)
        assertClosed(arcs)
        for arc in arcs { XCTAssertGreaterThanOrEqual(arc.sweep, minimum - 1e-9) }
        XCTAssertEqual(arcs[0].sweep, fullTurn * 0.6, accuracy: 1e-9)
    }

    func testAMinimumTooLargeGivesEqualArcs() {
        let arcs: [YearRecordArc] = YearRecordLayout.arcs(weights: [9, 5, 1, 1], minimumSweep: 4)
        assertClosed(arcs)
        for arc in arcs { XCTAssertEqual(arc.sweep, fullTurn / 4, accuracy: 1e-9) }
    }

    func testAtMostFiveArcsAndUnusableWeightsAreLeftOut() {
        let arcs: [YearRecordArc] = YearRecordLayout.arcs(weights: [1, 0, 6, -3, 5, 4, .nan, 3, 2, .infinity])
        XCTAssertEqual(arcs.map(\.slice), [2, 4, 5, 7, 8])
        assertClosed(arcs)
    }

    func testOneAlbumOrNoneIsAWholeDisc() {
        XCTAssertEqual(YearRecordLayout.arcs(weights: [3]), [YearRecordArc(slice: 0, start: 0, sweep: fullTurn)])
        XCTAssertEqual(YearRecordLayout.arcs(weights: []), [YearRecordArc(slice: nil, start: 0, sweep: fullTurn)])
        XCTAssertEqual(YearRecordLayout.arcs(weights: [0]), [YearRecordArc(slice: nil, start: 0, sweep: fullTurn)])
    }

    func testAMissingPaletteIsNeutralVinyl() {
        let record: YearRecord = YearRecord(
            year: 2026, slices: [YearRecord.Slice(palette: nil, weight: 2)], listens: 12, hours: 1, topTrack: nil,
            topArtist: nil)
        XCTAssertEqual(record.palette(of: record.arcs[0]), PressingPalette.classicBlack())
        XCTAssertEqual(
            record.palette(of: YearRecordArc(slice: nil, start: 0, sweep: 1)), PressingPalette.classicBlack())
    }

    // MARK: Words

    func testSpokenTextSaysEverything() {
        let record: YearRecord = YearRecord(
            year: 2026,
            slices: [
                YearRecord.Slice(palette: nil, weight: 1, title: "Minore"),
                YearRecord.Slice(palette: nil, weight: 5, title: "Maggiore"),
            ],
            listens: 318, hours: 21.4, topTrack: "Strade di sale", topArtist: "Le Gru Basse")
        let spoken: String = YearRecordText.spoken(record)
        for part in ["2026", "318", "21", "Strade di sale", "Le Gru Basse", "Maggiore, Minore"] {
            XCTAssertTrue(spoken.contains(part), part)
        }
    }

    func testTimeSurvivesOddValues() {
        for hours: Double in [Double.nan, -Double.infinity, -2, 0, 0.2, 1e300] {
            let record: YearRecord = YearRecord(
                year: 2026, slices: [], listens: 0, hours: hours, topTrack: nil, topArtist: "  ")
            XCTAssertFalse(YearRecordText.time(record).isEmpty)
            XCTAssertEqual(YearRecordText.label(record).artist, "Sonance")
        }
    }

    // MARK: Drawing

    /// In the middle of each arc the disc is, pixel for pixel, our vinyl pressed in that arc's colour: same grooves, the
    /// right colour, the right side of the disc.
    func testEachArcIsOurVinylInItsColour() throws {
        let pixels: Int = 400
        let slices: [YearRecord.Slice] = [
            YearRecord.Slice(palette: palette(.vivid), weight: 5),
            YearRecord.Slice(palette: palette(.monochrome), weight: 3),
            YearRecord.Slice(palette: nil, weight: 2),
        ]
        let record: YearRecord = YearRecord(
            year: 2026, slices: slices, listens: 10, hours: 1, topTrack: nil, topArtist: nil)
        let image: CGImage = try XCTUnwrap(StillDisc.yearTexture(record, pixels: pixels))
        XCTAssertEqual(image.width, pixels)
        let drawn: RGBAImage = try XCTUnwrap(CoverImage.rgbaImage(image))
        XCTAssertEqual(drawn.pixels[3], 0, "transparent outside the disc")

        for arc in record.arcs {
            let plain: CGImage = try XCTUnwrap(DiscArtwork.discImage(
                pixels: pixels, palette: record.palette(of: arc), seed: DiscArtwork.seed,
                label: { (_: CGContext, _: CGPoint, _: CGFloat) in }))
            let expected: RGBAImage = try XCTUnwrap(CoverImage.rgbaImage(plain))
            let angle: Double = arc.start + arc.sweep / 2
            let radius: Double = Double(pixels) / 2 * 0.72
            let x: Int = Int(Double(pixels) / 2 + radius * sin(angle))
            let y: Int = Int(Double(pixels) / 2 - radius * cos(angle))
            let offset: Int = (y * pixels + x) * 4
            for channel in 0..<4 {
                XCTAssertEqual(
                    Double(drawn.pixels[offset + channel]), Double(expected.pixels[offset + channel]), accuracy: 2,
                    "slice \(String(describing: arc.slice)), channel \(channel)")
            }
        }
    }

    func testPictureHasTheSizeAskedFor() async throws {
        let record: YearRecord = YearRecord(
            year: 2026, slices: [], listens: 0, hours: 0, topTrack: nil, topArtist: nil)
        let drawn: StillImage? = await StillDisc.yearPicture(record, pixels: 256)
        let picture: StillImage = try XCTUnwrap(drawn)
        XCTAssertEqual(picture.image.width, 256)
        XCTAssertEqual(picture.image.height, 256)
    }

    func testHighlightIsTheOneOfThePlayersDisc() {
        XCTAssertEqual(StillDisc.highlightAlpha(turn: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(StillDisc.highlightAlpha(turn: 0.09), 0.11, accuracy: 1e-9)
        XCTAssertEqual(StillDisc.highlightAlpha(turn: 0.35), 0, accuracy: 1e-9)
        XCTAssertEqual(StillDisc.highlightAlpha(turn: 0.6), 0.07, accuracy: 1e-9)
        XCTAssertEqual(StillDisc.highlightAlpha(turn: 1), 0, accuracy: 1e-9)
    }
}
