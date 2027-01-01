import Foundation
import SonanceCore
import SonanceDSP
import XCTest

// Properties proved here are listed in docs/design/platter-dsp.md, section "Properties proved by tests".

final class ScratchKernelTests: XCTestCase {
    private let fs = testSampleRate

    private func makeKernel(
        frame: Double, motorOn: Bool = true, _ edit: (inout PlatterConfig) -> Void = { _ in }
    ) -> ScratchKernel {
        var config = PlatterConfig()
        edit(&config)
        return ScratchKernel(platter: PlatterModel(config: config, playheadFrame: frame, motorOn: motorOn))
    }

    private func assertBitExact(
        _ output: [Float], _ source: [Float], offset: Int, _ message: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        for i in 0..<output.count where output[i].bitPattern != source[offset + i].bitPattern {
            XCTFail("\(message): frame \(i) is \(output[i]), expected \(source[offset + i])", file: file, line: line)
            return
        }
    }

    // MARK: Bit-exact bypass (SPEC 4.1 / 8 "transparent path", ADR 0008)

    func testRateOneAlignedIsABitExactCopy() {
        var leftSource = noise(count: 16_384, seed: 1)
        let rightSource = noise(count: 16_384, seed: 2)
        leftSource[3_000] = -0.0  // the sign of zero must survive too
        let pcm = TestPCM(left: leftSource, right: rightSource)
        // A window in the middle of a longer track, playhead far from both missing edges.
        let window = pcm.window(startFrame: 100_000, trackFrameCount: 10_000_000)

        for chunk in [1, 7, 256, 4_096] {
            var kernel = makeKernel(frame: 100_000 + 2_000)
            let output = render(&kernel, window: window, frames: 4_096, chunk: chunk)
            assertBitExact(output.left, leftSource, offset: 2_000, "left, chunk \(chunk)")
            assertBitExact(output.right, rightSource, offset: 2_000, "right, chunk \(chunk)")
            XCTAssertEqual(kernel.platter.playhead, 100_000 + 2_000 + 4_096)
            XCTAssertEqual(kernel.starvedFrames, 0)
        }
    }

    func testBypassIsExactFromTheFirstFrameOfATrack() {
        let source = noise(count: 4_096, seed: 3)
        let pcm = TestPCM(left: source)
        var kernel = makeKernel(frame: 0)
        let output = render(&kernel, window: pcm.window(), frames: 4_096, chunk: 512)
        assertBitExact(output.left, source, offset: 0, "mono left")
        assertBitExact(output.right, source, offset: 0, "mono source feeds both outputs")
    }

    func testBypassIsExactAgainAfterAScratch() {
        let source = noise(count: 200_000, seed: 4)
        let pcm = TestPCM(left: source)
        let window = pcm.window()
        var kernel = makeKernel(frame: 50_000)
        let commands = handCommands(
            startFrame: 100, touchSeconds: 0.5, release: (seconds: 0.52, turnsPerSecond: 0),
            hand: { t in 0.04 * sin(2 * Double.pi * 3 * t) })
        var scratch: Float = 0
        var frame = 0
        while frame < 96_000 && !(frame > 30_000 && kernel.platter.isAligned) {
            if let batch = commands[frame] { for command in batch { kernel.apply(command) } }
            withUnsafeMutablePointer(to: &scratch) { pointer in
                kernel.render(
                    window: window, left: UnsafeMutableBufferPointer(start: pointer, count: 1), right: nil,
                    frameCount: 1)
            }
            frame += 1
        }
        XCTAssertTrue(kernel.platter.isAligned, "the record re-aligned after the release")
        let start = Int(kernel.platter.playhead)
        let output = render(&kernel, window: window, frames: 2_000)
        assertBitExact(output.left, source, offset: start, "after release")
    }

