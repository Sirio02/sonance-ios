import XCTest

@testable import SonanceCore

final class TrimStripTests: XCTestCase {
    private let file: Int = 252_345

    // MARK: Time and place

    func testTheWholeFileFillsTheStripBetweenItsMargins() {
        let scale: TrimScale = TrimScale.whole(width: 361, inset: 12, fileMs: file)
        XCTAssertEqual(scale.x(ms: 0), 12, accuracy: 1e-9)
        XCTAssertEqual(scale.x(ms: file), 349, accuracy: 1e-9)
        for ms in stride(from: 0, through: file, by: 7_919) {
            XCTAssertEqual(scale.ms(x: scale.x(ms: ms)), ms)
        }
        XCTAssertEqual(scale.ms(x: Double.nan), 0)
        XCTAssertEqual(TrimScale.whole(width: 0, inset: 12, fileMs: file).ms(x: 5), 0)
        XCTAssertEqual(TrimScale.whole(width: 361, inset: 12, fileMs: 0).x(ms: 0), 12)
    }

    func testTheNeedleStandsInTheMiddle() {
        let scale: TrimScale = TrimScale.needle(width: 361, atMs: 4_600)
        XCTAssertEqual(scale.x(ms: 4_600), 180.5, accuracy: 1e-9)
        XCTAssertEqual(scale.x(ms: 4_700) - scale.x(ms: 4_600), 2.8, accuracy: 1e-9)
    }

    func testPlaces() {
        let cut: TrackTrim = TrackTrim(startMs: 4_600, endMs: 231_600)
        XCTAssertEqual(TrimStrip.place(of: .start, in: cut, fileMs: file), 4_600)
        XCTAssertEqual(TrimStrip.place(of: .end, in: cut, fileMs: file), 231_600)
        XCTAssertEqual(TrimStrip.place(of: .start, in: .whole, fileMs: file), 0)
        XCTAssertEqual(TrimStrip.place(of: .end, in: .whole, fileMs: file), file)
        XCTAssertEqual(TrimStrip.place(of: .end, in: TrackTrim(startMs: nil, endMs: 999_999), fileMs: file), file)
    }

    func testATrialStaysInsideTheCut() {
        let cut: TrackTrim = TrackTrim(startMs: 4_600, endMs: 231_600)
        XCTAssertEqual(TrimStrip.trial(of: .start, in: cut, fileMs: file), 4_600..<9_600)
        XCTAssertEqual(TrimStrip.trial(of: .end, in: cut, fileMs: file), 226_600..<231_600)
        XCTAssertEqual(TrimStrip.trial(of: .end, in: .whole, fileMs: file), 247_345..<252_345)
        let short: TrackTrim = TrackTrim(startMs: 1_000, endMs: 3_000)
        XCTAssertEqual(TrimStrip.trial(of: .start, in: short, fileMs: file), 1_000..<3_000)
        XCTAssertEqual(TrimStrip.trial(of: .end, in: short, fileMs: file), 1_000..<3_000)
    }

    // MARK: The finger

    func testTheFingerTakesTheNearestHandle() {
        XCTAssertEqual(TrimStrip.side(at: 20, start: 12, end: 349, chosen: .end), .start)
        XCTAssertEqual(TrimStrip.side(at: 330, start: 12, end: 349, chosen: .start), .end)
        XCTAssertNil(TrimStrip.side(at: 180, start: 12, end: 349, chosen: .start), "far from both")
        XCTAssertEqual(TrimStrip.side(at: 105, start: 100, end: 110, chosen: .end), .end)
        XCTAssertEqual(TrimStrip.side(at: 105, start: 100, end: 110, chosen: .start), .start)
        // An hour of music and ten seconds left: one point between the two, both can still be taken.
        XCTAssertEqual(TrimStrip.side(at: 95, start: 100, end: 101, chosen: .end), .start)
        XCTAssertEqual(TrimStrip.side(at: 106, start: 100, end: 101, chosen: .start), .end)
    }

    func testASecondIsMetOnce() {
        XCTAssertTrue(TrimStrip.meetsSecond(from: 4_900, to: 5_000))
        XCTAssertFalse(TrimStrip.meetsSecond(from: 5_000, to: 5_100))
        XCTAssertTrue(TrimStrip.meetsSecond(from: 5_100, to: 5_000))
        XCTAssertFalse(TrimStrip.meetsSecond(from: 5_000, to: 4_900))
        XCTAssertTrue(TrimStrip.meetsSecond(from: 4_700, to: 6_300))
        XCTAssertTrue(TrimStrip.meetsSecond(from: 100, to: 0))
        XCTAssertFalse(TrimStrip.meetsSecond(from: 0, to: 100))
        XCTAssertFalse(TrimStrip.meetsSecond(from: 4_600, to: 4_600))
    }

    func testClocks() {
        XCTAssertEqual(TrimStrip.clock(ms: 0), "0:00,0")
        XCTAssertEqual(TrimStrip.clock(ms: 4_600), "0:04,6")
        XCTAssertEqual(TrimStrip.clock(ms: 235_900), "3:55,9")
        XCTAssertEqual(TrimStrip.clock(ms: file), "4:12,3")
        XCTAssertEqual(TrimStrip.minute(second: 5), "0:05")
        XCTAssertEqual(TrimStrip.minute(second: 235), "3:55")
    }

    // MARK: The line

