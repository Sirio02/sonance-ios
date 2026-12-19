import SonanceCore
import XCTest

final class TouchStatisticsTests: XCTestCase {
    func testRollingWindowKeepsTheLatestValues() {
        var window = RollingWindow(capacity: 4)
        XCTAssertNil(window.percentile(50))
        for value in 1...10 { window.add(Double(value)) }
        XCTAssertEqual(window.count, 4)
        XCTAssertEqual(window.percentile(50), 8)  // holds 7, 8, 9, 10
        XCTAssertEqual(window.percentile(100), 10)
        XCTAssertEqual(window.percentile(0), 7)
        XCTAssertEqual(window.maximum, 10)
        window.reset()
        XCTAssertNil(window.maximum)
    }

    func testSixtyHertzBatchesOfTwoCoalescedSamples() {
        var stats = TouchStatistics()
        stats.beginGesture()
        let frame = 1.0 / 60
        for k in 0..<30 {
            let first = 100 + Double(k) * frame
            let second = first + frame / 2
            stats.recordBatch(handlerTime: second + 0.004, sampleTimestamps: [first, second])
        }
        let summary = stats.summary
        XCTAssertEqual(summary.batches, 30)
        XCTAssertEqual(summary.samples, 60)
        XCTAssertEqual(summary.batchIntervalP50 ?? 0, frame, accuracy: 1e-9)
        XCTAssertEqual(summary.sampleIntervalP50 ?? 0, frame / 2, accuracy: 1e-9)
        XCTAssertEqual(summary.sampleRateHz ?? 0, 120, accuracy: 1e-6)
        XCTAssertEqual(summary.ageP50 ?? 0, 0.004, accuracy: 1e-9)
        XCTAssertEqual(summary.ageMax ?? 0, 0.004, accuracy: 1e-9)
        XCTAssertEqual(summary.batchSizeP50, 2)
    }

    func testIntervalsDoNotSpanGesturesOrRests() {
        var stats = TouchStatistics()
        stats.beginGesture()
        stats.recordBatch(handlerTime: 1.0, sampleTimestamps: [0.995])
        stats.recordBatch(handlerTime: 1.5, sampleTimestamps: [1.495])  // finger rested 0.5 s
        stats.beginGesture()
        stats.recordBatch(handlerTime: 3.0, sampleTimestamps: [2.995])
        stats.recordBatch(handlerTime: 3.01, sampleTimestamps: [3.005])
        let summary = stats.summary
        XCTAssertEqual(summary.batchIntervalP50 ?? 0, 0.01, accuracy: 1e-9)
        XCTAssertEqual(summary.batchIntervalP95 ?? 0, 0.01, accuracy: 1e-9)
        XCTAssertEqual(summary.sampleIntervalP50 ?? 0, 0.01, accuracy: 1e-9)
        stats.reset()
        XCTAssertEqual(stats.summary.batches, 0)
        XCTAssertNil(stats.summary.ageP50)
    }

    func testFramePacingCountsDroppedFrames() {
        var pacing = FramePacing()
        let frame = 1.0 / 60
        var t = 10.0
        pacing.record(timestamp: t, targetTimestamp: t + frame)
        for _ in 0..<59 {
            t += frame
            pacing.record(timestamp: t, targetTimestamp: t + frame)
        }
        t += 3 * frame  // two frames dropped
        pacing.record(timestamp: t, targetTimestamp: t + frame)
        XCTAssertEqual(pacing.droppedFrames, 2)
        XCTAssertEqual(pacing.frames, 60)
        XCTAssertEqual(pacing.framesPerSecond ?? 0, 60, accuracy: 1e-6)
        XCTAssertEqual(pacing.maximumInterval ?? 0, 3 * frame, accuracy: 1e-9)
        XCTAssertEqual(pacing.droppedFraction, 2.0 / 62.0, accuracy: 1e-12)
        t += 2  // app paused: not a drop
        pacing.record(timestamp: t, targetTimestamp: t + frame)
        XCTAssertEqual(pacing.droppedFrames, 2)
    }