    func testReverseOnWholeFramesIsAnExactMirror() {
        let source = noise(count: 1_024, seed: 5)
        let pcm = TestPCM(left: source)
        let window = pcm.window()
        for n in 0..<1_000 {
            let position = Double(1_010 - n)
            let value = VariableRateReader.read(samples: pcm.left, window: window, position: position, step: -1)
            XCTAssertEqual(value.bitPattern, source[1_010 - n].bitPattern)
        }
    }

    // MARK: Interpolation

    func testHermiteReproducesLinesAndTracksASine() {
        var ramp: [Float] = []
        for i in 0..<256 { ramp.append(Float(i) * 0.25 - 10) }
        let rampPCM = TestPCM(left: ramp)
        var position = 10.0
        while position < 240 {
            let value = VariableRateReader.read(
                samples: rampPCM.left, window: rampPCM.window(), position: position, step: 0.37)
            XCTAssertEqual(Double(value), position * 0.25 - 10, accuracy: 1e-4)
            position += 0.37
        }

        // 1 kHz at 48 kHz: the interpolation error stays below -60 dB.
        let tone = sine(count: 4_096, cyclesPerFrame: 1_000 / fs)
        let tonePCM = TestPCM(left: tone)
        position = 10.0
        while position < 4_000 {
            let value = VariableRateReader.read(
                samples: tonePCM.left, window: tonePCM.window(), position: position, step: -0.731)
            XCTAssertEqual(Double(value), sin(2 * Double.pi * 1_000 / fs * position), accuracy: 1e-3)
            position += 0.731
        }
    }

    func testReaderIsContinuousInTheRate() {
        let source = noise(count: 4_096, seed: 6)
        let pcm = TestPCM(left: source)
        let window = pcm.window()
        // White noise is the worst case: adjacent samples differ by up to 2, so L = 4.
        var step = 0.9
        while step < 6.2 {
            let a = VariableRateReader.read(samples: pcm.left, window: window, position: 2_000.3, step: step)
            let b = VariableRateReader.read(samples: pcm.left, window: window, position: 2_000.3, step: step + 1e-4)
            let widthChange = abs(
                VariableRateReader.kernelHalfWidth(step: step + 1e-4) - VariableRateReader.kernelHalfWidth(step: step))
            XCTAssertLessThanOrEqual(Double(abs(a - b)), 4 * widthChange + 1e-5, "step \(step)")
            step += 0.0137
        }
        XCTAssertEqual(VariableRateReader.kernelHalfWidth(step: 1), 0)
        XCTAssertEqual(VariableRateReader.kernelHalfWidth(step: -0.5), 0)
        XCTAssertEqual(VariableRateReader.kernelHalfWidth(step: 2), 2)
        XCTAssertEqual(VariableRateReader.kernelHalfWidth(step: -6), 6)
        XCTAssertEqual(VariableRateReader.kernelHalfWidth(step: 50), VariableRateReader.maximumKernelHalfWidth)
        XCTAssertEqual(VariableRateReader.kernelHalfWidth(step: .nan), 0)
    }

