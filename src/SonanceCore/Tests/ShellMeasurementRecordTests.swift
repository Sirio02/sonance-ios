import SonanceCore
import XCTest

final class ShellMeasurementRecordTests: XCTestCase {
    private func sampleRecord() -> ShellMeasurementRecord {
        ShellMeasurementRecord(
            samples: [
                TransitionSample(kind: .open, start: 1_000.0, firstMovingFrame: 1_000.05, completion: 1_000.33),
                TransitionSample(kind: .close, start: 2_000.0, firstMovingFrame: nil, completion: 2_000.31),
            ],
            dragPacing: PacingTotals(frames: 1_800, droppedFrames: 0, longestInterval: 0.0169),
            transitionPacing: PacingTotals(frames: 40, droppedFrames: 2, longestInterval: 0.05),
            idlePacing: PacingTotals(),
            dragSessions: 3, dragSeconds: 31.5, interrupted: 1)
    }

    func testSamplesKeepOnlyDurations() {
        let record = sampleRecord()
        XCTAssertEqual(record.samples[0].start, 0)
        XCTAssertEqual(record.samples[0].startDelay ?? 0, 0.05, accuracy: 1e-9)
        XCTAssertEqual(record.samples[0].totalDuration, 0.33, accuracy: 1e-9)
        XCTAssertNil(record.samples[1].startDelay)
        XCTAssertEqual(record.samples[1].kind, .close)
    }

    func testRoundTrip() {
        let record = sampleRecord()
        let encoded = record.encoded()
        XCTAssertEqual(encoded.first, ShellMeasurementRecord.version)
        XCTAssertEqual(ShellMeasurementRecord(encoded: encoded), record)
        XCTAssertEqual(ShellMeasurementRecord(encoded: ShellMeasurementRecord().encoded()), ShellMeasurementRecord())
    }

    func testMalformedEncodingsAreRejected() {
        let encoded = sampleRecord().encoded()
        XCTAssertNil(ShellMeasurementRecord(encoded: []))
        XCTAssertNil(ShellMeasurementRecord(encoded: Array(encoded.dropLast())))
        var wrongVersion = encoded
        wrongVersion[0] = 99
        XCTAssertNil(ShellMeasurementRecord(encoded: wrongVersion))
        var badKind = encoded
        badKind[2] = 7
        XCTAssertNil(ShellMeasurementRecord(encoded: badKind))
        var fractionalCount = encoded
        fractionalCount[1] = 1.5
        XCTAssertNil(ShellMeasurementRecord(encoded: fractionalCount))
        var notFinite = encoded
        notFinite[4] = .nan
        XCTAssertNil(ShellMeasurementRecord(encoded: notFinite))
    }

    func testPacingTotalsAddAcrossLaunches() {
        var pacing = FramePacing()
        let frame = 1.0 / 60
        var t = 10.0
        for _ in 0..<61 {
            pacing.record(timestamp: t, targetTimestamp: t + frame)
            t += frame
        }
        t += frame  // the loop already advanced one frame: an interval of 2 frames = 1 dropped
        pacing.record(timestamp: t, targetTimestamp: t + frame)
        let live = PacingTotals(pacing)
        XCTAssertEqual(live.frames, 61)
        XCTAssertEqual(live.droppedFrames, 1)
        let carried = PacingTotals(frames: 100, droppedFrames: 2, longestInterval: 0.1)
        let total = carried.adding(live)
        XCTAssertEqual(total.frames, 161)
        XCTAssertEqual(total.droppedFrames, 3)
        XCTAssertEqual(total.longestInterval ?? 0, 0.1, accuracy: 1e-12)
        XCTAssertEqual(total.expectedFrames, 164)
        XCTAssertEqual(total.droppedFraction, 3.0 / 164.0, accuracy: 1e-12)
        XCTAssertNil(PacingTotals().adding(PacingTotals()).longestInterval)
        XCTAssertEqual(PacingTotals().droppedFraction, 0)
    }

    func testTheEncoderNeverWritesWhatTheDecoderRejects() {
        // Completion before start (a clock oddity) and a first frame before the start.
        let odd = ShellMeasurementRecord(
            samples: [
                TransitionSample(kind: .open, start: 5.0, firstMovingFrame: 4.9, completion: 4.8),
                TransitionSample(kind: .close, start: 1.0, firstMovingFrame: 1.02, completion: 1.3),
            ],
            dragPacing: PacingTotals(frames: 10, droppedFrames: 0, longestInterval: -0.5),
            dragSeconds: .infinity)
        let decoded = ShellMeasurementRecord(encoded: odd.encoded())
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.samples.count, 2)
        XCTAssertEqual(decoded?.samples[0].totalDuration, 0)
        XCTAssertNil(decoded?.samples[0].startDelay)
        XCTAssertEqual(decoded?.samples[1].totalDuration ?? 0, 0.3, accuracy: 1e-9)
        XCTAssertNil(decoded?.dragPacing.longestInterval)
        XCTAssertEqual(decoded?.dragSeconds, 0)
    }
}
