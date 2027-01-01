import Foundation
import XCTest

@testable import SonanceDSP

// The equalizer of the render path and its hand-over from the main thread (ADR 0040). The whole output stage
// (equalizer, then limiter) runs here exactly as in the render callback.

/// Owns an exchange and an output stage, and feeds arrays through it in blocks.
final class StageHarness {
    let exchange: EqualizerExchange
    let analog: AnalogSwitch
    var stage: OutputStage
    let rate: Double

    /// Starts settled on the given setting (flat by default).
    init(gains: [Float] = [], preamp: Float = 0, analog isAnalog: Bool = false, rate: Double = 48_000) {
        let analog = AnalogSwitch(on: isAnalog)
        self.analog = analog
        let exchange = EqualizerExchange()
        let table = EqualizerTable(gains: gains, preamp: preamp, sampleRate: rate)
        self.exchange = exchange
        self.rate = rate
        stage = OutputStage(exchange: exchange, table: table, analog: analog, sampleRate: rate)
    }

    deinit {
        stage.destroy()
    }

    func set(_ gains: [Float], preamp: Float = 0) {
        exchange.publish(EqualizerTable(gains: gains, preamp: preamp, sampleRate: rate))
    }

    func run(
        _ left: [Float], _ right: [Float], chunk: Int = 512, crossfadeOn: Bool = false, speed: Double = 1
    ) -> (left: [Float], right: [Float]) {
        var outLeft: [Float] = left
        var outRight: [Float] = right
        let frames: Int = min(left.count, right.count)
        outLeft.withUnsafeMutableBufferPointer { (leftBuffer: inout UnsafeMutableBufferPointer<Float>) in
            outRight.withUnsafeMutableBufferPointer { (rightBuffer: inout UnsafeMutableBufferPointer<Float>) in
                guard let l = leftBuffer.baseAddress, let r = rightBuffer.baseAddress else { return }
                var done = 0
                while done < frames {
                    let n: Int = min(max(chunk, 1), frames - done)
                    stage.process(left: l + done, right: r + done, frameCount: n, crossfadeOn: crossfadeOn, rate: speed)
                    done += n
                }
            }
        }
        return (outLeft, outRight)
    }
}

/// Ten gains, all 0 except the bands given.
func bandGains(_ bands: [Int: Float]) -> [Float] {
    var gains = [Float](repeating: 0, count: 10)
    for (band, gain) in bands { gains[band] = gain }
    return gains
}

func scaled(_ samples: [Float], by factor: Float) -> [Float] {
    samples.map { (sample: Float) -> Float in sample * factor }
}

/// Number of samples whose bits differ, and the first of them.
func bitDifferences(_ a: [Float], _ b: [Float]) -> (count: Int, first: Int) {
    var count = 0
    var first = -1
    for i in 0..<min(a.count, b.count) where a[i].bitPattern != b[i].bitPattern {
        if first < 0 { first = i }
        count += 1
    }
    return (count, first)
}

private func rootMeanSquare(_ samples: ArraySlice<Float>) -> Double {
    var sum = 0.0
    for sample in samples { sum += Double(sample) * Double(sample) }
    return (sum / Double(max(samples.count, 1))).squareRoot()
}

final class EqualizerTests: XCTestCase {
    // MARK: Response

    func testEachBandHasItsGainAtItsCentre() {
        for rate in [44_100.0, 48_000.0] {
            for band in 0..<10 {
                for gain in [12, -12] as [Float] {
                    let frequency: Double = EqualizerTable.bandFrequencies[band]
                    let frames = Int(rate)
                    let input: [Float] = sine(count: frames, cyclesPerFrame: frequency / rate, amplitude: 0.1)
                    let harness = StageHarness(gains: bandGains([band: gain]), rate: rate)
                    let output = harness.run(input, input)
                    let tail: Range<Int> = (frames / 2)..<frames
                    for channel in [output.left, output.right] {
                        let ratio: Double = rootMeanSquare(channel[tail]) / rootMeanSquare(input[tail])
                        let measured: Double = 20 * log10(ratio)
                        XCTAssertEqual(measured, Double(gain), accuracy: 0.5, "\(frequency) Hz at \(rate) Hz")
                    }
                }
            }
        }
    }

