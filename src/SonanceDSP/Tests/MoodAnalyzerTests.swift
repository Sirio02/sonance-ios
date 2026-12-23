import Foundation
import SonanceCore
import SonanceDSP
import XCTest

// Mood measurement (slice 7.5) on synthetic signals. The expected numbers were checked with a Python version of the
// same method. A low sample rate: these tests run unoptimised.
final class MoodAnalyzerTests: XCTestCase {
    private let rate: Double = 11_025

    /// Deterministic noise in [-amplitude, amplitude).
    private func noise(count: Int, seed: UInt64, amplitude: Float) -> [Float] {
        var state: UInt64 = seed
        var result = [Float](repeating: 0, count: count)
        for i in 0..<count {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let bits = UInt32(truncatingIfNeeded: state >> 40)
            result[i] = amplitude * (Float(bits & 0xFF_FFFF) / 8_388_608.0 - 1.0)
        }
        return result
    }

    private func sine(_ frequency: Double, amplitude: Double, seconds: Double, rate: Double) -> [Float] {
        let step: Double = 2 * Double.pi * frequency / rate
        return (0..<Int(seconds * rate)).map { (k: Int) -> Float in Float(amplitude * sin(step * Double(k))) }
    }

    /// Short bursts of noise, `perMinute` of them, their loudness going round `levels`, over very quiet noise.
    private func pulses(_ perMinute: Double, levels: [Float] = [0.6], seconds: Double = 20, rate: Double) -> [Float] {
        var result: [Float] = noise(count: Int(seconds * rate), seed: 1, amplitude: 0.001)
        let burst: [Float] = noise(count: Int(0.08 * rate), seed: 9, amplitude: 1)
        var index = 0
        while true {
            let start: Int = Int((Double(index) * 60 / perMinute * rate).rounded())
            if start >= result.count { return result }
            let level: Float = levels[index % levels.count]
            for k in 0..<min(burst.count, result.count - start) {
                result[start + k] += level * burst[k] * Float(exp(-Double(k) / rate / 0.015))
            }
            index += 1
        }
    }

    private func features(_ samples: [Float], rate: Double? = nil) throws -> MoodFeatures {
        return try XCTUnwrap(MoodAnalyzer.analyze(samples, sampleRate: rate ?? self.rate))
    }

    // MARK: Tempo

    func testEqualPulsesReadAtTheirOwnTempo() throws {
        // 174 too: with nothing between the beats weaker than them, there is no half tempo.
        for bpm: Double in [60, 75, 90, 120, 140, 174] {
            let found: MoodFeatures = try features(pulses(bpm, rate: rate))
            XCTAssertEqual(try XCTUnwrap(found.tempo, "no tempo at \(bpm)"), bpm, accuracy: 1, "at \(bpm)")
            XCTAssertGreaterThan(found.beatStrength, 0.6)
        }
    }

    func testWeakerPulsesBetweenTheBeatsDoNotDoubleTheTempo() throws {
        for bpm: Double in [70, 120] {
            let found: MoodFeatures = try features(pulses(2 * bpm, levels: [0.6, 0.15], rate: rate))
            XCTAssertEqual(try XCTUnwrap(found.tempo), bpm, accuracy: 1)
        }
    }

    func testTheTempoDoesNotDependOnTheLevel() throws {
        let quiet: [Float] = pulses(100, rate: rate).map { (sample: Float) -> Float in 0.1 * sample }
        let found: MoodFeatures = try features(quiet)
        XCTAssertEqual(try XCTUnwrap(found.tempo), 100, accuracy: 1)
    }

    func testPulsesAtARandomDistanceHaveNoTempo() throws {
        var samples: [Float] = noise(count: Int(20 * rate), seed: 2, amplitude: 0.001)
        let gaps: [Float] = noise(count: 200, seed: 21, amplitude: 0.35)
        let burst: [Float] = noise(count: Int(0.08 * rate), seed: 9, amplitude: 0.6)
        var time: Double = 0
        for gap: Float in gaps {
            let start = Int(time * rate)
            if start + burst.count >= samples.count { break }
            for k in burst.indices { samples[start + k] += burst[k] * Float(exp(-Double(k) / rate / 0.015)) }
            time += 0.45 + Double(gap)
        }
        XCTAssertNil(try features(samples).tempo)
    }

    func testNoiseAndHeldTonesHaveNoTempo() throws {
        for seed: UInt64 in [3, 4] {
            let found: MoodFeatures = try features(noise(count: Int(20 * rate), seed: seed, amplitude: 0.2))
            XCTAssertNil(found.tempo)
        }
        let tone: MoodFeatures = try features(sine(1_000, amplitude: 0.5, seconds: 20, rate: rate))
        XCTAssertNil(tone.tempo)
        XCTAssertEqual(tone.beatStrength, 0)
    }