    func testLongestIntervalCoversTheWholeWindowNotOnlyTheRollingOne() {
        var pacing = FramePacing()
        XCTAssertNil(pacing.longestInterval)
        let frame = 1.0 / 60
        var t = 40.0
        pacing.record(timestamp: t, targetTimestamp: t + frame)
        t += 3 * frame  // two frames dropped, then 300 clean frames push it out of the rolling 240
        pacing.record(timestamp: t, targetTimestamp: t + frame)
        for _ in 0..<300 {
            t += frame
            pacing.record(timestamp: t, targetTimestamp: t + frame)
        }
        XCTAssertEqual(pacing.maximumInterval ?? 0, frame, accuracy: 1e-9)
        XCTAssertEqual(pacing.longestInterval ?? 0, 3 * frame, accuracy: 1e-9)
        XCTAssertEqual(pacing.droppedFrames, 2)
        XCTAssertEqual(pacing.frames, 301)
        t += 2  // a pause is not an interval
        pacing.record(timestamp: t, targetTimestamp: t + frame)
        XCTAssertEqual(pacing.longestInterval ?? 0, 3 * frame, accuracy: 1e-9)
        pacing.reset()
        XCTAssertNil(pacing.longestInterval)
        XCTAssertEqual(pacing.frames, 0)
    }

    func testFramePacingUsesTheTargetIntervalAtOneTwentyHertz() {
        // A 120 Hz link: `duration` would be 1/120 too, but the paced interval is what counts,
        // e.g. a 120 Hz display paced at 60 Hz must not report every other frame as dropped.
        var pacing = FramePacing()
        let fast = 1.0 / 120
        var t = 20.0
        pacing.record(timestamp: t, targetTimestamp: t + fast)
        for _ in 0..<119 {
            t += fast
            pacing.record(timestamp: t, targetTimestamp: t + fast)
        }
        XCTAssertEqual(pacing.droppedFrames, 0)
        XCTAssertEqual(pacing.framesPerSecond ?? 0, 120, accuracy: 1e-6)
        t += 2 * fast  // one frame dropped at 120 Hz
        pacing.record(timestamp: t, targetTimestamp: t + fast)
        XCTAssertEqual(pacing.droppedFrames, 1)

        var paced = FramePacing()
        let slow = 1.0 / 60
        t = 30.0
        for _ in 0..<60 {
            paced.record(timestamp: t, targetTimestamp: t + slow)  // display 120 Hz, link paced at 60
            t += slow
        }
        XCTAssertEqual(paced.droppedFrames, 0)
        XCTAssertEqual(paced.framesPerSecond ?? 0, 60, accuracy: 1e-6)
    }

    /// The self-test's windows: a freeze over half a second must show, also after a reset.
    func testAFreezeCountsWithNoMaximumGap() {
        var pacing = FramePacing(maximumGap: .infinity)
        pacing.reset()
        let frame = 1.0 / 60
        pacing.record(timestamp: 10, targetTimestamp: 10 + frame)
        pacing.record(timestamp: 10.8, targetTimestamp: 10.8 + frame)
        XCTAssertEqual(pacing.droppedFrames, 47)
        XCTAssertEqual(pacing.longestInterval ?? 0, 0.8, accuracy: 1e-9)
    }

    func testBreakSequenceDoesNotCountTheGapAsDroppedFrames() {
        var pacing = FramePacing()
        let frame = 1.0 / 60
        var t = 50.0
        for _ in 0..<10 {
            pacing.record(timestamp: t, targetTimestamp: t + frame)
            t += frame
        }
        XCTAssertEqual(pacing.frames, 9)
        t += 0.3  // 18 frames spent outside the window (shorter than maximumGap)
        pacing.breakSequence()
        pacing.record(timestamp: t, targetTimestamp: t + frame)
        XCTAssertEqual(pacing.droppedFrames, 0)
        XCTAssertEqual(pacing.frames, 9)
        t += frame
        pacing.record(timestamp: t, targetTimestamp: t + frame)
        XCTAssertEqual(pacing.frames, 10)
        XCTAssertEqual(pacing.droppedFrames, 0)
    }
}
