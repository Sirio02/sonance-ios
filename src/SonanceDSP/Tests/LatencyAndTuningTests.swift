import Foundation
import SonanceCore
import SonanceDSP
import XCTest

// Spike S0.3a, audio side: the drained touch timestamp (ADR 0007 latency), live hand tuning and the
// latency histogram math. See docs/design/platter-dsp.md, section 13.

final class LatencyAndTuningTests: XCTestCase {
    private let fs = testSampleRate

    // MARK: Drained touch timestamp

    func testCommandsExposeTheirTouchTimestamp() {
        XCTAssertEqual(ScratchCommand.handBegin(timestamp: 1.5).touchTimestamp, 1.5)
        XCTAssertEqual(ScratchCommand.handMove(deltaTurns: 0.1, timestamp: 2.5).touchTimestamp, 2.5)
        XCTAssertEqual(ScratchCommand.handEnd(velocityTurnsPerSecond: 0, timestamp: 3.5).touchTimestamp, 3.5)
        XCTAssertNil(ScratchCommand.setPitch(1).touchTimestamp)
        XCTAssertNil(ScratchCommand.setHandTuning(lead: 0, flickThreshold: 2, flickDeceleration: 4).touchTimestamp)
    }

    func testDrainRecordsTheNewestTouchTimestamp() {
        let ring = ScratchCommandRing()
        var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 48_000, motorOn: true))
        XCTAssertTrue(kernel.drainedTouchTimestamp.isNaN, "nothing drained yet")

        kernel.drain(ring)
        XCTAssertTrue(kernel.drainedTouchTimestamp.isNaN, "an empty drain records no touch")
        XCTAssertFalse(kernel.drainedTouch)

        XCTAssertTrue(ring.push(.setPitch(1.02)))
        kernel.drain(ring)
        XCTAssertTrue(kernel.drainedTouchTimestamp.isNaN, "non-hand commands carry no touch")

        // Several hand commands in one drain: the most recent (largest) timestamp, whatever the order.
        XCTAssertTrue(ring.push(.handBegin(timestamp: 10)))
        XCTAssertTrue(ring.push(.handMove(deltaTurns: 0.01, timestamp: 10.016)))
        XCTAssertTrue(ring.push(.handMove(deltaTurns: 0.01, timestamp: 10.008)))
        XCTAssertTrue(ring.push(.setRPM(45)))
        kernel.drain(ring)
        XCTAssertEqual(kernel.drainedTouchTimestamp, 10.016)
        XCTAssertTrue(kernel.drainedTouch)
        XCTAssertEqual(kernel.platter.mode, .hand, "the commands were still applied")
        XCTAssertEqual(kernel.platter.config.rpm, 45)

        // The next drain starts afresh.
        kernel.drain(ring)
        XCTAssertTrue(kernel.drainedTouchTimestamp.isNaN)

        // Non-finite timestamps are not latency samples; a finite one next to them still is.
        XCTAssertTrue(ring.push(.handMove(deltaTurns: 0.01, timestamp: .nan)))
        XCTAssertTrue(ring.push(.handMove(deltaTurns: 0.01, timestamp: .infinity)))
        kernel.drain(ring)
        XCTAssertTrue(kernel.drainedTouchTimestamp.isNaN)
        XCTAssertTrue(ring.push(.handMove(deltaTurns: 0.01, timestamp: -.infinity)))
        XCTAssertTrue(ring.push(.handEnd(velocityTurnsPerSecond: 0, timestamp: 10.1)))
        kernel.drain(ring)
        XCTAssertEqual(kernel.drainedTouchTimestamp, 10.1)
        XCTAssertEqual(kernel.platter.mode, .releasing)
    }

    func testControllerTimestampsReachTheKernel() {
        let ring = ScratchCommandRing()
        let controller = ScratchController(ring: ring)
        var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 48_000, motorOn: true))
        controller.begin(angle: 0, timestamp: 20)
        controller.move(deltaAngle: 0.1, timestamp: 20.004)
        controller.move(deltaAngle: 0.1, timestamp: 20.012)
        kernel.drain(ring)
        XCTAssertEqual(kernel.drainedTouchTimestamp, 20.012)
        controller.end(angularVelocity: 0, timestamp: 20.03)
        kernel.drain(ring)
        XCTAssertEqual(kernel.drainedTouchTimestamp, 20.03)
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
        XCTAssertTrue(kernel.drainedTouchTimestamp.isNaN, "tuning is not a touch")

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
