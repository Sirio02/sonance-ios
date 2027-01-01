import SonanceCore
import XCTest

/// Where the player's disc takes its pressing from (slice 5.1).
final class DiscPressingSourceTests: XCTestCase {
    private let vivid = PaletteExtractor().extract(PressingFixture.vivid.image())
    private let white = PaletteExtractor().extract(PressingFixture.white.image())
    private let black = PaletteExtractor().extract(PressingFixture.black.image())

    func testFixturesAreWhatTheTestsAssume() {
        XCTAssertEqual(vivid.kind, .pressing)
        XCTAssertEqual(white.record.kind, .latte)
        XCTAssertEqual(black.kind, .classicBlack)
    }

    func testAColouredAlbumPaletteIsThePressing() {
        let decision = PressingResolver.resolve(track: PressingTrackInput(hasCover: true, palette: vivid))
        XCTAssertEqual(decision.source, .cover)
        XCTAssertEqual(decision.palette, vivid)
        XCTAssertTrue(decision.showsCover)
        XCTAssertFalse(decision.brandLabel)
    }

    func testAWhiteCoverIsAWhiteRecord() {
        let decision = PressingResolver.resolve(track: PressingTrackInput(hasCover: true, palette: white))
        XCTAssertEqual(decision.source, .cover)
        XCTAssertTrue(decision.palette.record.isLight)
        XCTAssertTrue(decision.showsCover)
        XCTAssertEqual(DiscLabelColors.make(for: decision.palette), .light)
    }

    /// Where a palette was read from does not change the texture: no second drawing when the fresh one is the same.
    func testAnOutdatedPaletteDrawsTheSameDisc() {
        var old: PressingPalette = vivid
        old.isOutdated = true
        XCTAssertEqual(
            PressingResolver.resolve(track: PressingTrackInput(hasCover: true, palette: old)),
            PressingResolver.resolve(track: PressingTrackInput(hasCover: true, palette: vivid)))
    }

    func testABlackCoverIsABlackRecordWithTheCoverOnTheLabel() {
        let decision = PressingResolver.resolve(track: PressingTrackInput(hasCover: true, palette: black))
        XCTAssertEqual(decision.source, .coverLowChroma)
        XCTAssertEqual(decision.palette.kind, .classicBlack)
        XCTAssertTrue(decision.showsCover)
        XCTAssertEqual(DiscLabelColors.make(for: decision.palette), .brand, "brand label colours")
    }

    func testCoverWithoutPaletteYetIsClassicBlackUntilItIsComputed() {
        let decision = PressingResolver.resolve(track: PressingTrackInput(hasCover: true, palette: nil))
        XCTAssertEqual(decision.source, .coverLowChroma)
        XCTAssertEqual(decision.palette, .classicBlack())
        XCTAssertTrue(decision.showsCover)
    }

    func testNoCoverGivesClassicBlackAndTheBrandMarkWithTheTrackText() {
        let decision = PressingResolver.resolve(track: PressingTrackInput(hasCover: false, palette: nil))
        XCTAssertEqual(decision.source, .noCover)
        XCTAssertEqual(decision.palette.kind, .classicBlack)
        XCTAssertFalse(decision.showsCover)
        XCTAssertFalse(decision.brandLabel)
    }

    func testEmptyQueueGivesTheBrandDisc() {
        let decision = PressingResolver.resolve(track: nil)
        XCTAssertEqual(decision.source, .brand)
        XCTAssertEqual(decision.palette.record, HousePress.press(cover: nil), "black, the accent at rest")
        XCTAssertFalse(decision.showsCover)
        XCTAssertTrue(decision.brandLabel)
    }
}
