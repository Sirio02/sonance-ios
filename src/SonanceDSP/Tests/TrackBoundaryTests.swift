import Foundation
import SonanceCore
import SonanceDSP
import XCTest

// Gapless track boundaries and track changes in the kernel (docs/design/platter-dsp.md, section 11).
// The engine (SonanceAudio) does at run time what `BoundaryRenderer` does here.

/// One track of a test queue: its own coordinates (frame 0 = its first frame), its sample rate and
/// a window that, like the engine's feeder, carries guard frames of the neighbouring tracks.
private struct TestTrack {
    let id: UInt64
    let rate: Double
    let samples: [Float]
    var pcm: TestPCM
    var window: PCMWindow

    var frameCount: Int { samples.count }
}

private let guardFrameCount = 16

/// Builds the tracks' windows with guards: the head guard holds the previous track's last frames and
/// the tail guard the next track's first frames, resampled to this track's rate (exact copies when
/// the rates are equal), exactly as the engine's feeder does (`PCMFeeder.writeGuard`).
private func makeTracks(_ list: [(rate: Double, samples: [Float])]) -> [TestTrack] {
    var tracks: [TestTrack] = []
    for (index, item) in list.enumerated() {
        var head: [Float] = []
        var tail: [Float] = []
        if index > 0 {
            let previous = list[index - 1]
            head = guardFrames(
                neighbour: previous.samples, neighbourRate: previous.rate, rate: item.rate,
                atEndOfNeighbour: true, context: Array(item.samples.prefix(4)))
        }
        if index + 1 < list.count {
            let next = list[index + 1]
            tail = guardFrames(
                neighbour: next.samples, neighbourRate: next.rate, rate: item.rate,
                atEndOfNeighbour: false, context: Array(item.samples.suffix(4)))
        }
        let pcm = TestPCM(left: head + item.samples + tail)
        let window = pcm.window(startFrame: -head.count, trackFrameCount: item.samples.count)
        tracks.append(TestTrack(id: UInt64(index + 1), rate: item.rate, samples: item.samples, pcm: pcm, window: window))
    }
    return tracks
}

/// `guardFrameCount` frames of a neighbouring track at `rate`, read with the kernel's own reader.
/// Head guard (`atEndOfNeighbour`): the neighbour's last frames, times `-G / rate ... -1 / rate`
/// before the boundary; `context` = this track's first frames, placed after the neighbour's end.
/// Tail guard: the neighbour's first frames, times `0 ... (G - 1) / rate` after the boundary;
/// `context` = this track's last frames, placed before the neighbour's start.
private func guardFrames(
    neighbour: [Float], neighbourRate: Double, rate: Double, atEndOfNeighbour: Bool, context: [Float]
) -> [Float] {
    let before = atEndOfNeighbour ? [Float]() : context
    let after = atEndOfNeighbour ? context : [Float]()
    let pcm = TestPCM(left: before + neighbour + after)
    let window = pcm.window(startFrame: -before.count, trackFrameCount: neighbour.count)
    let step = neighbourRate / rate
    var out: [Float] = []
    for j in 0..<guardFrameCount {
        let seconds = atEndOfNeighbour ? Double(j - guardFrameCount) / rate : Double(j) / rate
        let origin = atEndOfNeighbour ? Double(neighbour.count) : 0
        out.append(VariableRateReader.read(
            samples: pcm.left, window: window, position: origin + seconds * neighbourRate, step: step))
    }
    return out
}

/// Renders across track boundaries the way the engine's render callback does.
private struct BoundaryRenderer {
    let tracks: [TestTrack]
    var crossings = 0

    func index(of timeline: UInt64) -> Int? { tracks.firstIndex { $0.id == timeline } }

