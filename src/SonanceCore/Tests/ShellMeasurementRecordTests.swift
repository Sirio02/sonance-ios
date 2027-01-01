import SonanceCore
import XCTest

final class ShellMeasurementRecordTests: XCTestCase {
    private func sampleRecord() -> ShellMeasurementRecord {
        ShellMeasurementRecord(
            samples: [
                TransitionSample(kind: .open, start: 1_000.0, firstMovingFrame: 1_000.05, completion: 1_000.33),
                TransitionSample(kind: .close, start: 2_000.0, firstMovingFrame: nil, completion: 2_000.31),
            ],
            transitionPacing: PacingTotals(frames: 40, droppedFrames: 2, longestInterval: 0.05),
            idlePacing: PacingTotals(), interrupted: 1)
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
            transitionPacing: PacingTotals(frames: 10, droppedFrames: 0, longestInterval: -0.5))
        let decoded = ShellMeasurementRecord(encoded: odd.encoded())
        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.samples.count, 2)
        XCTAssertEqual(decoded?.samples[0].totalDuration, 0)
        XCTAssertNil(decoded?.samples[0].startDelay)
        XCTAssertEqual(decoded?.samples[1].totalDuration ?? 0, 0.3, accuracy: 1e-9)
        XCTAssertEqual(decoded?.transitionPacing.frames, 10)
        XCTAssertNil(decoded?.transitionPacing.longestInterval)
    }

    func testFirstOpenFlagAndNewWindowsRoundTrip() {
        let record = ShellMeasurementRecord(
            samples: [
                TransitionSample(kind: .open, start: 5, firstMovingFrame: 5.02, completion: 5.43, firstAfterLaunch: true),
                TransitionSample(kind: .open, start: 9, firstMovingFrame: nil, completion: 9.3),
                TransitionSample(kind: .close, start: 12, firstMovingFrame: nil, completion: 12.3, firstAfterLaunch: true),
            ],
            launchPacing: PacingTotals(frames: 90, droppedFrames: 4, longestInterval: 0.2),
            scrollPacing: PacingTotals(frames: 300, droppedFrames: 1, longestInterval: 0.034))
        let encoded = record.encoded()
        XCTAssertEqual(encoded[2], 2)  // first open
        XCTAssertEqual(encoded[5], 0)
        XCTAssertEqual(encoded[8], 3)  // first close
        let decoded = ShellMeasurementRecord(encoded: encoded)
        XCTAssertEqual(decoded, record)
        XCTAssertEqual(decoded?.samples.map { $0.firstAfterLaunch }, [true, false, true])
        XCTAssertEqual(decoded?.launchPacing.droppedFrames, 4)
        XCTAssertEqual(decoded?.scrollPacing.frames, 300)
    }

    func testVersionOneIsStillRead() {
        // [1, n, (kind, delay, total) x n, 3 x (frames, dropped, longest), sessions, seconds, interrupted]
        let legacy: [Double] = [1, 1, 0, 0.05, 0.33, 600, 0, 0.017, 40, 1, 0.05, 900, 20, 0.484, 2, 4.5, 0]
        let decoded = ShellMeasurementRecord(encoded: legacy)
        XCTAssertEqual(decoded?.samples.count, 1)
        XCTAssertEqual(decoded?.samples.first?.firstAfterLaunch, false)
        XCTAssertEqual(decoded?.transitionPacing.frames, 40)
        XCTAssertEqual(decoded?.idlePacing.droppedFrames, 20)
        XCTAssertEqual(decoded?.launchPacing, PacingTotals())
        XCTAssertEqual(decoded?.interrupted, 0)
        var firstOpenInLegacy = legacy
        firstOpenInLegacy[2] = 2  // version 1 had no first-open kind
        XCTAssertNil(ShellMeasurementRecord(encoded: firstOpenInLegacy))
    }

    /// Version 2 had the mini-vinyl's drags: they are dropped, the rest is kept.
    func testVersionTwoIsStillReadWithoutItsDrags() {
        let legacy: [Double] = [
            2, 1, 2, 0.05, 0.43, 1_800, 3, 0.05, 40, 2, 0.05, 900, 20, 0.484, 90, 4, 0.2, 300, 1, 0.034, 3, 31.5, 1,
        ]
        let decoded = ShellMeasurementRecord(encoded: legacy)
        XCTAssertEqual(decoded, ShellMeasurementRecord(
            samples: [TransitionSample(
                kind: .open, start: 0, firstMovingFrame: 0.05, completion: 0.43, firstAfterLaunch: true)],
            transitionPacing: PacingTotals(frames: 40, droppedFrames: 2, longestInterval: 0.05),
            idlePacing: PacingTotals(frames: 900, droppedFrames: 20, longestInterval: 0.484),
            launchPacing: PacingTotals(frames: 90, droppedFrames: 4, longestInterval: 0.2),
            scrollPacing: PacingTotals(frames: 300, droppedFrames: 1, longestInterval: 0.034), interrupted: 1))
        XCTAssertNil(ShellMeasurementRecord(encoded: Array(legacy.dropLast())))
    }

    func testSummaryCanSplitTheFirstOpen() {
        var timer = TransitionTimer()
        timer.begin(.open, inputTimestamp: 0, firstAfterLaunch: true)
        timer.complete(timestamp: 0.43)
        timer.begin(.open, inputTimestamp: 10)
        timer.complete(timestamp: 10.3)
        XCTAssertEqual(timer.summary(for: .open).count, 2)
        XCTAssertEqual(timer.summary(for: .open, firstAfterLaunch: true).totalMax ?? 0, 0.43, accuracy: 1e-9)
        XCTAssertEqual(timer.summary(for: .open, firstAfterLaunch: false).totalMax ?? 0, 0.3, accuracy: 1e-9)
    }
}