    func testAntiAliasAttenuatesWhatWouldFoldBack() {
        // Reading at `step` frames per sample, a source tone at `cyclesPerFrame` lands at
        // step * cyclesPerFrame cycles per output sample: above 0.5 it would alias.
        func level(step: Double, cyclesPerFrame: Double) -> Double {
            let pcm = TestPCM(left: sine(count: 4_000, cyclesPerFrame: cyclesPerFrame))
            let window = pcm.window()
            var sum = 0.0
            var count = 0.0
            var position = 100.37
            while position < 3_900 {
                let v = Double(VariableRateReader.read(samples: pcm.left, window: window, position: position, step: step))
                sum += v * v
                count += 1
                position += abs(step) * 0.731
            }
            return (sum / count).squareRoot() / (0.5).squareRoot()  // relative to the tone's RMS
        }
        // At 4x: a tone at 0.25 (-> 1.0 cycles per output sample) is removed, 0.45 as well.
        XCTAssertLessThan(level(step: 4, cyclesPerFrame: 0.25), 0.05)
        XCTAssertLessThan(level(step: 4, cyclesPerFrame: 0.45), 0.05)
        XCTAssertLessThan(level(step: -4, cyclesPerFrame: 0.25), 0.05)
        XCTAssertLessThan(level(step: 2, cyclesPerFrame: 0.45), 0.05)
        XCTAssertLessThan(level(step: 6, cyclesPerFrame: 0.25), 0.1)
        // Low content passes: 480 Hz at 48 kHz keeps more than 95% of its level up to 6x.
        XCTAssertGreaterThan(level(step: 4, cyclesPerFrame: 0.01), 0.95)
        XCTAssertGreaterThan(level(step: 6, cyclesPerFrame: 0.01), 0.95)
        // At or below 1x nothing is filtered.
        XCTAssertGreaterThan(level(step: 1, cyclesPerFrame: 0.05), 0.999)
        XCTAssertGreaterThan(level(step: 0.5, cyclesPerFrame: 0.05), 0.999)
    }

    // MARK: No click (SPEC 19 #1), as a mathematical property

    private struct Tone {
        let amplitude = 0.8
        let pcm: TestPCM
        /// Lipschitz constant of the Catmull-Rom interpolant: 2 * largest adjacent difference.
        let slope: Double
        /// Bound of the interpolant magnitude (Catmull-Rom overshoots by at most 25%).
        let peak: Double

        init() {
            let cycles = 1_000.0 / testSampleRate
            pcm = TestPCM(left: sine(count: 576_000, cyclesPerFrame: cycles, amplitude: 0.8))
            slope = 2 * (2 * 0.8 * sin(Double.pi * cycles))
            peak = 1.25 * 0.8
        }
    }

    private func assertNoClick(
        _ report: ContinuityReport, maximumRate: Double = 6,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertLessThanOrEqual(report.worstRatio, 1, "an output step is not explained by motion or gain", file: file, line: line)
        // Kinematics while audible: the position never jumps and the rate never steps (no zipper).
        XCTAssertLessThanOrEqual(report.largestPositionStep, maximumRate + 0.002, file: file, line: line)
        XCTAssertLessThan(report.largestRateStep, 0.02, file: file, line: line)
    }

    func testNoClickOnDirectionReversalAndRelease() {
        let tone = Tone()
        var kernel = makeKernel(frame: 288_000)
        // Baby scratch: 4 Hz back and forth for one second, then let go.
        let commands = handCommands(
            startFrame: 4_800, touchSeconds: 1, release: (seconds: 1.05, turnsPerSecond: 0),
            hand: { t in 0.05 * (1 - cos(2 * Double.pi * 4 * t)) })
        let report = checkContinuity(
            kernel: &kernel, window: tone.pcm.window(), frames: 72_000, commands: commands,
            slope: tone.slope, peak: tone.peak)
        assertNoClick(report)
        XCTAssertGreaterThanOrEqual(report.reversals, 6, "the direction really reversed")
        XCTAssertEqual(report.silentFrames, 0)
        XCTAssertEqual(kernel.platter.mode, .coupled)
        XCTAssertEqual(kernel.platter.rate, 1)
        // The bound is tight enough to mean something: a plain 1x pass already uses half of it,
        // and no sample moved more than the fastest stretch of the scratch explains.
        XCTAssertGreaterThan(report.worstRatio, 0.4)
        XCTAssertLessThan(report.largestOutputStep, tone.slope * 2.5)
    }

    func testNoClickAtOneHundredTwentyHertzTouches() {
        let tone = Tone()
        var kernel = makeKernel(frame: 288_000)
        let commands = handCommands(
            startFrame: 4_800, touchSeconds: 1, touchRate: 120, delay: 0.006,
            release: (seconds: 1.05, turnsPerSecond: 0),
            hand: { t in 0.05 * (1 - cos(2 * Double.pi * 4 * t)) })
        let report = checkContinuity(
            kernel: &kernel, window: tone.pcm.window(), frames: 72_000, commands: commands,
            slope: tone.slope, peak: tone.peak)
        assertNoClick(report)
    }