    /// Renders `frames` frames into `left` / `right` (stereo) in chunks of `chunk`.
    mutating func render(
        _ kernel: inout ScratchKernel, frames: Int, chunk: Int,
        beforeChunk: (Int, inout ScratchKernel) -> Void = { _, _ in }
    ) -> (left: [Float], right: [Float]) {
        var left = [Float](repeating: .nan, count: frames)
        var right = [Float](repeating: .nan, count: frames)
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                var done = 0
                while done < frames {
                    beforeChunk(done, &kernel)
                    let end = min(done + chunk, frames)
                    var guardCount = 0
                    while done < end && guardCount < 8 {
                        guardCount += 1
                        let n = end - done
                        let lb = UnsafeMutableBufferPointer(rebasing: l[done..<end])
                        let rb = UnsafeMutableBufferPointer(rebasing: r[done..<end])
                        guard let current = index(of: kernel.platter.timeline) else {
                            kernel.render(window: .empty, left: lb, right: rb, frameCount: n)
                            done = end
                            break
                        }
                        let track = tracks[current]
                        let hasNext = current + 1 < tracks.count
                        let hasPrevious = current > 0
                        let upper = hasNext ? Double(track.frameCount) : Double.infinity
                        let lower = hasPrevious ? 0 : -Double.infinity
                        let rendered = kernel.render(
                            window: track.window, left: lb, right: rb, frameCount: n,
                            lowerBoundary: lower, upperBoundary: upper)
                        done += rendered
                        let position = kernel.platter.playhead
                        if position >= upper {
                            let next = tracks[current + 1]
                            kernel.rebase(origin: upper, timeline: next.id, sourceSampleRate: next.rate)
                            crossings += 1
                        } else if position < lower {
                            let previous = tracks[current - 1]
                            let k = previous.rate / track.rate
                            kernel.rebase(
                                origin: -Double(previous.frameCount) / k, timeline: previous.id,
                                sourceSampleRate: previous.rate)
                            crossings += 1
                        }
                    }
                }
            }
        }
        return (left, right)
    }
}

final class TrackBoundaryTests: XCTestCase {
    private func makeKernel(on track: TestTrack, frame: Double, motorOn: Bool = true) -> ScratchKernel {
        var kernel = ScratchKernel()
        kernel.apply(.load(frame: frame, timeline: track.id, sourceSampleRate: track.rate, motorOn: motorOn))
        return kernel
    }

    func testEqualRateBoundaryIsABitExactConcatenation() {
        let a = noise(count: 5_003, seed: 11)
        let b = noise(count: 7_001, seed: 12)
        let c = noise(count: 3_000, seed: 13)
        let tracks = makeTracks([(48_000, a), (48_000, b), (48_000, c)])
        let expected = a + b + c
        for chunk in [1, 7, 256, 4_096] {
            var kernel = makeKernel(on: tracks[0], frame: 0)
            var renderer = BoundaryRenderer(tracks: tracks)
            let output = renderer.render(&kernel, frames: expected.count, chunk: chunk)
            for i in 0..<expected.count where output.left[i].bitPattern != expected[i].bitPattern {
                XCTFail("chunk \(chunk): frame \(i) is \(output.left[i]), expected \(expected[i])")
                break
            }
            XCTAssertEqual(output.left, output.right, "mono source feeds both outputs")
            XCTAssertEqual(renderer.crossings, 2, "0 gap, 0 overlap: one crossing per boundary")
            XCTAssertEqual(kernel.platter.timeline, tracks[2].id)
            XCTAssertEqual(kernel.platter.playhead, Double(c.count))
            XCTAssertEqual(kernel.starvedFrames, 0, "track boundaries are not misses")
        }
    }

