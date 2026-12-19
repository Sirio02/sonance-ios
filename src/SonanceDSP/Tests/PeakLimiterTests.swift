import Foundation
import SonanceDSP
import XCTest

// The limiter of the render path (ADR 0040): never above -1 dBFS once fully active, no step anywhere, invisible
// to a signal below the ceiling.

/// -1 dBFS exactly.
private let minusOneDecibel: Double = 0.891_250_938_133_745_5

private func limit(
    _ limiter: inout PeakLimiter, _ left: [Float], _ right: [Float], chunk: Int = 512, equalizerOn: Bool = false,
    crossfadeOn: Bool = false
) -> (left: [Float], right: [Float]) {
    var outLeft: [Float] = []
    var outRight: [Float] = []
    var done = 0
    while done < left.count {
        let end: Int = min(done + max(chunk, 1), left.count)
        var l: [Float] = Array(left[done..<end])
        var r: [Float] = Array(right[done..<end])
        l.withUnsafeMutableBufferPointer { (lb: inout UnsafeMutableBufferPointer<Float>) in
            r.withUnsafeMutableBufferPointer { (rb: inout UnsafeMutableBufferPointer<Float>) in
                guard let lp = lb.baseAddress, let rp = rb.baseAddress else { return }
                limiter.process(
                    left: lp, right: rp, frameCount: lb.count, equalizerOn: equalizerOn, crossfadeOn: crossfadeOn)
            }
        }
        outLeft += l
        outRight += r
        done = end
    }
    return (outLeft, outRight)
}

private func largestMagnitude(_ samples: ArraySlice<Float>) -> Double {
    var largest = 0.0
    for sample in samples { largest = max(largest, Double(abs(sample))) }
    return largest
}

private func largestStep(_ samples: [Float]) -> Double {
    var largest = 0.0
    for i in 1..<samples.count { largest = max(largest, abs(Double(samples[i]) - Double(samples[i - 1]))) }
    return largest
}

final class PeakLimiterTests: XCTestCase {
    func testHotInputNeverExceedsTheCeilingOnceFullyActive() {
        XCTAssertLessThanOrEqual(Double(PeakLimiter.ceiling), minusOneDecibel)
        XCTAssertGreaterThan(Double(PeakLimiter.ceiling), minusOneDecibel * 0.999)
        for crossfade in [false, true] {
            var limiter = PeakLimiter(sampleRate: 48_000)
            let left: [Float] = scaled(noise(count: 48_000, seed: 21), by: 4)
            let right: [Float] = scaled(noise(count: 48_000, seed: 22), by: 1.5)
            let output = limit(&limiter, left, right, equalizerOn: !crossfade, crossfadeOn: crossfade)
            XCTAssertTrue(limiter.isFullyActive)
            let ramp = 2_400  // 50 ms
            XCTAssertLessThanOrEqual(largestMagnitude(output.left[ramp...]), minusOneDecibel)
            XCTAssertLessThanOrEqual(largestMagnitude(output.right[ramp...]), minusOneDecibel)
            XCTAssertGreaterThan(largestMagnitude(output.left[ramp...]), 0.85, "it limits, it does not mute")
            let activity: LimiterActivity = limiter.takeActivity()
            XCTAssertGreaterThan(activity.limitedFrames, 40_000)
            XCTAssertEqual(activity.minimumGain, minusOneDecibel / 4, accuracy: 0.01)
            XCTAssertEqual(limiter.takeActivity(), LimiterActivity(), "read once")
        }
    }

    /// The EQ stage in front of it, pushed as far as the sliders go.
    func testTheWholeStageHoldsTheCeilingWithEveryBandUp() {
        let harness = StageHarness(gains: [Float](repeating: 12, count: 10))
        let input: [Float] = noise(count: 24_000, seed: 23)
        let output = harness.run(input, input)
        XCTAssertLessThanOrEqual(largestMagnitude(output.left[...]), minusOneDecibel)
        XCTAssertGreaterThan(harness.stage.takeLimiterActivity().limitedFrames, 10_000)
    }

    func testOneGainForBothChannels() {
        var limiter = PeakLimiter(sampleRate: 48_000, active: true)
        let left: [Float] = scaled(noise(count: 4_800, seed: 24), by: 3)
        let right: [Float] = scaled(left, by: 0.25)
        let output = limit(&limiter, left, right, equalizerOn: true)
        for i in 0..<left.count {
            XCTAssertEqual(output.right[i], output.left[i] * 0.25, accuracy: 1e-6, "the stereo image stays put")
        }
    }

    func testBelowTheCeilingTheSignalKeepsItsBits() {
        var limiter = PeakLimiter(sampleRate: 48_000)
        let input: [Float] = scaled(noise(count: 9_600, seed: 25), by: 0.89)
        let output = limit(&limiter, input, input, crossfadeOn: true)
        XCTAssertEqual(bitDifferences(output.left, input).count, 0)
        XCTAssertEqual(limiter.takeActivity(), LimiterActivity())
    }