    func testTheCurvePeakCountsOverlappingBands() {
        XCTAssertEqual(EqualizerTable.curvePeak(gains: []), 0)
        XCTAssertLessThan(EqualizerTable.curvePeak(gains: [-3, -6, -1]), 0.05)
        XCTAssertEqual(EqualizerTable.curvePeak(gains: bandGains([5: 6])), 6, accuracy: 0.1)
        // Every band up: no tone at any frequency comes out louder than the peak says, and far more than one band.
        let all = [Float](repeating: 6, count: 10)
        let peak: Double = EqualizerTable.curvePeak(gains: all)
        XCTAssertGreaterThan(peak, 7)
        for frequency in [45.0, 90.0, 700.0, 1_000.0, 2_900.0, 11_000.0] {
            let input: [Float] = sine(count: 48_000, cyclesPerFrame: frequency / 48_000, amplitude: 0.05)
            let output: [Float] = StageHarness(gains: all).run(input, input).left
            let ratio: Double = rootMeanSquare(output[24_000...]) / rootMeanSquare(input[24_000...])
            XCTAssertLessThanOrEqual(20 * log10(ratio), peak + 0.1, "\(frequency) Hz")
        }
    }

    func testPreampAloneIsAPlainGain() {
        let input: [Float] = scaled(noise(count: 4_000, seed: 5), by: 0.5)
        let harness = StageHarness(preamp: -6)
        let output = harness.run(input, input)
        let factor: Double = pow(10, -6.0 / 20)
        for i in 0..<input.count {
            XCTAssertEqual(Double(output.left[i]), Double(input[i]) * factor, accuracy: 1e-6)
        }
    }

    /// At low rates the top bands are out of reach: neutral, and the rest stays stable.
    func testBandsNearNyquistAreNeutralAndEveryRateIsStable() {
        let top: [Float] = bandGains([8: 12, 9: 12])
        XCTAssertTrue(EqualizerTable(gains: top, preamp: 0, sampleRate: 16_000).isBypass)
        XCTAssertTrue(EqualizerTable(gains: top, preamp: 0, sampleRate: 8_000).isBypass)
        XCTAssertFalse(EqualizerTable(gains: top, preamp: 0, sampleRate: 44_100).isBypass)
        for rate in [8_000.0, 11_025.0, 16_000.0, 22_050.0, 32_000.0, 96_000.0] {
            for gain in [12, -12] as [Float] {
                let harness = StageHarness(gains: [Float](repeating: gain, count: 10), rate: rate)
                let input: [Float] = scaled(noise(count: 20_000, seed: 8), by: 0.01)
                let output = harness.run(input, input)
                XCTAssertTrue(output.left.allSatisfy { (y: Float) -> Bool in y.isFinite && abs(y) < 0.5 }, "\(rate)")
            }
        }
    }

    // MARK: Transparent path

    func testFlatIsBitIdentical() {
        let harness = StageHarness()
        var left: [Float] = scaled(noise(count: 9_000, seed: 1), by: 3)  // hot on purpose: no limiter either
        let right: [Float] = noise(count: 9_000, seed: 2)
        left[10] = -0.0
        left[11] = .leastNonzeroMagnitude
        left[12] = .infinity
        left[13] = .nan
        let output = harness.run(left, right, chunk: 333)
        XCTAssertEqual(bitDifferences(output.left, left).count, 0)
        XCTAssertEqual(bitDifferences(output.right, right).count, 0)
        XCTAssertFalse(harness.stage.isInPath)

        harness.set([Float](repeating: 0, count: 10))  // flat again: no fade to do
        let again = harness.run(left, right)
        XCTAssertEqual(bitDifferences(again.left, left).count, 0)
        XCTAssertFalse(harness.stage.isInPath)
    }

    func testSwitchingOffFadesBackToTheExactSignal() {
        let harness = StageHarness(gains: bandGains([0: 6, 5: -4]), preamp: -6)
        let left: [Float] = scaled(noise(count: 12_000, seed: 3), by: 0.5)
        let right: [Float] = scaled(noise(count: 12_000, seed: 4), by: 0.5)
        let on = harness.run(left, right)
        XCTAssertGreaterThan(bitDifferences(on.left, left).count, 11_000)

        harness.set([])
        let off = harness.run(left, right, chunk: 100)
        XCTAssertNotEqual(bitDifferences(Array(off.left[0..<960]), Array(left[0..<960])).count, 0, "it fades")
        XCTAssertEqual(bitDifferences(Array(off.left[960...]), Array(left[960...])).count, 0, "then it is exact")
        XCTAssertEqual(bitDifferences(Array(off.right[960...]), Array(right[960...])).count, 0)
        XCTAssertFalse(harness.stage.isInPath, "the limiter left too, 50 ms later")
    }

    // MARK: Changes