    /// 44.1 kHz -> 48 kHz and back, rendered at 48 kHz: a tone whose phase runs on across the
    /// boundary must come out as one unbroken tone (no gap, no overlap, no click, no fade).
    func testSampleRateChangeAcrossTheBoundaryHasNoClick() {
        let f = 1_000.0
        let amplitude = 0.5
        let output = 48_000.0
        func tone(rate: Double, seconds: Double, from start: Double) -> [Float] {
            (0..<Int(rate * seconds)).map { k in
                Float(amplitude * sin(2 * Double.pi * f * (start + Double(k) / rate)))
            }
        }
        for rates in [(44_100.0, 48_000.0), (48_000.0, 44_100.0)] {
            let first = tone(rate: rates.0, seconds: 0.5, from: 0)
            let second = tone(rate: rates.1, seconds: 0.5, from: 0.5)
            let tracks = makeTracks([(rates.0, first), (rates.1, second)])
            var kernel = ScratchKernel(platter: PlatterModel(config: {
                var c = PlatterConfig()
                c.outputSampleRate = output
                return c
            }()))
            kernel.apply(.load(frame: 0, timeline: tracks[0].id, sourceSampleRate: rates.0, motorOn: true))
            var renderer = BoundaryRenderer(tracks: tracks)
            let frames = Int(0.95 * output)
            var gains: [Float] = []
            var y: [Float] = []
            var times: [Double] = []
            for _ in 0..<frames {
                // Where the record is, in seconds since the start of the first track.
                let offset = kernel.platter.timeline == tracks[1].id ? 0.5 : 0
                times.append(kernel.platter.playhead / kernel.platter.config.sourceSampleRate + offset)
                let out = renderer.render(&kernel, frames: 1, chunk: 1)
                y.append(out.left[0])
                gains.append(kernel.lastGain)
            }
            XCTAssertEqual(renderer.crossings, 1)
            XCTAssertEqual(kernel.platter.timeline, tracks[1].id)
            XCTAssertEqual(kernel.platter.config.sourceSampleRate, rates.1)
            XCTAssertEqual(kernel.starvedFrames, 0)
            XCTAssertTrue(gains.allSatisfy { $0 == 1 }, "full level all the way: no fade, no dip")

            // The platter-dsp no-click bound at rate 1 and gain 1, |dy| <= L * |dx|, with
            // L = 2 * 2A sin(pi f / fs) and |dx| = fs / fo source frames per output frame, per side
            // (x 1.002 for the 0.1% alignment drift of a 48 kHz track).
            let bound = 1.002 * max(
                4 * amplitude * sin(Double.pi * f / rates.0) * rates.0 / output,
                4 * amplitude * sin(Double.pi * f / rates.1) * rates.1 / output) + 1e-5
            var worstStep = 0.0
            var worstError = 0.0
            var worstTimeStep = 0.0
            for n in 0..<frames {
                // The output is the tone read where the record is...
                let ideal = amplitude * sin(2 * Double.pi * f * times[n])
                worstError = max(worstError, abs(Double(y[n]) - ideal))
                if n > 0 {
                    worstStep = max(worstStep, abs(Double(y[n]) - Double(y[n - 1])))
                    // ...and the record moves on by one output frame of time: no gap, no overlap.
                    worstTimeStep = max(worstTimeStep, abs(times[n] - times[n - 1] - 1 / output))
                }
            }
            XCTAssertLessThanOrEqual(worstStep, bound, "rates \(rates)")
            XCTAssertLessThan(worstError, 2e-3, "rates \(rates)")
            // Only the alignment nudge (0.001 frame per frame) may bend the clock.
            XCTAssertLessThanOrEqual(worstTimeStep, 0.001 / 44_100 + 1e-12, "rates \(rates)")
        }
    }

    func testScratchingBackwardsReturnsIntoThePreviousTrack() {
        let f = 500.0
        let amplitude = 0.5
        let first = (0..<48_000).map { Float(amplitude * sin(2 * Double.pi * f * Double($0) / 48_000)) }
        let second = (0..<48_000).map {
            Float(amplitude * sin(2 * Double.pi * f * (1 + Double($0) / 48_000)))
        }
        let tracks = makeTracks([(48_000, first), (48_000, second)])
        var kernel = makeKernel(on: tracks[1], frame: 2_400, motorOn: false)
        // Hand on the record: a quarter turn backwards (0.45 s of audio) in 0.3 s, then still.
        let commands = handCommands(startFrame: 0, touchSeconds: 0.3, hand: { t in -0.25 * t / 0.3 })
        var renderer = BoundaryRenderer(tracks: tracks)
        var worstError = 0.0
        var silent = 0
        for n in 0..<Int(0.5 * 48_000) {
            if let batch = commands[n] { for command in batch { kernel.apply(command) } }
            // Where the record is, in seconds since the start of the first track.
            let seconds = kernel.platter.playhead / 48_000 + (kernel.platter.timeline == tracks[1].id ? 1 : 0)
            let out = renderer.render(&kernel, frames: 1, chunk: 1)
            if kernel.lastGain < 1 { silent += 1 }
            // Read at the record's position: the tone, whichever track holds it (the anti-alias
            // filter and the interpolation leave well under 2%).
            if abs(kernel.platter.rate) < 1.9 {
                let ideal = amplitude * sin(2 * Double.pi * f * seconds)
                worstError = max(worstError, abs(Double(out.left[0]) - ideal))
            }
        }
        XCTAssertGreaterThanOrEqual(renderer.crossings, 1)
        XCTAssertEqual(kernel.platter.timeline, tracks[0].id, "back in the previous track")
        // Rest position: 2_400 - 0.45 s of audio in the second track = 28_800 in the first.
        XCTAssertEqual(kernel.platter.playhead, 48_000 + 2_400 - 0.45 * 48_000, accuracy: 300)
        XCTAssertEqual(silent, 0)
        XCTAssertEqual(kernel.starvedFrames, 0)
        XCTAssertLessThan(worstError, 0.02)
    }

