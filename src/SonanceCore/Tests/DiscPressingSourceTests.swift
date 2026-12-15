import SonanceCore
import XCTest

/// Where the player's disc takes its pressing from (slice 5.1).
final class DiscPressingSourceTests: XCTestCase {
    private let vivid = PaletteExtractor().extract(PressingFixture.vivid.image())
    private let muted = PaletteExtractor().extract(PressingFixture.monochrome.image())

    func testFixturesAreWhatTheTestsAssume() {
        XCTAssertEqual(vivid.kind, .pressing)
        XCTAssertEqual(muted.kind, .classicBlack, "monochrome cover: chroma under the threshold")
    }

    func testCoverModeUsesAColouredAlbumPalette() {
        let decision = PressingResolver.resolve(mode: .cover, track: PressingTrackInput(hasCover: true, palette: vivid))
        XCTAssertEqual(decision.source, .cover)
        XCTAssertEqual(decision.palette, vivid)
        XCTAssertTrue(decision.showsCover)
        XCTAssertFalse(decision.brandLabel)
    }

    func testLowChromaCoverFallsBackToClassicBlackWithTheCoverOnTheLabel() {
        let decision = PressingResolver.resolve(mode: .cover, track: PressingTrackInput(hasCover: true, palette: muted))
        XCTAssertEqual(decision.source, .coverLowChroma)
        XCTAssertEqual(decision.palette.kind, .classicBlack)
        XCTAssertTrue(decision.showsCover)
        XCTAssertEqual(DiscLabelColors.make(for: decision.palette), .brand, "brand label colours")
    }

    func testCoverWithoutPaletteYetIsClassicBlackUntilItIsComputed() {
        let decision = PressingResolver.resolve(mode: .cover, track: PressingTrackInput(hasCover: true, palette: nil))
        XCTAssertEqual(decision.source, .coverLowChroma)
        XCTAssertEqual(decision.palette, .classicBlack())
        XCTAssertTrue(decision.showsCover)
    }

    func testNoCoverGivesClassicBlackAndTheBrandMarkWithTheTrackText() {
        let decision = PressingResolver.resolve(mode: .cover, track: PressingTrackInput(hasCover: false, palette: nil))
        XCTAssertEqual(decision.source, .noCover)
        XCTAssertEqual(decision.palette.kind, .classicBlack)
        XCTAssertFalse(decision.showsCover)
        XCTAssertFalse(decision.brandLabel)
    }

    func testEmptyQueueGivesTheBrandDisc() {
        let decision = PressingResolver.resolve(mode: .cover, track: nil)
        XCTAssertEqual(decision.source, .brand)
        XCTAssertEqual(decision.palette.kind, .classicBlack)
        XCTAssertFalse(decision.showsCover)
        XCTAssertTrue(decision.brandLabel)
        let fixed = PressingResolver.resolve(mode: .fixed(.sage), track: nil)
        XCTAssertEqual(fixed.source, .brand)
        XCTAssertEqual(fixed.palette, PressingTint.sage.palette, "the fixed colour also on the brand disc")
    }

    func testClassicBlackAndFixedModesKeepTheCoverOnTheLabel() {
        let track = PressingTrackInput(hasCover: true, palette: vivid)
        let black = PressingResolver.resolve(mode: .classicBlack, track: track)
        XCTAssertEqual(black.source, .classicBlack)
        XCTAssertEqual(black.palette, .classicBlack())
        XCTAssertTrue(black.showsCover)
        let fixed = PressingResolver.resolve(mode: .fixed(.petrol), track: track)
        XCTAssertEqual(fixed.source, .fixed)
        XCTAssertEqual(fixed.palette, PressingTint.petrol.palette)
        XCTAssertTrue(fixed.showsCover)
    }

    func testModeRawValuesRoundTripAndUnknownIsNil() {
        var modes: [PressingMode] = [.cover, .classicBlack]
        modes += PressingTint.allCases.map { .fixed($0) }
        for mode in modes {
            XCTAssertEqual(PressingMode(rawValue: mode.rawValue), mode, mode.rawValue)
        }
        XCTAssertEqual(PressingMode.fixed(.amber).rawValue, "fixed.amber")
        XCTAssertNil(PressingMode(rawValue: "vivid"))
        XCTAssertNil(PressingMode(rawValue: "fixed."))
        XCTAssertNil(PressingMode(rawValue: "fixed.neon"))
        XCTAssertNil(PressingMode(rawValue: ""))
    }

    /// Every fixed colour is a coloured, dark, readable pressing whose label ring reaches AA.
    func testFixedColoursAreDarkColouredAndTheirLabelsReachAA() {
        XCTAssertGreaterThanOrEqual(PressingTint.allCases.count, 6)
        XCTAssertLessThanOrEqual(PressingTint.allCases.count, 8)
        var hues: [Double] = []
        for tint in PressingTint.allCases {
            let palette = tint.palette
            XCTAssertEqual(palette.kind, .pressing, tint.rawValue)
            XCTAssertLessThanOrEqual(palette.disc.l, 0.40 + 1e-9, tint.rawValue)
            XCTAssertGreaterThanOrEqual(palette.disc.c, 0.035, "\(tint.rawValue) is not grey")
            XCTAssertEqual(palette.accents.count, 2, tint.rawValue)
            let colors = DiscLabelColors.make(for: palette)
            XCTAssertNotEqual(colors, .brand, "\(tint.rawValue) gets its own label")
            XCTAssertGreaterThanOrEqual(
                Contrast.ratio(colors.text, colors.ring), DiscLabelColors.minimumContrast, tint.rawValue)
            hues.append(palette.disc.h)
        }
        // Distinct colours: no two discs within 20 degrees of hue.
        for i in hues.indices {
            for j in hues.indices where j > i {
                var delta = abs(hues[i] - hues[j]).truncatingRemainder(dividingBy: 2 * Double.pi)
                if delta > Double.pi { delta = 2 * Double.pi - delta }
                XCTAssertGreaterThan(delta, 20 * Double.pi / 180, "\(PressingTint.allCases[i]) vs \(PressingTint.allCases[j])")
            }
        }
    }

    /// `palette(seed:)` is the cover harmonization: a cover of one flat colour gives the same disc.
    func testSeedPaletteMatchesAFlatCover() {
        let flat = PaletteExtractor().extract(PressingFixture.vivid.image())
        guard let dominant = flat.dominant else { return XCTFail("dominant expected") }
        let seeded = PaletteExtractor().palette(seed: dominant)
        XCTAssertEqual(seeded.disc, flat.disc)
        XCTAssertEqual(seeded.kind, .pressing)
    }
}