    func testOutOfThePathItTouchesNothing() {
        var limiter = PeakLimiter(sampleRate: 48_000)
        var input: [Float] = scaled(noise(count: 2_000, seed: 26), by: 5)
        input[3] = .nan
        let output = limit(&limiter, input, input)
        XCTAssertEqual(bitDifferences(output.left, input).count, 0)
        XCTAssertFalse(limiter.isInPath)
    }

    /// A constant far above the ceiling is the harshest probe: any jump of the ceiling would show.
    func testTheCeilingRampsInAndOutWithoutAStep() {
        var limiter = PeakLimiter(sampleRate: 48_000)
        let hot = [Float](repeating: 1.5, count: 4_800)
        let before: [Float] = limit(&limiter, hot, hot).left
        let entering: [Float] = limit(&limiter, hot, hot, crossfadeOn: true).left
        XCTAssertTrue(limiter.isFullyActive)
        let leaving: [Float] = limit(&limiter, hot, hot).left
        XCTAssertFalse(limiter.isInPath)
        // 0.61 over 2400 frames is 0.00025 per frame.
        XCTAssertLessThan(largestStep(before + entering + leaving), 0.000_3)
        XCTAssertEqual(Double(entering[2_399]), minusOneDecibel, accuracy: 1e-4, "active after 50 ms")
        XCTAssertGreaterThan(entering[2_300], PeakLimiter.ceiling)
        XCTAssertEqual(leaving[2_399], 1.5, "gone after 50 ms")
    }

    func testTheReasonsAreIndependent() {
        var limiter = PeakLimiter(sampleRate: 48_000)
        let hot = [Float](repeating: 1.2, count: 3_000)
        _ = limit(&limiter, hot, hot, equalizerOn: true)
        XCTAssertTrue(limiter.isFullyActive)
        _ = limit(&limiter, hot, hot, equalizerOn: true, crossfadeOn: true)
        XCTAssertTrue(limiter.isFullyActive)
        let output = limit(&limiter, hot, hot, crossfadeOn: true)
        XCTAssertTrue(limiter.isFullyActive, "one reason is enough")
        XCTAssertLessThanOrEqual(largestMagnitude(output.left[...]), minusOneDecibel)
        _ = limit(&limiter, hot, hot)
        XCTAssertFalse(limiter.isInPath)
    }

    /// The first hot sample is already limited; afterwards the level comes back little by little, then exactly.
    func testAttackIsInstantAndReleaseIsGradual() {
        var limiter = PeakLimiter(sampleRate: 48_000, active: true)
        var input = [Float](repeating: 0.5, count: 144_000)  // 3 s
        input[100] = 2
        let output: [Float] = limit(&limiter, input, input, equalizerOn: true).left
        XCTAssertEqual(output[99], 0.5)
        XCTAssertEqual(Double(output[100]), minusOneDecibel, accuracy: 1e-5)
        XCTAssertLessThan(output[101], 0.25)
        var largestRise: Float = 0
        for i in 102..<input.count {
            XCTAssertGreaterThanOrEqual(output[i], output[i - 1])
            largestRise = max(largestRise, output[i] - output[i - 1])
        }
        XCTAssertLessThan(largestRise, 0.000_1)
        XCTAssertLessThan(output[100 + 4_800], 0.4, "not back yet after 100 ms")
        XCTAssertEqual(output[143_999], 0.5, "exact again in the end")
    }

    func testNonFiniteSamplesDoNotPoisonTheGain() {
        var bad: [Float] = scaled(noise(count: 5_000, seed: 27), by: 1.4)
        var clean: [Float] = bad
        for (index, value) in ([.nan, .infinity, -.infinity] as [Float]).enumerated() {
            bad[500 + index * 3] = value
            clean[500 + index * 3] = 0
        }
        var first = PeakLimiter(sampleRate: 48_000, active: true)
        var second = PeakLimiter(sampleRate: 48_000, active: true)
        let output = limit(&first, bad, bad, equalizerOn: true)
        let expected = limit(&second, clean, clean, equalizerOn: true)
        XCTAssertEqual(bitDifferences(output.left, expected.left).count, 0)
        // The largest finite input is only a very loud sample.
        let huge = [Float](repeating: .greatestFiniteMagnitude, count: 10)
        let limited = limit(&first, huge, huge, equalizerOn: true)
        XCTAssertLessThanOrEqual(largestMagnitude(limited.left[...]), minusOneDecibel)
    }

    func testTheResultDoesNotDependOnTheBlockSize() {
        let left: [Float] = scaled(noise(count: 12_000, seed: 28), by: 2)
        let right: [Float] = scaled(noise(count: 12_000, seed: 29), by: 2)
        var reference: [Float]?
        for chunk in [3_000, 1, 17, 256] {
            var limiter = PeakLimiter(sampleRate: 48_000)
            var output: [Float] = limit(&limiter, left, right, chunk: chunk, crossfadeOn: true).left
            output += limit(&limiter, left, right, chunk: chunk).left
            if let reference {
                XCTAssertEqual(bitDifferences(output, reference).count, 0, "blocks of \(chunk)")
            } else {
                reference = output
            }
        }
    }
}