    /// Changes every 311 frames, so most of them arrive while a 960-frame fade runs. No output step exceeds the
    /// slope of a tone at the largest level heard plus one frame of a fade between two such tones (with 10% margin).
    func testChangesMakeNoStep() {
        let patterns: [[Float]] = [
            [12, 0, -12, 6, 0, 12, -6, 0, 12, 0], [-12, 12, 0, 0, -12, -6, 12, 12, 0, -12], [],
            [0, 12, 12, 12, 0, 12, 0, 0, 0, 6], [6, -12, 12, -6, 12, -12, 0, 6, -12, 0],
        ]
        for frequency in [40.0, 100.0, 1_000.0] {
            let harness = StageHarness()
            let frames = 60_000
            let input: [Float] = sine(count: frames, cyclesPerFrame: frequency / 48_000, amplitude: 0.05)
            var output: [Float] = []
            var done = 0
            var change = 0
            while done < frames {
                if done < 40_000 {
                    harness.set(patterns[change % patterns.count], preamp: change % 2 == 0 ? 0 : -6)
                    change += 1
                }
                let end: Int = min(done + 311, frames)
                let part: [Float] = Array(input[done..<end])
                output += harness.run(part, part, chunk: 97).left
                done = end
            }
            var peak = 0.0
            var worst = 0.0
            for i in 1..<frames {
                peak = max(peak, Double(abs(output[i])))
                worst = max(worst, abs(Double(output[i]) - Double(output[i - 1])))
            }
            let slope: Double = 2 * Double.pi * frequency / 48_000 * peak
            let fade: Double = 2 * peak / 960
            XCTAssertLessThan(worst, 1.1 * (slope + fade), "\(frequency) Hz")
        }
    }

    /// Slider bursts with no callback in between (a stopped engine), then during a fade: the last value wins
    /// without any further call from the main thread.
    func testTheLastUpdateWinsUnderBursts() {
        let input: [Float] = scaled(noise(count: 48_000, seed: 6), by: 0.05)
        let final: [Float] = bandGains([4: 3, 5: -7, 7: 9])
        let harness = StageHarness()
        for k in 0..<100 { harness.set(bandGains([k % 10: 12])) }
        harness.set(bandGains([5: 6]))
        let head: [Float] = Array(input[0..<1_200])
        var output: [Float] = harness.run(head, head, chunk: 64).left
        for k in 0..<40 {
            harness.set(k == 39 ? final : bandGains([k % 10: -12]), preamp: k == 39 ? -3 : 0)
            let start: Int = 1_200 + k * 16
            let part: [Float] = Array(input[start..<(start + 16)])
            output += harness.run(part, part).left
        }
        let rest: [Float] = Array(input[output.count...])
        output += harness.run(rest, rest).left

        let expected: [Float] = StageHarness(gains: final, preamp: -3).run(input, input).left
        XCTAssertEqual(output.count, expected.count)
        for i in (input.count - 2_000)..<input.count {
            XCTAssertEqual(output[i], expected[i], accuracy: 1e-5)
        }
    }

    func testABurstThatEndsFlatEndsBitIdentical() {
        let input: [Float] = scaled(noise(count: 10_000, seed: 7), by: 0.25)
        let harness = StageHarness(gains: bandGains([1: 8]))
        _ = harness.run(input, input)
        harness.set(bandGains([1: 9]))
        _ = harness.run(Array(input[0..<100]), Array(input[0..<100]))  // a fade is running now
        for k in 0..<20 { harness.set(bandGains([2: Float(k)])) }
        harness.set([])
        let output = harness.run(input, input)
        // The rest of the running fade, the fade to flat, the limiter's way out.
        let settled: Int = 860 + 960
        XCTAssertEqual(
            bitDifferences(Array(output.left[settled...]), Array(input[settled...])).count, 0)
        XCTAssertFalse(harness.stage.isInPath)
    }

    func testTheResultDoesNotDependOnTheBlockSize() {
        let left: [Float] = noise(count: 16_000, seed: 9)
        let right: [Float] = noise(count: 16_000, seed: 10)
        var reference: (left: [Float], right: [Float])?
        for chunk in [4_096, 1, 7, 128, 960] {
            let harness = StageHarness()
            var outLeft: [Float] = []
            var outRight: [Float] = []
            // Changes at fixed frames: from flat, during that fade, after it, then off.
            let stretches: [(end: Int, gains: [Float])] = [
                (1_000, []), (1_500, bandGains([0: 12, 5: 6])), (4_000, bandGains([3: -12, 9: 12])),
                (9_000, bandGains([6: 5])), (16_000, []),
            ]
            var done = 0
            for stretch in stretches {
                harness.set(stretch.gains)
                let range: Range<Int> = done..<stretch.end
                let part = harness.run(Array(left[range]), Array(right[range]), chunk: chunk)
                outLeft += part.left
                outRight += part.right
                done = stretch.end
            }
            if let reference {
                XCTAssertEqual(bitDifferences(outLeft, reference.left).count, 0, "blocks of \(chunk)")
                XCTAssertEqual(bitDifferences(outRight, reference.right).count, 0, "blocks of \(chunk)")
            } else {
                reference = (left: outLeft, right: outRight)
            }
        }
    }