    func testNoClickOnFlickAndBackspinThroughTheAntiAliasRange() {
        let tone = Tone()
        for direction in [1.0, -1.0] {
            // Start where neither the flick nor the backspin can leave the 12 s test tone.
            var kernel = makeKernel(frame: direction > 0 ? 200_000 : 320_000)
            let commands = handCommands(
                startFrame: 4_800, touchSeconds: 0.4,
                release: (seconds: 0.41, turnsPerSecond: direction * 5 / 1.8),
                hand: { t in direction * 5 * t / 1.8 })
            let report = checkContinuity(
                kernel: &kernel, window: tone.pcm.window(), frames: 130_000, commands: commands,
                slope: tone.slope, peak: tone.peak)
            assertNoClick(report)
            XCTAssertGreaterThan(report.peakHalfWidth, 4, "the anti-alias kernel was fully open")
            XCTAssertEqual(kernel.platter.rate, 1, "direction \(direction)")
            XCTAssertEqual(kernel.platter.mode, .coupled)
        }
    }

    func testNoClickOnMotorBrakeAndStart() {
        let tone = Tone()
        var kernel = makeKernel(frame: 288_000)
        let commands: [Int: [ScratchCommand]] = [
            4_800: [.setMotor(on: false)],
            60_000: [.setMotor(on: true)],
            100_000: [.setMotorTimes(start: 0, brake: 0), .setMotor(on: false)],
            101_000: [.setMotor(on: true)],
            102_000: [.setPitch(1.08)],
        ]
        let report = checkContinuity(
            kernel: &kernel, window: tone.pcm.window(), frames: 110_000, commands: commands,
            slope: tone.slope, peak: tone.peak)
        assertNoClick(report)
        XCTAssertEqual(kernel.platter.rate, 1.08)
    }

    func testSlipReturnJumpsOnlyWhileSilent() {
        let tone = Tone()
        var kernel = makeKernel(frame: 288_000) { $0.slipEnabled = true }
        let commands = handCommands(
            startFrame: 4_800, touchSeconds: 0.5, release: (seconds: 0.55, turnsPerSecond: 0),
            hand: { t in 0.05 * (1 - cos(2 * Double.pi * 4 * t)) })
        let report = checkContinuity(
            kernel: &kernel, window: tone.pcm.window(), frames: 72_000, commands: commands,
            slope: tone.slope, peak: tone.peak)
        assertNoClick(report)
        XCTAssertGreaterThanOrEqual(report.silentFrames, 1, "the jump happened at zero gain")
        XCTAssertLessThan(report.silentFrames, 8)
        // Slip: after the release the track is where it would have been untouched.
        XCTAssertEqual(kernel.platter.playhead, 288_000 + 72_000, accuracy: 1)
        XCTAssertFalse(kernel.platter.ghostActive)
    }

    func testSeekIsDeclicked() {
        let tone = Tone()
        var kernel = makeKernel(frame: 288_000)
        let report = checkContinuity(
            kernel: &kernel, window: tone.pcm.window(), frames: 20_000,
            commands: [4_800: [.seek(frame: 100_000.25)]], slope: tone.slope, peak: tone.peak)
        assertNoClick(report)
        XCTAssertGreaterThanOrEqual(report.silentFrames, 1)
        // 4_800 frames before the seek, 144 of fade-out, then 1x from the new position
        // (plus up to half a frame of alignment).
        XCTAssertEqual(kernel.platter.playhead, 100_000 + Double(20_000 - 4_800 - 144), accuracy: 2)
    }

    // MARK: Window edges and missing PCM

