import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import SonanceDSP
import XCTest

// S0.2 CI half: the engine rendered offline (manual rendering mode), deterministic, with synthetic
// fixtures generated at test time. What each test proves is listed in docs/design/platter-dsp.md,
// section 12.

@MainActor
final class PlaybackEngineTests: XCTestCase {
    private func makeEngine(
        rate: Double, _ edit: (inout PlaybackEngine.Configuration) -> Void = { _ in }
    ) throws -> PlaybackEngine {
        var configuration = PlaybackEngine.Configuration(
            outputSampleRate: rate, manualRendering: true, maximumFrameCount: 4_096, synchronousFeeding: true,
            managesAudioSession: false)
        edit(&configuration)
        return try PlaybackEngine(configuration: configuration)
    }

    // MARK: Transparent path

    func testFlatEQAtRateOneIsBitExactAgainstAVAudioFile() throws {
        let directory = try FixtureDirectory()
        let url = directory.file("stereo.caf")
        let frames = 96_000 + 123
        try Fixtures.writePCM(
            [Fixtures.noise(count: frames, seed: 1), Fixtures.noise(count: frames, seed: 2)],
            sampleRate: 48_000, to: url)
        let reference = try Fixtures.decode(url)
        XCTAssertEqual(reference[0].count, frames)

        let engine = try makeEngine(rate: 48_000)
        try engine.load([url], playing: true)
        try engine.start()
        let output = try engine.renderOffline(frameCount: frames + 4_000)

        XCTAssertTrue(engine.isEQBypassed, "flat EQ = real bypass")
        assertBitExact(output[0][0..<frames], reference[0][...], "left")
        assertBitExact(output[1][0..<frames], reference[1][...], "right")
        XCTAssertTrue(output[0][frames...].allSatisfy { $0 == 0 }, "after the last track: silence")
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
        XCTAssertGreaterThan(engine.statistics.callbacks, 0)
        XCTAssertEqual(engine.decodeFailures, 0)
    }

    func testMonoIntegerWAVIsBitExactOnBothChannels() throws {
        let directory = try FixtureDirectory()
        let url = directory.file("mono.wav")
        let frames = 44_100 + 77
        try Fixtures.writePCM([Fixtures.noise(count: frames, seed: 3)], sampleRate: 44_100, to: url, bitDepth: 16)
        let reference = try Fixtures.decode(url)

        let engine = try makeEngine(rate: 44_100)
        try engine.load([url], playing: true)
        try engine.start()
        let output = try engine.renderOffline(frameCount: reference[0].count)
        assertBitExact(output[0][...], reference[0][...], "left = mono")
        assertBitExact(output[1][...], reference[0][...], "right = mono")
    }

    func testSeekLandsBitExactAfterTheDeclick() throws {
        let directory = try FixtureDirectory()
        let url = directory.file("seek.caf")
        let frames = 48_000 * 6
        try Fixtures.writePCM([Fixtures.noise(count: frames, seed: 4)], sampleRate: 48_000, to: url)
        let reference = try Fixtures.decode(url)[0]

        let engine = try makeEngine(rate: 48_000)
        try engine.load([url], playing: true)
        try engine.start()
        _ = try engine.renderOffline(frameCount: 24_000)
        engine.seek(toSeconds: 4)
        let output = try engine.renderOffline(frameCount: 8_000)[0]
        // Fade out (144 frames), the silent switch frame (= frame 192_000 at gain 0), fade in.
        let fade = 144
        XCTAssertEqual(output[fade], 0)
        assertBitExact(output[(fade + 150)...], reference[(192_000 + 150)..<(192_000 + 8_000 - fade)], "after the seek")
    }

    // MARK: Gapless

