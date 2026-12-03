import Foundation
import SonanceCore
import SonanceDSP
import XCTest

// Spike S0.3a, audio side: the touch-batch markers (ADR 0007 latency), live hand tuning and the
// latency histogram math. See docs/design/platter-dsp.md, section 13.

final class LatencyAndTuningTests: XCTestCase {
    private let fs = testSampleRate

    // MARK: Touch-batch markers

    private func stored(_ batches: TouchBatchTimestamps) -> [Double] {
        (0..<batches.count).map { batches[$0] }
    }

    func testTouchBatchStorageKeepsTheOldestAndCountsTheRest() {
        var batches = TouchBatchTimestamps()
        XCTAssertEqual(TouchBatchTimestamps.capacity, 8)
        XCTAssertEqual(batches.total, 0)
        XCTAssertTrue(batches[0].isNaN, "outside 0..<count reads NaN")
        for k in 0..<11 { batches.append(Double(k)) }
        XCTAssertEqual(batches.count, 8)
        XCTAssertEqual(batches.overflow, 3)
        XCTAssertEqual(batches.total, 11)
        XCTAssertEqual(stored(batches), [0, 1, 2, 3, 4, 5, 6, 7], "the oldest are kept")
        XCTAssertTrue(batches[8].isNaN)
        XCTAssertTrue(batches[-1].isNaN)
        batches.removeAll()
        XCTAssertEqual(batches.total, 0)
        batches.append(42)
        XCTAssertEqual(stored(batches), [42])
    }

