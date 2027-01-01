import Foundation
import SonanceDSP
import XCTest

// The loudness meter of even volume (ADR 0050 #5) against ITU-R BS.1770-4 and the test signals of EBU Tech 3341.
//
// The expected level of a sine: amplitude A has the mean square A^2 / 2, that is 20 log10(A) - 3.01 dB. At 997 Hz the
// K weighting adds 0.691 dB, which the standard's offset of -0.691 takes away. So a 0 dBFS sine reads -3.01 LUFS in one
// channel; two channels add their powers (+3.01 dB), which gives 0.00 LUFS.

/// `10 log10(1/2)`.
private let halfPower: Double = -3.010_299_956_639_812

/// A stretch of a sine; `level` in dBFS of the peak, `nil` = digital silence.
private struct Stretch {
    let seconds: Double
    let level: Double?
}

private func feed(_ meter: inout LoudnessMeter, _ left: [Float], _ right: [Float], chunk: Int = 4_096) {
    left.withUnsafeBufferPointer { (l: UnsafeBufferPointer<Float>) in
        right.withUnsafeBufferPointer { (r: UnsafeBufferPointer<Float>) in
            guard let lp = l.baseAddress, let rp = r.baseAddress else { return }
            var done = 0
            while done < l.count {
                let n: Int = min(chunk, l.count - done)
                meter.add(left: lp + done, right: rp + done, count: n)
                done += n
            }
        }
    }
}

/// The same sine in every channel, second by second so that long signals need little memory.
private func metered(
    _ stretches: [Stretch], rate: Double = 48_000, channels: Int = 2, frequency: Double = 1_000
) -> LoudnessMeter {
    var meter = LoudnessMeter(sampleRate: rate, channels: channels)
    let step: Double = 2 * Double.pi * frequency / rate
    var frame = 0
    for stretch in stretches {
        let amplitude: Double = stretch.level.map { (level: Double) -> Double in pow(10, level / 20) } ?? 0
        var left = Int((stretch.seconds * rate).rounded())
        while left > 0 {
            let n: Int = min(left, 48_000)
            var samples = [Float](repeating: 0, count: n)
            if amplitude > 0 {
                for i in 0..<n { samples[i] = Float(amplitude * sin(step * Double(frame + i))) }
            }
            feed(&meter, samples, samples)
            frame += n
            left -= n
        }
    }
    return meter
}

/// Gain in dB at `frequency` of the two filters in BS.1770-4, tables 1 and 2 (48 kHz), written out again.
private func standardWeighting(at frequency: Double) -> Double {
    func power(_ c0: Double, _ c1: Double, _ c2: Double) -> Double {
        let omega: Double = 2 * Double.pi * frequency / 48_000
        let real: Double = c0 + c1 * cos(omega) + c2 * cos(2 * omega)
        let imaginary: Double = c1 * sin(omega) + c2 * sin(2 * omega)
        return real * real + imaginary * imaginary
    }
    let shelf: Double = power(1.535_124_859_586_97, -2.691_696_189_406_38, 1.198_392_810_852_85)
        / power(1, -1.690_659_293_182_41, 0.732_480_774_215_85)
    let pass: Double = power(1, -2, 1) / power(1, -1.990_047_454_833_98, 0.990_072_250_366_21)
    return 10 * log10(shelf * pass)
}

final class LoudnessMeterTests: XCTestCase {
    // MARK: Level and weighting

    func testAFullScaleSineReadsMinusThreeInMonoAndZeroInStereo() throws {
        let mono: LoudnessMeter = metered([Stretch(seconds: 3, level: 0)], channels: 1, frequency: 997)
        XCTAssertEqual(try XCTUnwrap(mono.integratedLUFS()), halfPower, accuracy: 0.005)
        let stereo: LoudnessMeter = metered([Stretch(seconds: 3, level: 0)], channels: 2, frequency: 997)
        XCTAssertEqual(try XCTUnwrap(stereo.integratedLUFS()), 0, accuracy: 0.005)
        XCTAssertEqual(stereo.peak, 1, accuracy: 1e-3)
    }

    func testTheWeightingIsTheStandardsOverTheWholeRange() throws {
        for frequency in [40.0, 100, 400, 2_000, 5_000, 12_000] {
            let expected: Double = -20 + standardWeighting(at: frequency) - 0.691  // stereo: + 3.01 - 3.01
            let meter: LoudnessMeter = metered([Stretch(seconds: 2, level: -20)], frequency: frequency)
            XCTAssertEqual(try XCTUnwrap(meter.integratedLUFS()), expected, accuracy: 0.05, "\(frequency) Hz")
        }
    }