    /// A beat, silence at both ends.
    private func song(seconds: Int, silentStart: Int = 0, silentEnd: Int = 0) -> [Float] {
        (0..<(seconds * 10)).map { (index: Int) -> Float in
            if index < silentStart * 10 || index >= (seconds - silentEnd) * 10 { return 0 }
            return index % 5 == 0 ? 0.3 : 0.12
        }
    }

    func testLevels() {
        let wave: TrimWave = TrimWave(rms: [0, 0.0005, 0.02, 0.2, 0.2, Float.nan])
        XCTAssertEqual(wave.levels[0], 0)
        XCTAssertEqual(wave.levels[1], 0, "what the silence button takes away is a straight line")
        XCTAssertEqual(wave.levels[3], 1, accuracy: 1e-6)
        XCTAssertEqual(wave.levels[5], 0)
        XCTAssertGreaterThan(wave.levels[2], 0.1, "a quiet part can be seen")
        XCTAssertLessThan(wave.levels[2], 0.3)
        XCTAssertEqual(TrimWave(rms: [0, 0, 0]).levels, [0, 0, 0])
        XCTAssertTrue(TrimWave.flat.levels.isEmpty)
    }

    func testTheWholeLineSwingsInsideTheStrip() throws {
        let wave: TrimWave = TrimWave(rms: song(seconds: 250, silentStart: 10))
        let points: [HandPoint] = wave.whole(width: 337)
        XCTAssertEqual(points.count, 130)
        XCTAssertEqual(try XCTUnwrap(points.first).x, 0)
        XCTAssertEqual(try XCTUnwrap(points.last).x, 337, accuracy: 1e-9)
        for index in 1..<points.count { XCTAssertGreaterThan(points[index].x, points[index - 1].x) }
        for point in points { XCTAssertLessThanOrEqual(abs(point.y), TrimWave.wholeHeight) }
        XCTAssertEqual(points[2].y, 0, "silence is straight")
        XCTAssertLessThan(points[60].y * points[61].y, 0, "the line turns at every point")
        XCTAssertTrue(TrimWave.flat.whole(width: 337).allSatisfy { (point: HandPoint) -> Bool in point.y == 0 })
        XCTAssertEqual(TrimWave(rms: song(seconds: 11)).whole(width: 337).count, 130, "fewer stretches than turns")
        XCTAssertTrue(wave.whole(width: 0).isEmpty)
    }

    /// Laid side by side, the pieces are one line from the first to the last instant of the file.
    func testThePiecesMeet() throws {
        for ms in [file, 250_000, 250_020, 10_100] {
            let wave: TrimWave = TrimWave(rms: song(seconds: ms / 1_000))
            let width: Double = Double(TrimStrip.pieceSeconds) * TrimStrip.closePointsPerSecond
            var end: HandPoint = HandPoint(x: 0, y: 0)
            for index in 0...(ms / 10_000) {
                let points: [HandPoint] = wave.piece(index, fileMs: ms)
                guard let first: HandPoint = points.first, let last: HandPoint = points.last else { continue }
                XCTAssertEqual(first.x + Double(index) * width, end.x, accuracy: 1e-6, "\(ms), piece \(index)")
                XCTAssertEqual(first.y, end.y, accuracy: 1e-9)
                for place in 1..<points.count { XCTAssertGreaterThan(points[place].x, points[place - 1].x) }
                end = HandPoint(x: last.x + Double(index) * width, y: last.y)
            }
            XCTAssertEqual(end.x, Double(ms) / 1_000 * TrimStrip.closePointsPerSecond, accuracy: 1e-6)
            XCTAssertTrue(wave.piece(ms / 10_000 + 1, fileMs: ms).isEmpty)
        }
    }

    func testAFlatPieceEndsWithTheFile() {
        XCTAssertEqual(TrimWave.flat.piece(0, fileMs: file), [HandPoint(x: 0, y: 0), HandPoint(x: 280, y: 0)])
        let last: [HandPoint] = TrimWave.flat.piece(25, fileMs: file)
        XCTAssertEqual(last.count, 2)
        XCTAssertEqual(last[1].x, 2.345 * 28, accuracy: 1e-6)
    }

    func testThePiecesInSight() {
        XCTAssertEqual(TrimStrip.pieces(around: 0, width: 361, fileMs: file), 0..<1)
        XCTAssertEqual(TrimStrip.pieces(around: 9_000, width: 361, fileMs: file), 0..<2)
        XCTAssertEqual(TrimStrip.pieces(around: file, width: 361, fileMs: file), 24..<26)
        XCTAssertTrue(TrimStrip.pieces(around: 0, width: 0, fileMs: file).isEmpty)
        XCTAssertTrue(TrimStrip.pieces(around: 0, width: 361, fileMs: 0).isEmpty)
    }

    func testTicks() {
        let first: [TrimTick] = TrimStrip.ticks(inPiece: 0, fileMs: file)
        XCTAssertEqual(first.count, 10)
        XCTAssertEqual(first[5], TrimTick(second: 5, x: 140, isLabelled: true))
        XCTAssertFalse(first[4].isLabelled)
        let last: [TrimTick] = TrimStrip.ticks(inPiece: 25, fileMs: file)
        XCTAssertEqual(last.map { (tick: TrimTick) -> Int in tick.second }, [250, 251, 252])
        XCTAssertEqual(TrimStrip.ticks(inPiece: 25, fileMs: 250_000).count, 1)
    }
}
