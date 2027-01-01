import Foundation
import XCTest

@testable import SonanceDSP

/// "Analogico" (ADR 0067), inside the whole output stage as in the render callback (`StageHarness`).
final class AnalogStageTests: XCTestCase {
    private func level(_ samples: [Float]) -> Double {
        let power: Double = samples.reduce(0) { (sum: Double, x: Float) -> Double in sum + Double(x) * Double(x) }
        return 10 * log10(max(power / Double(max(samples.count, 1)), 1e-30))
    }

    private func silence(_ count: Int) -> [Float] { [Float](repeating: 0, count: count) }

    /// Amplitude of `frequency` in `samples`.
    private func amplitude(_ samples: ArraySlice<Float>, _ frequency: Double, rate: Double) -> Double {
        var real: Double = 0
        var imaginary: Double = 0
        for (n, x) in samples.enumerated() {
            let angle: Double = 2 * Double.pi * frequency * Double(n) / rate
            real += Double(x) * cos(angle)
            imaginary += Double(x) * sin(angle)
        }
        return 2 * (real * real + imaginary * imaginary).squareRoot() / Double(samples.count)
    }

    func testOffTheSamplesAreNotTouched() {
        let harness = StageHarness()
        let left: [Float] = noise(count: 20_000, seed: 1)
        let right: [Float] = noise(count: 20_000, seed: 2)
        let output = harness.run(left, right)
        XCTAssertEqual(bitDifferences(output.left, left).count, 0)
        XCTAssertEqual(bitDifferences(output.right, right).count, 0)
        XCTAssertFalse(harness.stage.isInPath)
    }

    func testTheOutputDoesNotDependOnTheBlockSize() {
        let left: [Float] = scaled(noise(count: 30_000, seed: 3), by: 0.5)
        let right: [Float] = scaled(noise(count: 30_000, seed: 4), by: 0.5)
        func output(_ chunk: Int) -> (left: [Float], right: [Float]) {
            let harness = StageHarness()
            var first = harness.run(Array(left[0..<5_000]), Array(right[0..<5_000]), chunk: chunk)
            harness.analog.set(true)
            let second = harness.run(Array(left[5_000..<20_000]), Array(right[5_000..<20_000]), chunk: chunk)
            harness.analog.set(false)
            let third = harness.run(Array(left[20_000...]), Array(right[20_000...]), chunk: chunk)
            first.left += second.left + third.left
            first.right += second.right + third.right
            return first
        }
        let whole = output(30_000)
        for chunk in [1, 119, 512] {
            let parts = output(chunk)
            XCTAssertEqual(bitDifferences(parts.left, whole.left).count, 0, "blocks of \(chunk)")
            XCTAssertEqual(bitDifferences(parts.right, whole.right).count, 0, "blocks of \(chunk)")
        }
    }

    /// The switch makes no click, and once it is off again nothing of the effect is left.
    func testTheSwitchHasNoStepAndLeavesNothingBehind() {
        let harness = StageHarness()
        let tone: [Float] = sine(count: 48_000, cyclesPerFrame: 200 / 48_000, amplitude: 0.5)
        var output: [Float] = harness.run(Array(tone[0..<9_600]), Array(tone[0..<9_600])).left
        harness.analog.set(true)
        output += harness.run(Array(tone[9_600..<24_000]), Array(tone[9_600..<24_000])).left
        harness.analog.set(false)
        output += harness.run(Array(tone[24_000...]), Array(tone[24_000...])).left
        var steepest: Float = 0
        for n in 1..<output.count { steepest = max(steepest, abs(output[n] - output[n - 1])) }
        XCTAssertLessThan(steepest, 0.06, "the tone alone moves by 0.013 a frame, a tick by some hundredths")
        let settled: Int = 24_000 + 4_800 + 2_400  // its own ramp, then the limiter's
        XCTAssertEqual(bitDifferences(Array(output[settled...]), Array(tone[settled...])).count, 0)
        XCTAssertFalse(harness.stage.isInPath)
    }

    // MARK: Groove

    func testAStillRecordIsSilent() {
        let harness = StageHarness(analog: true)
        let still = harness.run(silence(48_000), silence(48_000), speed: 0)
        XCTAssertEqual(bitDifferences(still.left, silence(48_000)).count, 0)
        XCTAssertEqual(bitDifferences(still.right, silence(48_000)).count, 0)
        // It turned, then a hand holds it.
        _ = harness.run(silence(48_000), silence(48_000), speed: 1)
        let held = harness.run(silence(48_000), silence(48_000), speed: 0)
        XCTAssertLessThan(level(Array(held.left[24_000...])), -100)
    }