    func testTheSampleRateHardlyChangesTheResult() throws {
        // 48 kHz is the standard's own rate. The bilinear transform bends the shelf a little at the others.
        let cases: [(rate: Double, tolerance: Double)] = [
            (44_100, 0.01), (88_200, 0.01), (96_000, 0.01), (192_000, 0.01), (32_000, 0.02), (22_050, 0.05),
        ]
        for frequency in [60.0, 997, 6_000] {
            let reference: LoudnessMeter = metered([Stretch(seconds: 2, level: -14)], frequency: frequency)
            let expected: Double = try XCTUnwrap(reference.integratedLUFS())
            for (rate, tolerance) in cases {
                let meter: LoudnessMeter = metered(
                    [Stretch(seconds: 2, level: -14)], rate: rate, frequency: frequency)
                XCTAssertEqual(
                    try XCTUnwrap(meter.integratedLUFS()), expected, accuracy: tolerance, "\(rate), \(frequency) Hz")
            }
        }
    }

    func testTheTwoChannelsAddTheirPowers() throws {
        let tone: [Float] = sine(count: 96_000, cyclesPerFrame: 997 / 48_000, amplitude: 0.5)
        let silence = [Float](repeating: 0, count: 96_000)
        var leftOnly = LoudnessMeter(sampleRate: 48_000, channels: 2)
        feed(&leftOnly, tone, silence)
        var rightOnly = LoudnessMeter(sampleRate: 48_000, channels: 2)
        feed(&rightOnly, silence, tone)
        var mono = LoudnessMeter(sampleRate: 48_000, channels: 1)
        feed(&mono, tone, tone)
        let expected: Double = 20 * log10(0.5) + halfPower
        XCTAssertEqual(try XCTUnwrap(leftOnly.integratedLUFS()), expected, accuracy: 0.005)
        XCTAssertEqual(leftOnly.integratedLUFS(), rightOnly.integratedLUFS())
        XCTAssertEqual(leftOnly.integratedLUFS(), mono.integratedLUFS(), "mono is one channel, not two")
        XCTAssertEqual(rightOnly.peak, 0.5, accuracy: 1e-3)
    }

    // MARK: Gates

    /// EBU Tech 3341, minimum requirements 1, 3, 4 and 5: stereo 1 kHz sines, each must read -23.0 +- 0.1 LUFS.
    func testTheEBUSignalsReadMinusTwentyThree() throws {
        let signals: [(name: String, stretches: [Stretch])] = [
            ("1", [Stretch(seconds: 20, level: -23)]),
            ("3", [
                Stretch(seconds: 10, level: -36), Stretch(seconds: 60, level: -23), Stretch(seconds: 10, level: -36),
            ]),
            ("4", [
                Stretch(seconds: 10, level: -72), Stretch(seconds: 10, level: -36), Stretch(seconds: 60, level: -23),
                Stretch(seconds: 10, level: -36), Stretch(seconds: 10, level: -72),
            ]),
            ("5", [
                Stretch(seconds: 20, level: -26), Stretch(seconds: 20.1, level: -20), Stretch(seconds: 20, level: -26),
            ]),
        ]
        for signal in signals {
            let loudness: Double = try XCTUnwrap(metered(signal.stretches).integratedLUFS())
            XCTAssertEqual(loudness, -23, accuracy: 0.1, "signal \(signal.name)")
        }
    }

    /// 10 s at -20 and 10 s quieter. 197 blocks: 97 loud, 3 across the step (with 3, 2 and 1 loud quarters), 97 quiet.
    func testTheRelativeGateLeavesOutAQuietPartOnlyWhenItIsFarBelow() throws {
        // 20 LU below: the gate is near -33, the quiet blocks are out. The loud ones and the 3 across it are left.
        let far: LoudnessMeter = metered(
            [Stretch(seconds: 10, level: -20), Stretch(seconds: 10, level: -40)], frequency: 997)
        let across: Double = 1.5 + 1.5 * 0.01  // loud and quiet quarters of the 3 blocks, in loud blocks
        let farExpected: Double = -20 + 10 * log10((97 + across) / 100)
        XCTAssertEqual(farExpected, -20.065, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(far.integratedLUFS()), farExpected, accuracy: 0.01)

        // 6 LU below: everything counts, the mean of the two powers.
        let near: LoudnessMeter = metered(
            [Stretch(seconds: 10, level: -20), Stretch(seconds: 10, level: -26)], frequency: 997)
        let nearExpected: Double = -20 + 10 * log10((1 + pow(10, -0.6)) / 2)
        XCTAssertEqual(try XCTUnwrap(near.integratedLUFS()), nearExpected, accuracy: 0.01)
    }

