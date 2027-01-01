import XCTest

@testable import SonanceCore

final class TrackTrimTests: XCTestCase {
    private let file: Int = 252_345

    func testStoredValues() {
        XCTAssertTrue(TrackTrim(startMs: nil, endMs: nil).isWhole)
        XCTAssertTrue(TrackTrim(startMs: 0, endMs: 0).isWhole)
        XCTAssertTrue(TrackTrim(startMs: -5, endMs: nil).isWhole)
        XCTAssertTrue(TrackTrim(startMs: 9_000, endMs: 9_000).isWhole, "a damaged row is no cut")
        XCTAssertEqual(TrackTrim(startMs: 4_600, endMs: nil).offsetMs, 4_600)
    }

    func testPlayedLength() {
        XCTAssertEqual(TrackTrim.whole.playedMs(fileMs: file), file)
        XCTAssertEqual(TrackTrim(startMs: 4_600, endMs: nil).playedMs(fileMs: file), file - 4_600)
        XCTAssertEqual(TrackTrim(startMs: 4_600, endMs: 231_600).playedMs(fileMs: file), 227_000)
        XCTAssertEqual(TrackTrim(startMs: nil, endMs: 999_999).playedMs(fileMs: file), file)
        XCTAssertEqual(TrackTrim(startMs: 300_000, endMs: nil).playedMs(fileMs: file), file, "nothing left: no cut")
    }

    func testFrames() {
        XCTAssertEqual(TrackTrim.whole.frames(fileFrames: 1_000, sampleRate: 44_100), 0..<1_000)
        let cut = TrackTrim(startMs: 1_000, endMs: 12_500)
        XCTAssertEqual(cut.frames(fileFrames: 882_000, sampleRate: 44_100), 44_100..<551_250)
        XCTAssertEqual(cut.frames(fileFrames: 480_000, sampleRate: 48_000), 48_000..<480_000, "the file ends before the cut")
        XCTAssertEqual(cut.frames(fileFrames: 40_000, sampleRate: 44_100), 0..<40_000, "nothing left: the whole file")
        XCTAssertEqual(cut.frames(fileFrames: 0, sampleRate: 44_100), 0..<0)
        XCTAssertEqual(cut.frames(fileFrames: 10, sampleRate: .nan), 0..<10)
    }

    func testClocks() {
        let cut = TrackTrim(startMs: 4_600, endMs: 231_600)
        XCTAssertEqual(cut.trackMs(atFileMs: 4_600, fileMs: file), 0)
        XCTAssertEqual(cut.trackMs(atFileMs: 64_600, fileMs: file), 60_000)
        XCTAssertNil(cut.trackMs(atFileMs: 4_599, fileMs: file))
        XCTAssertNil(cut.trackMs(atFileMs: 231_601, fileMs: file))
        XCTAssertEqual(TrackTrim.whole.trackMs(atFileMs: 7, fileMs: file), 7)
        let beyond = TrackTrim(startMs: 300_000, endMs: nil)
        XCTAssertEqual(beyond.trackMs(atFileMs: 7, fileMs: file), 7, "nothing left: it plays whole, in both clocks")
        XCTAssertTrue(beyond.within(fileMs: file).isWhole)
        XCTAssertEqual(cut.within(fileMs: file), cut)
    }

    func testMovingTheStart() {
        XCTAssertEqual(TrackTrim.whole.movingStart(to: 4_649, fileMs: file).startMs, 4_600)
        XCTAssertNil(TrackTrim.whole.movingStart(to: -900, fileMs: file).startMs)
        XCTAssertNil(TrackTrim.whole.movingStart(to: 40, fileMs: file).startMs)
        let held = TrackTrim(startMs: nil, endMs: 30_050).movingStart(to: 29_000, fileMs: file)
        XCTAssertEqual(held.startMs, 20_000)
        XCTAssertGreaterThanOrEqual(held.playedMs(fileMs: file), TrackTrim.minimumMs)
    }

    func testMovingTheEnd() {
        XCTAssertEqual(TrackTrim.whole.movingEnd(to: 231_570, fileMs: file).endMs, 231_600)
        XCTAssertEqual(TrackTrim.whole.movingEnd(to: 252_200, fileMs: file).endMs, 252_200)
        XCTAssertNil(TrackTrim.whole.movingEnd(to: 252_300, fileMs: file).endMs, "the last bit of a tenth is no cut")
        XCTAssertNil(TrackTrim.whole.movingEnd(to: 252_360, fileMs: file).endMs)
        XCTAssertNil(TrackTrim.whole.movingEnd(to: Int.max, fileMs: file).endMs)
        XCTAssertEqual(TrackTrim(startMs: 5_000, endMs: nil).movingEnd(to: Int.min, fileMs: file).endMs, 15_000)
    }

    func testAShortTrackCannotBeCut() {
        XCTAssertFalse(TrackTrim.canCut(fileMs: 10_050))
        XCTAssertTrue(TrackTrim.canCut(fileMs: 10_100))
        XCTAssertTrue(TrackTrim.whole.movingStart(to: 3_000, fileMs: 8_000).isWhole)
        XCTAssertTrue(TrackTrim.whole.movingEnd(to: 3_000, fileMs: 8_000).isWhole)
    }

    // MARK: Silence

    /// Tenths of silence, of sound, of silence.
    private func rms(_ head: Int, _ sound: Int, _ tail: Int, quiet: Float = 0) -> [Float] {
        Array(repeating: quiet, count: head) + Array(repeating: 0.2, count: sound) + Array(repeating: quiet, count: tail)
    }

    func testSilenceAtBothEnds() {
        let cut: TrackTrim? = SilenceFinder.cut(rms: rms(47, 2_000, 85), fileMs: 213_200)
        XCTAssertEqual(cut, TrackTrim(startMs: 4_600, endMs: 204_800))
    }

    func testOnlyTheEndWithASecondIsCut() {
        XCTAssertEqual(SilenceFinder.cut(rms: rms(9, 2_000, 30), fileMs: 203_900), TrackTrim(startMs: nil, endMs: 201_000))
        XCTAssertEqual(SilenceFinder.cut(rms: rms(10, 2_000, 0), fileMs: 201_000), TrackTrim(startMs: 900, endMs: nil))
        XCTAssertNil(SilenceFinder.cut(rms: rms(9, 2_000, 9), fileMs: 201_800))
    }

    func testAQuietBeginningIsNotSilence() {
        XCTAssertNil(SilenceFinder.cut(rms: rms(50, 2_000, 50, quiet: 0.004), fileMs: 210_000))
        XCTAssertNotNil(SilenceFinder.cut(rms: rms(50, 2_000, 50, quiet: 0.0004), fileMs: 210_000))
    }

    func testNothingToOffer() {
        XCTAssertNil(SilenceFinder.cut(rms: [], fileMs: 200_000))
        XCTAssertNil(SilenceFinder.cut(rms: rms(500, 0, 0), fileMs: 50_000), "all silence")
        XCTAssertNil(SilenceFinder.cut(rms: rms(200, 50, 200), fileMs: 45_000), "too little would remain")
        XCTAssertNil(SilenceFinder.cut(rms: [.nan, .nan], fileMs: 45_000))
    }
}