    func testAFewSecondsAreTooShortForATempoOnly() throws {
        let found: MoodFeatures = try features(pulses(120, seconds: 5, rate: rate))
        XCTAssertNil(found.tempo)
        XCTAssertEqual(found.energyDB, -26.3, accuracy: 0.5)
    }

    // MARK: Brightness and level

    func testTheBrightnessOfASineIsItsFrequencyAtAnyRate() throws {
        XCTAssertEqual(try features(sine(1_000, amplitude: 0.5, seconds: 2, rate: 44_100), rate: 44_100).brightnessHz,
                       1_000, accuracy: 15)
        XCTAssertEqual(try features(sine(1_000, amplitude: 0.5, seconds: 2, rate: 96_000), rate: 96_000).brightnessHz,
                       1_000, accuracy: 15)
        XCTAssertEqual(try features(sine(3_000, amplitude: 0.5, seconds: 3, rate: rate)).brightnessHz,
                       3_000, accuracy: 15)
        // White noise: the middle of 60 Hz - 11 kHz.
        let white: MoodFeatures = try features(noise(count: 88_200, seed: 5, amplitude: 0.2), rate: 44_100)
        XCTAssertEqual(white.brightnessHz, 5_530, accuracy: 100)
    }

    func testTheLevelOfASineAndItsRange() throws {
        // 0.5 is -6.02 dB at the peak, 3.01 less as a mean.
        let steady: MoodFeatures = try features(sine(1_000, amplitude: 0.5, seconds: 4, rate: rate))
        XCTAssertEqual(steady.energyDB, -9.03, accuracy: 0.05)
        XCTAssertEqual(steady.energyRangeDB, 0, accuracy: 0.05)
        // Half of the time 20 dB lower.
        let moving: [Float] = sine(1_000, amplitude: 0.5, seconds: 4, rate: rate)
            + sine(1_000, amplitude: 0.05, seconds: 4, rate: rate)
        XCTAssertEqual(try features(moving).energyRangeDB, 20, accuracy: 0.1)
    }

    func testSilentMomentsDoNotLowerTheLevel() throws {
        let samples: [Float] = sine(1_000, amplitude: 0.5, seconds: 4, rate: rate)
            + [Float](repeating: 0, count: Int(4 * rate))
        XCTAssertEqual(try features(samples).energyDB, -9.03, accuracy: 0.3)
    }

    // MARK: Nothing to measure

    func testSilenceShortInputAndBadRatesGiveNothing() {
        XCTAssertNil(MoodAnalyzer.analyze([Float](repeating: 0, count: 50_000), sampleRate: rate))
        XCTAssertNil(MoodAnalyzer.analyze([], sampleRate: rate))
        XCTAssertNil(MoodAnalyzer.analyze([0.5], sampleRate: rate))
        XCTAssertNil(MoodAnalyzer.analyze(noise(count: 2_000, seed: 6, amplitude: 0.2), sampleRate: rate), "0.18 s")
        let second: [Float] = noise(count: 11_025, seed: 7, amplitude: 0.2)
        for bad: Double in [0, -44_100, 100, Double.nan, Double.infinity] {
            XCTAssertNil(MoodAnalyzer.analyze(second, sampleRate: bad))
        }
        // A constant is not a sound.
        XCTAssertNil(MoodAnalyzer.analyze([Float](repeating: 0.25, count: 50_000), sampleRate: rate))
    }

    func testSamplesThatAreNotNumbersCountAsZero() throws {
        var samples: [Float] = pulses(120, rate: rate)
        let bads: [Float] = [Float.nan, Float.infinity, -Float.infinity, 1e30]
        for (offset, bad) in bads.enumerated() {
            for i in stride(from: 1_000 + offset, to: samples.count, by: 9_973) { samples[i] = bad }
        }
        let found: MoodFeatures = try features(samples)
        XCTAssertTrue(found.isUsable)
        XCTAssertEqual(try XCTUnwrap(found.tempo), 120, accuracy: 1)
        XCTAssertNil(MoodAnalyzer.analyze([Float](repeating: .nan, count: 50_000), sampleRate: rate))
    }

    func testACancelledTaskGivesNothing() async {
        let samples: [Float] = noise(count: 50_000, seed: 8, amplitude: 0.2)
        let rate: Double = self.rate
        let task: Task<MoodFeatures?, Never> = Task {
            while !Task.isCancelled { await Task.yield() }
            return MoodAnalyzer.analyze(samples, sampleRate: rate)
        }
        task.cancel()
        let found: MoodFeatures? = await task.value
        XCTAssertNil(found)
    }
}
