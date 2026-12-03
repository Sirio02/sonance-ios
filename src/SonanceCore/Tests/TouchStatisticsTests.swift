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
        pacing.record(timestamp: t, expectedDuration: frame)
        for _ in 0..<59 {
            t += frame
            pacing.record(timestamp: t, expectedDuration: frame)
        }
        t += 3 * frame  // two frames dropped
        pacing.record(timestamp: t, expectedDuration: frame)
        XCTAssertEqual(pacing.droppedFrames, 2)
        XCTAssertEqual(pacing.frames, 60)
        XCTAssertEqual(pacing.framesPerSecond ?? 0, 60, accuracy: 1e-6)
        XCTAssertEqual(pacing.maximumInterval ?? 0, 3 * frame, accuracy: 1e-9)
        XCTAssertEqual(pacing.droppedFraction, 2.0 / 62.0, accuracy: 1e-12)
        t += 2  // app paused: not a drop
        pacing.record(timestamp: t, expectedDuration: frame)
        XCTAssertEqual(pacing.droppedFrames, 2)
    }
}