    func testMissingPCMAheadFadesToSilenceBeforeTheEdge() {
        // DC is the harshest probe: any gain discontinuity shows up at full size.
        let pcm = TestPCM(left: [Float](repeating: 1, count: 10_000))
        let window = pcm.window(startFrame: 10_000, trackFrameCount: 1_000_000)
        var kernel = makeKernel(frame: 18_000)
        let output = render(&kernel, window: window, frames: 4_000, chunk: 128).left

        XCTAssertEqual(output[0], 1, "full level away from the edge")
        var largestStep: Float = 0
        var firstSilent = -1
        for i in 1..<output.count {
            largestStep = max(largestStep, abs(output[i] - output[i - 1]))
            XCTAssertLessThanOrEqual(output[i], output[i - 1], "the fade is monotonic")
            if firstSilent < 0 && output[i] == 0 { firstSilent = i }
        }
        // Position-based smoothstep: at most 1.5 / edgeFadeFrames per frame at 1x.
        XCTAssertLessThanOrEqual(Double(largestStep), 1.5 / kernel.config.edgeFadeFrames + 1e-6)
        // Silent no later than `reach` frames before the last frame of the window.
        XCTAssertGreaterThan(firstSilent, 0)
        XCTAssertLessThanOrEqual(18_000 + firstSilent, window.endFrame - 1 - VariableRateReader.reach)
        for i in firstSilent..<output.count { XCTAssertEqual(output[i], 0) }
        XCTAssertGreaterThan(kernel.starvedFrames, 0, "window misses are counted for Diagnostics")
        XCTAssertTrue(kernel.platter.playhead > Double(window.endFrame), "the platter keeps turning")
    }

    func testFastReverseIntoMissingPCMNeverClicks() {
        let pcm = TestPCM(left: [Float](repeating: 1, count: 10_000))
        let window = pcm.window(startFrame: 10_000, trackFrameCount: 1_000_000)
        var kernel = makeKernel(frame: 13_000, motorOn: false)
        let commands = handCommands(startFrame: 0, touchSeconds: 0.6, hand: { t in -5.5 * t / 1.8 })
        // DC source: slope 0, so the only allowed change is the edge fade, 1.5 * |dx| / fadeFrames.
        var sample: Float = 0
        var previousY = 1.0
        var previousX = kernel.platter.playhead
        for n in 0..<Int(0.6 * fs) {
            if let batch = commands[n] { for command in batch { kernel.apply(command) } }
            let x = kernel.platter.playhead
            withUnsafeMutablePointer(to: &sample) { pointer in
                kernel.render(
                    window: window, left: UnsafeMutableBufferPointer(start: pointer, count: 1), right: nil,
                    frameCount: 1)
            }
            let y = Double(sample)
            let bound = 1.5 * abs(x - previousX) / kernel.config.edgeFadeFrames + 1e-5
            XCTAssertLessThanOrEqual(abs(y - previousY), bound, "frame \(n)")
            if abs(y - previousY) > bound { break }
            previousY = y
            previousX = x
        }
        XCTAssertEqual(sample, 0)
        XCTAssertLessThan(kernel.platter.playhead, 0, "ran past the start of the track, in silence")
        XCTAssertLessThan(kernel.platter.rate, -5)
    }

    func testPCMThatArrivesLateFadesIn() {
        let pcm = TestPCM(left: [Float](repeating: 1, count: 10_000))
        let window = pcm.window(startFrame: 10_000, trackFrameCount: 1_000_000)
        var kernel = makeKernel(frame: 15_000)
        let silent = render(&kernel, window: .empty, frames: 500).left
        for value in silent { XCTAssertEqual(value, 0) }
        XCTAssertEqual(kernel.starvedFrames, 500)

        let output = render(&kernel, window: window, frames: 500).left
        var previous: Float = 0
        var largestStep: Float = 0
        for value in output {
            XCTAssertGreaterThanOrEqual(value, previous)
            largestStep = max(largestStep, value - previous)
            previous = value
        }
        XCTAssertLessThanOrEqual(Double(largestStep), 1 / kernel.config.declickFrames + 1e-6)
        XCTAssertEqual(output[499], 1)
    }