    func testSilenceAroundAndAfterTheMusicDoesNotCount() throws {
        let meter: LoudnessMeter = metered(
            [
                Stretch(seconds: 5, level: nil), Stretch(seconds: 30, level: -14), Stretch(seconds: 10, level: nil),
            ], frequency: 997)
        // Only the 6 blocks across the two edges pull it down: 297 whole ones and 6 with 3 in all.
        let expected: Double = -14 + 10 * log10(300.0 / 303.0)
        XCTAssertEqual(try XCTUnwrap(meter.integratedLUFS()), expected, accuracy: 0.01)
    }

    // MARK: No loudness

    func testSilenceHasNoLoudness() {
        let digital: LoudnessMeter = metered([Stretch(seconds: 5, level: nil)])
        XCTAssertNil(digital.integratedLUFS())
        XCTAssertEqual(digital.peak, 0)
        let faint: LoudnessMeter = metered([Stretch(seconds: 5, level: -75)])
        XCTAssertNil(faint.integratedLUFS(), "below the gate at -70 LUFS")
        XCTAssertGreaterThan(faint.peak, 0)
        XCTAssertNil(LoudnessMeter(sampleRate: 48_000, channels: 2).integratedLUFS(), "nothing added")
    }

    func testShorterThanABlockHasAPeakButNoLoudness() {
        for rate in [44_100.0, 48_000.0] {
            let block = Int(0.4 * rate)
            let tone: [Float] = sine(count: block, cyclesPerFrame: 997 / rate, amplitude: 0.5)
            var meter = LoudnessMeter(sampleRate: rate, channels: 2)
            let most: [Float] = Array(tone.dropLast())
            feed(&meter, most, most)
            XCTAssertNil(meter.integratedLUFS())
            XCTAssertEqual(meter.peak, 0.5, accuracy: 1e-3)
            feed(&meter, [tone[block - 1]], [tone[block - 1]])
            XCTAssertNotNil(meter.integratedLUFS(), "one whole block at \(rate)")
        }
    }

    func testARateItCannotUseGivesOnlyThePeak() {
        let rates: [Double] = [0, -1, 1_000, Double.nan, Double.infinity]
        for rate in rates {
            var meter = LoudnessMeter(sampleRate: rate, channels: 1)
            let level = [Float](repeating: -0.5, count: 48_000)
            feed(&meter, level, level)
            XCTAssertNil(meter.integratedLUFS())
            XCTAssertEqual(meter.peak, 0.5)
        }
    }

    // MARK: Robustness

    func testThePieceLengthDoesNotMatter() throws {
        let left: [Float] = noise(count: 60_000, seed: 1)
        let right: [Float] = noise(count: 60_000, seed: 2)
        var whole = LoudnessMeter(sampleRate: 44_100, channels: 2)
        feed(&whole, left, right, chunk: 60_000)
        let expected: Double = try XCTUnwrap(whole.integratedLUFS())
        for chunk in [1, 441, 4_410, 7_919] {
            var meter = LoudnessMeter(sampleRate: 44_100, channels: 2)
            feed(&meter, left, right, chunk: chunk)
            XCTAssertEqual(try XCTUnwrap(meter.integratedLUFS()), expected, accuracy: 1e-9, "\(chunk)")
            XCTAssertEqual(meter.peak, whole.peak)
        }
    }

    func testABrokenSampleCountsAsZero() throws {
        var samples: [Float] = sine(count: 96_000, cyclesPerFrame: 997 / 48_000, amplitude: 0.5)
        samples[1_000] = .nan
        samples[2_000] = .infinity
        samples[3_000] = -Float.infinity
        var meter = LoudnessMeter(sampleRate: 48_000, channels: 2)
        feed(&meter, samples, samples)
        XCTAssertEqual(try XCTUnwrap(meter.integratedLUFS()), 20 * log10(0.5), accuracy: 0.02)
        XCTAssertEqual(meter.peak, 0.5, accuracy: 1e-3)
    }
}