    // MARK: Filter state

    func testNonFiniteSamplesCountAsSilence() {
        let gains: [Float] = [6, 5, 3, 1, 0, 0, 2, 3, 4, 4]
        var bad: [Float] = scaled(noise(count: 6_000, seed: 11), by: 0.2)
        var clean: [Float] = bad
        let values: [Float] = [.nan, .infinity, -.infinity, .signalingNaN]
        for (index, value) in values.enumerated() {
            bad[1_000 + index * 7] = value
            clean[1_000 + index * 7] = 0
        }
        let output = StageHarness(gains: gains).run(bad, bad)
        let expected = StageHarness(gains: gains).run(clean, clean)
        XCTAssertEqual(bitDifferences(output.left, expected.left).count, 0)
        XCTAssertEqual(bitDifferences(output.right, expected.right).count, 0)
        XCTAssertTrue(output.left.allSatisfy { (y: Float) -> Bool in y.isFinite })
    }

    /// In silence the state decays to exactly zero instead of lingering as ever smaller (denormal) numbers.
    func testTheStateDecaysToExactSilence() {
        let exchange = EqualizerExchange()
        let table = EqualizerTable(gains: [Float](repeating: 12, count: 10), preamp: 0, sampleRate: 8_000)
        var equalizer = Equalizer(exchange: exchange, initial: table, sampleRate: 8_000)
        defer { equalizer.destroy() }
        var left: [Float] = noise(count: 2_000, seed: 12)
        var right: [Float] = noise(count: 2_000, seed: 13)
        var atRest: [Bool] = []
        for _ in 0..<2 {
            let count: Int = left.count
            left.withUnsafeMutableBufferPointer { (lb: inout UnsafeMutableBufferPointer<Float>) in
                right.withUnsafeMutableBufferPointer { (rb: inout UnsafeMutableBufferPointer<Float>) in
                    guard let lp = lb.baseAddress, let rp = rb.baseAddress else { return }
                    let handled = equalizer.process(left: lp, right: rp, frameCount: count)
                    XCTAssertEqual(handled.frames, count)
                }
            }
            atRest.append(equalizer.isAtRest)
            left = [Float](repeating: 0, count: 32_000)  // then 4 s of silence
            right = left
        }
        XCTAssertEqual(atRest, [false, true])
        withExtendedLifetime(exchange) {}
    }

    // MARK: Exchange

    /// Two real threads: no table is ever half-written, values only move forward, the last one arrives.
    func testTheExchangeNeverTearsAndDeliversTheLastTable() {
        let exchange = EqualizerExchange()
        let last = 20_000
        let group = DispatchGroup()
        DispatchQueue.global().async(group: group) {
            for k in 1...last {
                exchange.publish(EqualizerTable(values: [Double](repeating: Double(k), count: EqualizerTable.stride)))
            }
        }
        let count: Int = EqualizerTable.stride
        let copy = UnsafeMutablePointer<Double>.allocate(capacity: count)
        copy.initialize(repeating: 0, count: count)
        defer { copy.deallocate() }
        var previous = 0.0
        var torn = 0
        var backwards = 0
        let deadline = Date().addingTimeInterval(60)
        while previous < Double(last) && Date() < deadline {
            guard exchange.take(into: copy) else { continue }
            let value: Double = copy[0]
            for index in 1..<count where copy[index] != value { torn += 1 }
            if value <= previous { backwards += 1 }
            previous = value
        }
        group.wait()
        XCTAssertEqual(previous, Double(last), "the last table arrives")
        XCTAssertEqual(torn, 0)
        XCTAssertEqual(backwards, 0)
        XCTAssertFalse(exchange.take(into: copy), "taken once")
    }

    func testDiscardPendingDropsTheTableAndTheNextOneStillArrives() {
        let exchange = EqualizerExchange()
        let count: Int = EqualizerTable.stride
        let copy = UnsafeMutablePointer<Double>.allocate(capacity: count)
        copy.initialize(repeating: 0, count: count)
        defer { copy.deallocate() }
        exchange.publish(EqualizerTable(values: [Double](repeating: 1, count: count)))
        exchange.discardPending()
        XCTAssertFalse(exchange.take(into: copy))
        exchange.publish(EqualizerTable(values: [Double](repeating: 2, count: count)))
        XCTAssertTrue(exchange.take(into: copy))
        XCTAssertEqual(copy[0], 2)
        XCTAssertEqual(copy[count - 1], 2)
    }
}