    func testTrackBoundariesAreSilenceNotMissingPCM() {
        let pcm = TestPCM(left: [Float](repeating: 1, count: 10_000))
        let window = pcm.window()  // the whole track
        var start = makeKernel(frame: 0)
        for value in render(&start, window: window, frames: 100).left { XCTAssertEqual(value, 1) }

        var end = makeKernel(frame: 9_950)
        let output = render(&end, window: window, frames: 100).left
        for i in 0..<50 { XCTAssertEqual(output[i], 1, "last frames of the track at full level") }
        for i in 50..<100 { XCTAssertEqual(output[i], 0, "beyond the end there is nothing") }
        XCTAssertEqual(end.starvedFrames, 0, "the end of a track is not a window miss")
    }

    // MARK: Robustness

    func testExtremeInputsProduceFiniteBoundedOutput() {
        let source = noise(count: 20_000, seed: 7)
        let pcm = TestPCM(left: source, right: noise(count: 20_000, seed: 8))
        let window = pcm.window(startFrame: 5_000, trackFrameCount: 50_000)
        let values: [Double] = [.nan, .infinity, -.infinity, 1e308, -1e308, 0, 1, -1, 12_000, 1e-9]
        var kernel = makeKernel(frame: 12_000)
        for a in values {
            for b in values {
                let commands: [ScratchCommand] = [
                    .handBegin(timestamp: a), .handMove(deltaTurns: a, timestamp: b),
                    .handMove(deltaTurns: b, timestamp: a), .handMove(deltaTurns: 0.3, timestamp: 5),
                    .handMove(deltaTurns: 0.3, timestamp: 4), .setPitch(a), .setRPM(b),
                    .setMotorTimes(start: a, brake: b), .setReleaseTime(b), .seek(frame: a),
                    .handEnd(velocityTurnsPerSecond: a, timestamp: b), .setSlip(a > b),
                    .handBegin(timestamp: 6), .handMove(deltaTurns: -0.2, timestamp: 6.016),
                    .handEnd(velocityTurnsPerSecond: b, timestamp: a), .setMotor(on: a < b),
                ]
                for command in commands {
                    kernel.apply(command)
                    let output = render(&kernel, window: window, frames: 64, chunk: 17)
                    for i in 0..<64 {
                        XCTAssertTrue(output.left[i].isFinite, "\(command)")
                        XCTAssertTrue(output.right[i].isFinite, "\(command)")
                        // |noise| <= 1 and Catmull-Rom overshoots by at most 25%.
                        XCTAssertLessThanOrEqual(abs(output.left[i]), 1.25, "\(command)")
                    }
                }
                XCTAssertTrue(kernel.platter.playhead.isFinite)
                XCTAssertLessThanOrEqual(abs(kernel.platter.rate), 6)
                kernel.apply(.prepare(frame: 12_000, motorOn: true))
            }
        }
    }

    func testDegenerateBuffersAreIgnored() {
        let pcm = TestPCM(left: noise(count: 1_000, seed: 9))
        var kernel = makeKernel(frame: 100)
        let empty = UnsafeMutableBufferPointer<Float>(start: nil, count: 0)
        kernel.render(window: pcm.window(), left: empty, right: nil, frameCount: 64)
        kernel.render(window: pcm.window(), left: empty, right: empty, frameCount: -3)
        XCTAssertEqual(kernel.platter.playhead, 100, "nothing rendered, nothing advanced")

        // The frame count is clipped to the smaller buffer.
        var left = [Float](repeating: 9, count: 8)
        var right = [Float](repeating: 9, count: 4)
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                kernel.render(window: pcm.window(), left: l, right: r, frameCount: 100)
            }
        }
        XCTAssertEqual(kernel.platter.playhead, 104)
        XCTAssertEqual(left[4], 9)
    }
}