    func testGaplessLosslessQueueIsAnExactConcatenation() throws {
        let directory = try FixtureDirectory()
        let lengths = [62_401, 33_617, 100_003]
        var urls: [URL] = []
        var expected: [[Float]] = [[], []]
        for (index, length) in lengths.enumerated() {
            let url = directory.file("track\(index).caf")
            let channels = [
                Fixtures.noise(count: length, seed: UInt64(10 + index)),
                Fixtures.noise(count: length, seed: UInt64(20 + index)),
            ]
            try Fixtures.writePCM(channels, sampleRate: 48_000, to: url)
            let decoded = try Fixtures.decode(url)
            expected[0] += decoded[0]
            expected[1] += decoded[1]
            urls.append(url)
        }
        let total = expected[0].count

        let engine = try makeEngine(rate: 48_000)
        try engine.load(urls, repeatAll: true, playing: true)
        try engine.start()
        // The whole queue, then 20_000 frames of the repeat.
        let output = try engine.renderOffline(frameCount: total + 20_000)
        assertBitExact(output[0][0..<total], expected[0][...], "left: 0 gap, 0 overlap")
        assertBitExact(output[1][0..<total], expected[1][...], "right: 0 gap, 0 overlap")
        assertBitExact(output[0][total...], expected[0][0..<20_000], "repeat wraps gaplessly")
        XCTAssertEqual(engine.currentIndex, 0)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    func testGaplessAACMatchesAVAudioFileDecodeOfEachFile() throws {
        let directory = try FixtureDirectory()
        let lengths = [66_150, 52_919]
        var urls: [URL] = []
        var expected: [[Float]] = [[], []]
        for (index, length) in lengths.enumerated() {
            let url = directory.file("track\(index).m4a")
            let left = Fixtures.chord(rate: 44_100, count: length, seed: Double(index))
            let right = Fixtures.chord(rate: 44_100, count: length, seed: Double(index) + 0.5)
            try Fixtures.writeAAC([left, right], sampleRate: 44_100, to: url)
            let decoded = try Fixtures.decode(url)
            // Premise of ADR 0016: AVAudioFile trims the encoder delay and the padding.
            XCTAssertEqual(decoded[0].count, length, "AAC track \(index) keeps its exact length")
            expected[0] += decoded[0]
            expected[1] += decoded[1]
            urls.append(url)
        }
        let total = expected[0].count

        let engine = try makeEngine(rate: 44_100)
        try engine.load(urls, playing: true)
        try engine.start()
        let output = try engine.renderOffline(frameCount: total + 2_000)
        assertBitExact(output[0][0..<total], expected[0][...], "left: AAC gapless")
        assertBitExact(output[1][0..<total], expected[1][...], "right: AAC gapless")
        XCTAssertTrue(output[0][total...].allSatisfy { $0 == 0 })
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    /// 44.1 -> 48 kHz and 48 -> 44.1 kHz between consecutive tracks, engine at 48 kHz: a tone whose
    /// phase runs on across the boundary comes out as one unbroken tone.
    func testSampleRateChangeBetweenTracksHasNoClick() throws {
        let f = 1_000.0
        let amplitude = 0.5
        let output = 48_000.0
        for rates in [(44_100.0, 48_000.0), (48_000.0, 44_100.0)] {
            let directory = try FixtureDirectory()
            let first = directory.file("first.caf")
            let second = directory.file("second.caf")
            try Fixtures.writePCM(
                [Fixtures.tone(frequency: f, rate: rates.0, count: Int(rates.0 / 2), amplitude: amplitude)],
                sampleRate: rates.0, to: first)
            try Fixtures.writePCM(
                [Fixtures.tone(frequency: f, rate: rates.1, count: Int(rates.1 / 2), start: 0.5, amplitude: amplitude)],
                sampleRate: rates.1, to: second)

            let engine = try makeEngine(rate: output)
            try engine.load([first, second], playing: true)
            try engine.start()
            let frames = Int(0.95 * output)
            let y = try engine.renderOffline(frameCount: frames)[0]

            // platter-dsp no-click bound at rate 1, gain 1: |dy| <= L |dx| per side (x 1.002 for the
            // alignment drift of a 48 kHz track).
            let bound = 1.002 * max(
                4 * amplitude * sin(Double.pi * f / rates.0) * rates.0 / output,
                4 * amplitude * sin(Double.pi * f / rates.1) * rates.1 / output) + 1e-5
            var worstStep = 0.0
            var worstError = 0.0
            for n in 0..<frames {
                let ideal = amplitude * sin(2 * Double.pi * f * Double(n) / output)
                worstError = max(worstError, abs(Double(y[n]) - ideal))
                if n > 0 { worstStep = max(worstStep, abs(Double(y[n]) - Double(y[n - 1]))) }
            }
            XCTAssertLessThanOrEqual(worstStep, bound, "rates \(rates)")
            // On time across the boundary (no gap, no overlap): Catmull-Rom error only.
            XCTAssertLessThan(worstError, 2e-3, "rates \(rates)")
            XCTAssertEqual(engine.currentIndex, 1)
            XCTAssertEqual(engine.statistics.starvedFrames, 0)
        }
    }

    // MARK: Soak (offline): no window misses over several minutes

    func testLongOfflineRenderHasNoStarvedFrames() throws {
        let directory = try FixtureDirectory()
        let rate = 48_000.0
        let length = Int(20 * rate)
        var urls: [URL] = []
        var expected: [[Float]] = [[], []]
        for index in 0..<3 {
            let url = directory.file("long\(index).caf")
            let channels = [
                Fixtures.noise(count: length + index * 1_001, seed: UInt64(30 + index), amplitude: 0.25),
                Fixtures.noise(count: length + index * 1_001, seed: UInt64(40 + index), amplitude: 0.25),
            ]
            try Fixtures.writePCM(channels, sampleRate: rate, to: url)
            expected[0] += channels[0]
            expected[1] += channels[1]
            urls.append(url)
        }
        let total = expected[0].count

        // Small windows, so that four minutes cross many window swaps and track boundaries.
        let engine = try makeEngine(rate: rate) {
            $0.windowSeconds = 4
            $0.behindSeconds = 1
            $0.refillAheadSeconds = 1.5
            $0.refillBehindSeconds = 0.5
            $0.keepPreviousSeconds = 1
            $0.slotCapacityFrames = Int(4 * rate)
        }
        try engine.load(urls, repeatAll: true, playing: true)
        try engine.start()

        let minutes = 4.0
        let frames = Int(minutes * 60 * rate)
        var done = 0
        var mismatches = 0
        var firstMismatch = -1
        while done < frames {
            let block = try engine.renderOffline(frameCount: min(4_096, frames - done))
            for i in 0..<block[0].count {
                let k = (done + i) % total
                if block[0][i].bitPattern != expected[0][k].bitPattern
                    || block[1][i].bitPattern != expected[1][k].bitPattern {
                    if firstMismatch < 0 { firstMismatch = done + i }
                    mismatches += 1
                }
            }
            done += block[0].count
        }
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "0 window misses in \(minutes) simulated minutes")
        XCTAssertEqual(mismatches, 0, "first mismatch at frame \(firstMismatch)")
        XCTAssertEqual(engine.decodeFailures, 0)
    }

    // MARK: Scratch through the controller while the engine renders

    func testScratchThroughTheControllerMatchesTheKernelAndHasNoClick() throws {
        let directory = try FixtureDirectory()
        let url = directory.file("scratch.caf")
        let rate = 48_000.0
        let frames = Int(10 * rate)
        let leftTone = Fixtures.tone(frequency: 1_000, rate: rate, count: frames, amplitude: 0.8)
        let rightTone = Fixtures.tone(frequency: 700, rate: rate, count: frames, amplitude: 0.6)
        try Fixtures.writePCM([leftTone, rightTone], sampleRate: rate, to: url)
        let decoded = try Fixtures.decode(url)

        let engine = try makeEngine(rate: rate)
        try engine.load([url], playing: true)
        try engine.start()
        let timeline = try XCTUnwrap(engine.tracks.first?.id)

        // The same commands drive a bare kernel over the whole track.
        let pcm = OwnedPCM(decoded)
        let ring = ScratchCommandRing()
        let reference = ScratchController(ring: ring)
        var kernel = ScratchKernel()
        kernel.apply(.load(frame: 0, timeline: timeline, sourceSampleRate: rate, motorOn: true))

        // Baby scratch: 60 Hz touches (every 800 frames = 2 blocks), 4 Hz back and forth, then a
        // slow push and a normal release.
        let block = 400
        let grab = 20
        let hand: (Double) -> Double = { t in 0.06 * (1 - cos(2 * Double.pi * 4 * t)) + 0.4 * max(0, t - 0.8) }
        var previousAngle = 0.0
        var engineOut: [[Float]] = [[], []]
        var referenceOut: [Float] = []
        var referenceRight: [Float] = []
        var positions: [Double] = []
        var gains: [Double] = []
        var widths: [Double] = []
        var rates: [Double] = []
        for b in 0..<300 {
            let t = Double(b - grab) * Double(block) / rate
            var commands: [(ScratchController) -> Void] = []
            if b == grab {
                commands.append { $0.begin(angle: 0, timestamp: 1_000) }
            } else if b > grab && b <= grab + 100 && (b - grab) % 2 == 0 {
                let angle = 2 * Double.pi * hand(t)
                let delta = angle - previousAngle
                previousAngle = angle
                commands.append { $0.move(deltaAngle: delta, timestamp: 1_000 + t) }
            } else if b == grab + 101 {
                commands.append { $0.end(angularVelocity: 2 * Double.pi * 0.4, timestamp: 1_000 + t) }
            }
            for command in commands {
                command(engine.controller)
                command(reference)
            }

            let rendered = try engine.renderOffline(frameCount: block)
            engineOut[0] += rendered[0]
            engineOut[1] += rendered[1]

            kernel.drain(ring)
            for _ in 0..<block {
                positions.append(kernel.platter.playhead)
                rates.append(kernel.platter.rate)
                widths.append(VariableRateReader.kernelHalfWidth(step: kernel.platter.sourceStep))
                var l: Float = 0
                var r: Float = 0
                withUnsafeMutablePointer(to: &l) { lp in
                    withUnsafeMutablePointer(to: &r) { rp in
                        kernel.render(
                            window: pcm.window, left: UnsafeMutableBufferPointer(start: lp, count: 1),
                            right: UnsafeMutableBufferPointer(start: rp, count: 1), frameCount: 1)
                    }
                }
                referenceOut.append(l)
                referenceRight.append(r)
                gains.append(Double(kernel.lastGain))
            }
        }

        // 1. The engine adds nothing: window swaps, ring, block edges and EQ bypass are transparent.
        assertBitExact(engineOut[0][...], referenceOut[...], "left: engine = kernel")
        assertBitExact(engineOut[1][...], referenceRight[...], "right: engine = kernel")
        XCTAssertEqual(engine.controller.droppedCommands, 0)

        // 2. The kernel output has no click (platter-dsp.md section 9 bound, left channel).
        let slope = 2 * (2 * 0.8 * sin(Double.pi * 1_000 / rate))
        let peak = 1.25 * 0.8
        var worstRatio = 0.0
        var largestRateStep = 0.0
        var largestPositionStep = 0.0
        var reversals = 0
        for n in 1..<referenceOut.count {
            let dy = abs(Double(referenceOut[n]) - Double(referenceOut[n - 1]))
            var bound = peak * abs(gains[n] - gains[n - 1]) + 1e-5
            if gains[n] > 0 && gains[n - 1] > 0 {
                bound += slope * (abs(positions[n] - positions[n - 1]) + abs(widths[n] - widths[n - 1]))
                largestRateStep = max(largestRateStep, abs(rates[n] - rates[n - 1]))
                largestPositionStep = max(largestPositionStep, abs(positions[n] - positions[n - 1]))
                if rates[n] * rates[n - 1] < 0 { reversals += 1 }
            }
            worstRatio = max(worstRatio, dy / bound)
        }
        XCTAssertLessThanOrEqual(worstRatio, 1, "an output step is not explained by motion or gain")
        XCTAssertLessThan(largestRateStep, 0.02)
        XCTAssertLessThanOrEqual(largestPositionStep, 6.002)
        XCTAssertGreaterThanOrEqual(reversals, 4, "the record really went back and forth")
    }

    // MARK: EQ

    func testBassBoostEngagesTheEQAndFlatRestoresTheBypass() throws {
        let directory = try FixtureDirectory()
        let url = directory.file("eq.caf")
        let frames = 48_000
        try Fixtures.writePCM([Fixtures.tone(frequency: 60, rate: 48_000, count: frames, amplitude: 0.25)],
                              sampleRate: 48_000, to: url)
        let reference = try Fixtures.decode(url)[0]

        let engine = try makeEngine(rate: 48_000)
        try engine.load([url], playing: true)
        engine.setEQPreset(.bassBoost)
        XCTAssertFalse(engine.isEQBypassed)
        try engine.start()
        let boosted = try engine.renderOffline(frameCount: 24_000)[0]
        engine.setEQPreset(.flat)
        XCTAssertTrue(engine.isEQBypassed)
        XCTAssertEqual(PlaybackEngine.eqBandFrequencies.count, 10)

        // 60 Hz: +5 dB band, -6 dB preamp -> roughly unchanged level but not a copy.
        var differs = false
        var peak: Float = 0
        for i in 4_800..<24_000 {
            if boosted[i].bitPattern != reference[i].bitPattern { differs = true }
            peak = max(peak, abs(boosted[i]))
            XCTAssertTrue(boosted[i].isFinite)
        }
        XCTAssertTrue(differs, "the EQ is in the path")
        XCTAssertGreaterThan(peak, 0.1)
        XCTAssertLessThan(peak, 0.6)
    }
}