    func testTheGrooveIsHeardAtItsLevelAtEveryRate() {
        for rate: Double in [22_050, 44_100, 48_000, 96_000] {
            let harness = StageHarness(analog: true, rate: rate)
            let count = Int(4 * rate)
            let output = harness.run(silence(count), silence(count))
            let heard: Double = level(output.left)
            XCTAssertGreaterThan(heard, -51, "\(rate)")
            XCTAssertLessThan(heard, -43, "\(rate)")
            XCTAssertLessThan(output.left.map(abs).max() ?? 1, 0.25, "no tick is a bang, \(rate)")
            XCTAssertNotEqual(output.left, output.right)
        }
    }

    func testBackwardsItIsAsLoudAsForwards() {
        let harness = StageHarness(analog: true)
        let forward: Double = level(harness.run(silence(96_000), silence(96_000), speed: 1).left)
        let back: Double = level(harness.run(silence(96_000), silence(96_000), speed: -1).left)
        XCTAssertEqual(forward, back, accuracy: 2)
    }

    // MARK: Tone

    func testTheTopIsSofterAndTheLowMiddleFuller() {
        func gain(_ frequency: Double) -> Double {
            let harness = StageHarness(analog: true)
            let tone: [Float] = sine(count: 96_000, cyclesPerFrame: frequency / 48_000, amplitude: 0.1)
            let output: [Float] = harness.run(tone, tone).left
            return 20 * log10(amplitude(output[48_000...], frequency, rate: 48_000) / 0.1)
        }
        XCTAssertEqual(gain(1_000), -1.3, accuracy: 0.6)
        XCTAssertEqual(gain(170), 1.5, accuracy: 0.6)
        XCTAssertLessThan(gain(10_000), -8)
        XCTAssertLessThan(gain(15), -8)
    }

    func testTheDeepBassIsInMono() {
        let harness = StageHarness(analog: true)
        let bass: [Float] = sine(count: 96_000, cyclesPerFrame: 50 / 48_000, amplitude: 0.5)
        let output = harness.run(bass, silence(96_000))
        let left: Double = amplitude(output.left[48_000...], 50, rate: 48_000)
        let right: Double = amplitude(output.right[48_000...], 50, rate: 48_000)
        XCTAssertGreaterThan(left, 0.15)
        XCTAssertEqual(right / left, 1, accuracy: 0.25)
    }

    // MARK: Safety

    func testNoSamplePassesTheCeiling() {
        let harness = StageHarness(analog: true)
        let output = harness.run(
            scaled(noise(count: 48_000, seed: 5), by: 1.4), scaled(noise(count: 48_000, seed: 6), by: 1.4))
        for side in [output.left, output.right] {
            XCTAssertLessThanOrEqual(side.map(abs).max() ?? 9, PeakLimiter.ceiling)
        }
    }

    func testASampleThatIsNotANumberDoesNotStay() {
        let harness = StageHarness(analog: true)
        var input: [Float] = silence(48_000)
        input[100] = .nan
        input[200] = .infinity
        let output = harness.run(input, silence(48_000), speed: .nan)
        XCTAssertTrue(output.left.allSatisfy { (x: Float) -> Bool in x.isFinite })
        XCTAssertTrue(output.right.allSatisfy { (x: Float) -> Bool in x.isFinite })
    }

    func testOneChannelAlone() {
        let control = AnalogSwitch(on: true)
        var stage = AnalogStage(control: control, sampleRate: 48_000)
        defer { stage.destroy() }
        var samples: [Float] = sine(count: 4_800, cyclesPerFrame: 400 / 48_000, amplitude: 0.3)
        samples.withUnsafeMutableBufferPointer { (buffer: inout UnsafeMutableBufferPointer<Float>) in
            guard let base = buffer.baseAddress else { return }
            let done: (frames: Int, inPath: Bool) = stage.process(left: base, right: nil, frameCount: 4_800, rate: 1)
            XCTAssertEqual(done.frames, 4_800)
            XCTAssertTrue(done.inPath)
        }
        XCTAssertGreaterThan(level(Array(samples[2_400...])), -20)
        control.set(false)
        samples.withUnsafeMutableBufferPointer { (buffer: inout UnsafeMutableBufferPointer<Float>) in
            guard let base = buffer.baseAddress else { return }
            let done: (frames: Int, inPath: Bool) = stage.process(left: base, right: nil, frameCount: 4_800, rate: 1)
            XCTAssertEqual(done.frames, 2_400, "it stops where its ramp ends")
        }
        XCTAssertFalse(stage.isInPath)
        XCTAssertTrue(stage.isAtRest)
    }
}