    func testAJumpToAnotherTrackIsDeclickedAndStopsAtTheSwitch() {
        let a = sine(count: 96_000, cyclesPerFrame: 1_000 / 48_000, amplitude: 0.8)
        let b = sine(count: 88_200, cyclesPerFrame: 700 / 44_100, amplitude: 0.8)
        let tracks = makeTracks([(48_000, a), (44_100, b)])
        // No boundary guards needed for a jump; use the plain windows.
        var kernel = makeKernel(on: tracks[0], frame: 10_000)
        kernel.apply(.jump(frame: 20_000, timeline: tracks[1].id, sourceSampleRate: 44_100))

        var buffer = [Float](repeating: .nan, count: 1_024)
        let rendered = buffer.withUnsafeMutableBufferPointer { out in
            kernel.render(
                window: tracks[0].window, left: out, right: nil, frameCount: 1_024,
                lowerBoundary: -Double.infinity, upperBoundary: Double.infinity)
        }
        let fade = Int(kernel.config.declickFrames)
        XCTAssertEqual(rendered, fade + 1, "stops right after the switch frame")
        XCTAssertEqual(buffer[fade], 0, "the switch frame is silent")
        XCTAssertEqual(kernel.lastGain, 0)
        XCTAssertEqual(kernel.platter.timeline, tracks[1].id)
        XCTAssertEqual(kernel.platter.config.sourceSampleRate, 44_100)
        XCTAssertEqual(kernel.platter.playhead, 20_000 + 44_100.0 / 48_000.0, accuracy: 1e-9)
        // The fade-out before the switch only scales the source (gain <= 1, whole frames at 1x).
        for i in 0..<fade {
            XCTAssertLessThanOrEqual(abs(buffer[i]), abs(a[10_000 + i]), "frame \(i)")
        }
        XCTAssertLessThan(abs(buffer[fade - 1]), 0.01, "faded out before the switch")

        // Then the new track fades in from silence on its own window.
        let after = render(&kernel, window: tracks[1].window, frames: 400)
        var largest: Float = 0
        var last = Float(0)
        for value in after.left {
            largest = max(largest, abs(value - last))
            last = value
        }
        // 700 Hz at 44.1 kHz read at 0.919 frames per sample, plus the fade-in.
        let slope = 2 * 0.8 * sin(Double.pi * 700 / 44_100) * 2 * 44_100 / 48_000
        XCTAssertLessThanOrEqual(Double(largest), slope + 1.25 * 0.8 * 1.5 / kernel.config.declickFrames + 1e-5)
        XCTAssertEqual(kernel.lastGain, 1, "fully faded in")
    }

    func testInfiniteBoundariesRenderExactlyLikeRender() {
        let source = noise(count: 100_000, seed: 21)
        let pcm = TestPCM(left: source)
        var a = ScratchKernel(platter: PlatterModel(playheadFrame: 30_000, motorOn: true))
        var b = a
        let commands = handCommands(
            startFrame: 500, touchSeconds: 0.4, release: (seconds: 0.45, turnsPerSecond: 0),
            hand: { t in 0.05 * sin(2 * Double.pi * 3 * t) })
        var outA = [Float](repeating: 0, count: 256)
        var outB = [Float](repeating: 0, count: 256)
        for block in 0..<150 {
            for n in (block * 256)..<((block + 1) * 256) {
                if let batch = commands[n] {
                    // Commands land on block starts in both kernels.
                    for command in batch { a.apply(command); b.apply(command) }
                }
            }
            outA.withUnsafeMutableBufferPointer { a.render(window: pcm.window(), left: $0, right: nil, frameCount: 256) }
            let count = outB.withUnsafeMutableBufferPointer {
                b.render(
                    window: pcm.window(), left: $0, right: nil, frameCount: 256,
                    lowerBoundary: -Double.infinity, upperBoundary: Double.infinity)
            }
            XCTAssertEqual(count, 256)
            XCTAssertEqual(outA.map(\.bitPattern), outB.map(\.bitPattern), "block \(block)")
        }
        XCTAssertEqual(a.platter.snapshot, b.platter.snapshot)
    }
}