    func testMarkersAreNotPlatterCommands() {
        var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 48_000, motorOn: true))
        let before = kernel.platter
        kernel.apply(.touchBatch(timestamp: 3))
        XCTAssertEqual(kernel.platter.snapshot, before.snapshot)
        XCTAssertEqual(kernel.platter.config, before.config)
        XCTAssertEqual(kernel.drainedTouchBatches.total, 0, "only drain collects markers")
    }

    func testEachDrainedMarkerIsOneSample() {
        let ring = ScratchCommandRing()
        var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 48_000, motorOn: true))
        XCTAssertEqual(kernel.drainedTouchBatches.total, 0, "nothing drained yet")
        kernel.drain(ring)
        XCTAssertEqual(kernel.drainedTouchBatches.total, 0, "an empty drain records nothing")

        // Hand commands alone are not latency samples (a held-still grab, an end from the view
        // leaving the window carry synthetic times).
        XCTAssertTrue(ring.push(.handBegin(timestamp: 10)))
        XCTAssertTrue(ring.push(.handMove(deltaTurns: 0.01, timestamp: 10.004)))
        XCTAssertTrue(ring.push(.setPitch(1.02)))
        kernel.drain(ring)
        XCTAssertEqual(kernel.drainedTouchBatches.total, 0)
        XCTAssertEqual(kernel.platter.mode, .hand, "the commands were applied")

        // Two batches drained by one callback: two samples, in delivery order, the older one too.
        XCTAssertTrue(ring.push(.handMove(deltaTurns: 0.01, timestamp: 10.010)))
        XCTAssertTrue(ring.push(.touchBatch(timestamp: 10.010)))
        XCTAssertTrue(ring.push(.handMove(deltaTurns: 0.01, timestamp: 10.020)))
        XCTAssertTrue(ring.push(.handMove(deltaTurns: 0.01, timestamp: 10.027)))
        XCTAssertTrue(ring.push(.touchBatch(timestamp: 10.027)))
        XCTAssertTrue(ring.push(.setRPM(45)))
        kernel.drain(ring)
        XCTAssertEqual(stored(kernel.drainedTouchBatches), [10.010, 10.027])
        XCTAssertEqual(kernel.drainedTouchBatches.overflow, 0)
        XCTAssertEqual(kernel.platter.config.rpm, 45, "commands after a marker are applied")
        XCTAssertNil(ring.pop())

        // The next drain starts afresh.
        kernel.drain(ring)
        XCTAssertEqual(kernel.drainedTouchBatches.total, 0)

        // Non-finite marker timestamps are ignored; a finite one next to them still counts.
        XCTAssertTrue(ring.push(.touchBatch(timestamp: .nan)))
        XCTAssertTrue(ring.push(.touchBatch(timestamp: .infinity)))
        XCTAssertTrue(ring.push(.handEnd(velocityTurnsPerSecond: 0, timestamp: 10.1)))
        XCTAssertTrue(ring.push(.touchBatch(timestamp: 10.1)))
        kernel.drain(ring)
        XCTAssertEqual(stored(kernel.drainedTouchBatches), [10.1])
        XCTAssertEqual(kernel.drainedTouchBatches.total, 1)
        XCTAssertEqual(kernel.platter.mode, .releasing)
    }

    func testMarkerOverflowInOneDrainKeepsTheOldest() {
        let ring = ScratchCommandRing()
        var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 48_000, motorOn: true))
        for k in 0..<12 {
            XCTAssertTrue(ring.push(.handMove(deltaTurns: 0.001, timestamp: 20 + Double(k) * 0.016)))
            XCTAssertTrue(ring.push(.touchBatch(timestamp: 20 + Double(k) * 0.016)))
        }
        kernel.drain(ring)
        let batches = kernel.drainedTouchBatches
        XCTAssertEqual(batches.count, 8)
        XCTAssertEqual(batches.overflow, 4)
        XCTAssertEqual(batches.total, 12)
        XCTAssertEqual(stored(batches), (0..<8).map { 20 + Double($0) * 0.016 }, "conservative: the oldest")
        XCTAssertNil(ring.pop(), "every command was still consumed")
    }

    func testControllerMarkersReachTheKernel() {
        let ring = ScratchCommandRing()
        let controller = ScratchController(ring: ring)
        var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 48_000, motorOn: true))
        controller.begin(angle: 0, timestamp: 20)
        controller.markTouchBatch(timestamp: 20)
        controller.move(deltaAngle: 0.1, timestamp: 20.004)
        controller.move(deltaAngle: 0.1, timestamp: 20.012)
        controller.markTouchBatch(timestamp: 20.012)
        controller.markTouchBatch(timestamp: .nan)  // not pushed
        kernel.drain(ring)
        XCTAssertEqual(stored(kernel.drainedTouchBatches), [20, 20.012])
        controller.end(angularVelocity: 0, timestamp: 20.03)
        kernel.drain(ring)
        XCTAssertEqual(kernel.drainedTouchBatches.total, 0, "an end without a marker is no sample")
        controller.markTouchBatch(timestamp: 20.03)
        kernel.drain(ring)
        XCTAssertEqual(stored(kernel.drainedTouchBatches), [20.03])
        XCTAssertEqual(controller.droppedCommands, 0)
    }

    func testMarkersNeverTakeTheRoomOfHandCommands() {
        // Capacity 16: a marker must leave max(4, 16 / 8) = 4 slots free.
        let ring = ScratchCommandRing(minimumCapacity: 16)
        let controller = ScratchController(ring: ring)
        controller.begin(angle: 0, timestamp: 0)                                     // 1 used
        for k in 1...11 { controller.move(deltaAngle: 0.01, timestamp: Double(k)) }  // 12 used
        controller.markTouchBatch(timestamp: 11)               // would leave 3 free: refused
        controller.move(deltaAngle: 0.01, timestamp: 12)
        controller.move(deltaAngle: 0.01, timestamp: 13)
        controller.move(deltaAngle: 0.01, timestamp: 14)                             // 15 used
        controller.end(angularVelocity: 0, timestamp: 14)                            // 16: full
        XCTAssertEqual(controller.droppedCommands, 0, "the reserve kept room for the hand commands")
        controller.markTouchBatch(timestamp: 14)                       // full: dropped, not counted
        XCTAssertEqual(controller.droppedCommands, 0, "a dropped marker is not a dropped command")

        var markers = 0
        var commands = 0
        while let command = ring.pop() {
            if case .touchBatch = command { markers += 1 } else { commands += 1 }
        }
        XCTAssertEqual(markers, 0)
        XCTAssertEqual(commands, 16)

        // Dropped markers are never retried: the next one goes out alone.
        controller.markTouchBatch(timestamp: 15)
        XCTAssertEqual(ring.pop(), .touchBatch(timestamp: 15))
        XCTAssertNil(ring.pop())
    }

    func testLowPriorityPushKeepsTheReserveFree() {
        let ring = ScratchCommandRing(minimumCapacity: 16)
        for k in 0..<12 { XCTAssertTrue(ring.push(.setPitch(Double(k)), keepingFree: 4)) }
        XCTAssertFalse(ring.push(.setPitch(12), keepingFree: 4), "4 slots must stay free")
        XCTAssertTrue(ring.push(.setPitch(12)), "a plain push uses the reserve")
        XCTAssertTrue(ring.push(.setPitch(13), keepingFree: -5), "a negative reserve means 0")
        XCTAssertFalse(ring.push(.setPitch(14), keepingFree: 100), "a reserve past the capacity stores nothing")
        XCTAssertTrue(ring.push(.setPitch(14)))
        XCTAssertTrue(ring.push(.setPitch(15)))
        XCTAssertFalse(ring.push(.setPitch(16)))
        for k in 0..<16 { XCTAssertEqual(ring.pop(), .setPitch(Double(k))) }
        XCTAssertNil(ring.pop())
    }

    // MARK: Live hand tuning

    func testHandTuningIsAppliedAndSanitized() {
        let ring = ScratchCommandRing()
        let controller = ScratchController(ring: ring)
        var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 0, motorOn: true))
        let before = kernel.platter.config

        controller.setHandTuning(lead: 0, flickThreshold: 1.5, flickDeceleration: 8)
        kernel.drain(ring)
        XCTAssertEqual(kernel.platter.config.handLead, 0)
        XCTAssertEqual(kernel.platter.config.flickThreshold, 1.5)
        XCTAssertEqual(kernel.platter.config.flickDeceleration, 8)
        XCTAssertEqual(kernel.drainedTouchBatches.total, 0, "tuning is not a touch")

        // Non-finite keeps the setting, out of range is clamped like any PlatterConfig.
        kernel.apply(.setHandTuning(lead: .nan, flickThreshold: 1_000, flickDeceleration: -3))
        XCTAssertEqual(kernel.platter.config.handLead, 0)
        XCTAssertEqual(kernel.platter.config.flickThreshold, 100)
        XCTAssertEqual(kernel.platter.config.flickDeceleration, 0.5)
        kernel.apply(.setHandTuning(lead: -2, flickThreshold: .infinity, flickDeceleration: .nan))
        XCTAssertEqual(kernel.platter.config.handLead, -0.5)
        XCTAssertEqual(kernel.platter.config.flickThreshold, 100)
        XCTAssertEqual(kernel.platter.config.flickDeceleration, 0.5)

        // Nothing else in the configuration moved.
        var expected = before
        expected.handLead = -0.5
        expected.flickThreshold = 100
        expected.flickDeceleration = 0.5
        XCTAssertEqual(kernel.platter.config, expected)
        XCTAssertEqual(kernel.platter.rate, 1)
    }

    func testFlickTuningChangesHowAReleaseIsClassified() {
        // Hand held still (rate 0), released with 0.8 turn/s = 1.44x at 33 1/3: below the default
        // flick threshold (2.5x) it rejoins the motor within the release time; with the threshold
        // tuned to 1x it is a flick, and with a slow deceleration it is still coasting after 0.5 s.
        func modeAfterRelease(tuned: Bool) -> PlatterModel.Mode {
            var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 96_000, motorOn: true))
            if tuned { kernel.apply(.setHandTuning(lead: -0.5, flickThreshold: 1, flickDeceleration: 0.5)) }
            kernel.apply(.handBegin(timestamp: 5))
            _ = render(&kernel, window: .empty, frames: 4_800)
            kernel.apply(.handEnd(velocityTurnsPerSecond: 0.8, timestamp: 5.1))
            _ = render(&kernel, window: .empty, frames: 24_000)
            return kernel.platter.mode
        }
        XCTAssertEqual(modeAfterRelease(tuned: false), .coupled)
        XCTAssertEqual(modeAfterRelease(tuned: true), .releasing)
    }

    /// Baby scratch with the lead switched at peak hand velocity: -0.5 -> 0 -> +0.25 -> -0.5.
    private func tunedScratchCommands(withTuning: Bool) -> [Int: [ScratchCommand]] {
        var commands = handCommands(
            startFrame: 4_800, touchSeconds: 1, release: (seconds: 1.05, turnsPerSecond: 0),
            hand: { t in 0.05 * (1 - cos(2 * Double.pi * 4 * t)) })
        if withTuning {
            for (seconds, lead) in [(0.5625, 0.0), (0.6875, 0.25), (0.8125, -0.5)] {
                commands[4_800 + Int(seconds * fs), default: []].append(
                    .setHandTuning(lead: lead, flickThreshold: 2.5, flickDeceleration: 4))
            }
        }
        return commands
    }

    func testHandTuningMidGestureHasNoRateDiscontinuity() {
        let cycles = 1_000.0 / fs
        let pcm = TestPCM(left: sine(count: 576_000, cyclesPerFrame: cycles, amplitude: 0.8))
        let slope = 2 * (2 * 0.8 * sin(Double.pi * cycles))
        let peak = 1.25 * 0.8
        var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 288_000, motorOn: true))
        let report = checkContinuity(
            kernel: &kernel, window: pcm.window(), frames: 72_000, commands: tunedScratchCommands(withTuning: true),
            slope: slope, peak: peak)
        // The section 9 bound and the per-sample kinematic limits of every other scratch test.
        XCTAssertLessThanOrEqual(report.worstRatio, 1, "an output step is not explained by motion or gain")
        XCTAssertLessThanOrEqual(report.largestPositionStep, 6.002)
        XCTAssertLessThan(report.largestRateStep, 0.02)
        XCTAssertEqual(report.silentFrames, 0)
        XCTAssertEqual(kernel.platter.config.handLead, -0.5)
        XCTAssertEqual(kernel.platter.mode, .coupled)
        XCTAssertEqual(kernel.platter.rate, 1)
    }

    func testHandTuningMidGestureReallyChangesTheTrajectory() {
        // At t = 0.6875 s (peak hand velocity, 0.125 s after the switch to lead 0) the record aims
        // at the latest touch instead of half an interval behind it: hundreds of frames apart.
        func playhead(withTuning: Bool) -> Double {
            let commands = tunedScratchCommands(withTuning: withTuning)
            var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 288_000, motorOn: true))
            var sample: Float = 0
            for n in 0..<(4_800 + Int(0.6875 * fs)) {
                if let batch = commands[n] { for command in batch { kernel.apply(command) } }
                withUnsafeMutablePointer(to: &sample) { pointer in
                    kernel.render(
                        window: .empty, left: UnsafeMutableBufferPointer(start: pointer, count: 1), right: nil,
                        frameCount: 1)
                }
            }
            return kernel.platter.playhead
        }
        XCTAssertGreaterThan(abs(playhead(withTuning: true) - playhead(withTuning: false)), 100)
    }

    // MARK: Latency histogram

    func testBinIndexCoversTheRangeAndOverflows() {
        let w = 0.000_25
        XCTAssertEqual(LatencyHistogramSnapshot.binIndex(of: 0, binWidth: w, binCount: 256), 0)
        XCTAssertEqual(LatencyHistogramSnapshot.binIndex(of: 0.000_1, binWidth: w, binCount: 256), 0)
        XCTAssertEqual(LatencyHistogramSnapshot.binIndex(of: 0.000_3, binWidth: w, binCount: 256), 1)
        XCTAssertEqual(LatencyHistogramSnapshot.binIndex(of: 0.012_1, binWidth: w, binCount: 256), 48)
        XCTAssertEqual(LatencyHistogramSnapshot.binIndex(of: 0.063_9, binWidth: w, binCount: 256), 255)
        XCTAssertEqual(LatencyHistogramSnapshot.binIndex(of: 0.064_1, binWidth: w, binCount: 256), 256)
        XCTAssertEqual(LatencyHistogramSnapshot.binIndex(of: 5, binWidth: w, binCount: 256), 256)
        XCTAssertEqual(LatencyHistogramSnapshot.binIndex(of: .nan, binWidth: w, binCount: 256), 256)
    }

    func testPercentilesAreNearestRankAtTheUpperBinEdge() {
        let histogram = LatencyHistogram()
        XCTAssertEqual(histogram.binWidth, 0.000_25)
        XCTAssertEqual(histogram.binCount, 256)
        // 100 values, 0.1 ms apart, never on a bin edge: v_k = k * 0.1 ms + 0.03 ms.
        var values: [Double] = []
        for k in 1...100 { values.append(Double(k) * 0.000_1 + 0.000_03) }
        for value in values.reversed() { histogram.record(value) }
        let snapshot = histogram.snapshot()
        XCTAssertEqual(snapshot.counts.count, 257)
        XCTAssertEqual(snapshot.count, 100)
        XCTAssertEqual(snapshot.negativeCount, 0)
        XCTAssertEqual(snapshot.maximum, values[99])

        // p50 = v_50 = 5.03 ms -> bin 20 -> 5.25 ms; p95 = v_95 = 9.53 ms -> bin 38 -> 9.75 ms;
        // p100 = bin edge 10.25 ms capped by the maximum 10.03 ms; p0 = rank 1 -> 0.25 ms.
        XCTAssertEqual(snapshot.percentile(0.5), 0.005_25, accuracy: 1e-12)
        XCTAssertEqual(snapshot.percentile(0.95), 0.009_75, accuracy: 1e-12)
        XCTAssertEqual(snapshot.percentile(1), values[99])
        XCTAssertEqual(snapshot.percentile(0), 0.000_25, accuracy: 1e-12)

        // In general: never below the true nearest-rank value, at most one bin above it.
        var fraction = 0.0
        while fraction <= 1 {
            let rank = max(1, Int((fraction * 100).rounded(.up)))
            let truth = values[rank - 1]
            let estimate = snapshot.percentile(fraction)
            XCTAssertGreaterThanOrEqual(estimate, truth, "p\(fraction)")
            XCTAssertLessThanOrEqual(estimate, truth + 0.000_25, "p\(fraction)")
            fraction += 0.01
        }
    }

    func testOverflowNegativeAndNonFiniteValues() {
        let histogram = LatencyHistogram()
        histogram.record(0.001_1)
        histogram.record(0.1)
        histogram.record(0.2)
        histogram.record(-0.003)
        histogram.record(.nan)
        histogram.record(.infinity)
        histogram.record(-.infinity)
        let snapshot = histogram.snapshot()
        XCTAssertEqual(snapshot.count, 3, "non-finite values are ignored, negative ones counted apart")
        XCTAssertEqual(snapshot.negativeCount, 1)
        XCTAssertEqual(snapshot.counts[256], 2, "64 ms and above go to the overflow bin")
        XCTAssertEqual(snapshot.maximum, 0.2)
        XCTAssertEqual(snapshot.percentile(0.95), 0.2, "a rank in the overflow bin reads the maximum")
        XCTAssertEqual(snapshot.percentile(0.5), 0.2)
        XCTAssertEqual(snapshot.percentile(0.3), 0.001_25, accuracy: 1e-12)
    }

    func testResetAndEmptyHistogram() {
        let histogram = LatencyHistogram(binWidth: 0.001, binCount: 8)
        XCTAssertEqual(histogram.snapshot().percentile(0.5), 0, "empty: 0")
        histogram.record(0.002_5)
        histogram.record(-1)
        histogram.record(0.05)
        histogram.reset()
        let snapshot = histogram.snapshot()
        XCTAssertEqual(snapshot.counts, [UInt64](repeating: 0, count: 9))
        XCTAssertEqual(snapshot.negativeCount, 0)
        XCTAssertEqual(snapshot.maximum, 0)
        XCTAssertEqual(snapshot.percentile(0.95), 0)

        // Degenerate settings fall back to legal ones.
        let fallback = LatencyHistogram(binWidth: -1, binCount: 0)
        XCTAssertEqual(fallback.binWidth, 0.000_25)
        XCTAssertEqual(fallback.binCount, 1)
        fallback.record(0.000_1)
        fallback.record(0.01)
        XCTAssertEqual(fallback.snapshot().counts, [1, 1])
    }

    func testARaceWithResetNeverReportsLessThanTheBinEdge() {
        // A reset that raced the writer can leave counts above a smaller maximum.
        let snapshot = LatencyHistogramSnapshot(binWidth: 0.001, counts: [0, 0, 0, 4, 0], maximum: 0.000_5)
        XCTAssertEqual(snapshot.percentile(0.5), 0.004, accuracy: 1e-12)
    }
}
