import Foundation
import SonanceCore
import SonanceDSP
import XCTest

// The crossfade as a function of the platter position (ADR 0040 #3-#9): geometry, gains, the deck's memory and the
// kernel with two voices. `FadeRenderer` does with whole-track windows what the engine's render callback does with the
// decoder's tables.

private struct FadeTrack {
    let id: UInt64
    let rate: Double
    let pcm: TestPCM

    var frameCount: Int { pcm.count }
    var window: PCMWindow { pcm.window() }
}

private func makeFadeTracks(_ list: [(rate: Double, samples: [Float])]) -> [FadeTrack] {
    var tracks: [FadeTrack] = []
    for (index, item) in list.enumerated() {
        tracks.append(FadeTrack(id: UInt64(index + 1), rate: item.rate, pcm: TestPCM(left: item.samples)))
    }
    return tracks
}

private struct FadeRenderer {
    let tracks: [FadeTrack]
    var seconds: Double
    /// The decoder has both windows of every fade.
    var ready = true
    /// The other track of the armed fade is still in the queue.
    var partnerListed = true
    var deck = CrossfadeDeck()
    var landingsSeen: UInt64 = 0
    /// Timeline after each pass that changed it.
    var changes: [UInt64] = []
    /// Frames rendered with the limiter's crossfade reason on.
    var limitedFrames = 0

    init(tracks: [FadeTrack], seconds: Double) {
        self.tracks = tracks
        self.seconds = seconds
    }

    func index(of timeline: UInt64) -> Int { tracks.firstIndex { $0.id == timeline } ?? 0 }

    func link(from index: Int) -> CrossfadeLink? {
        guard index + 1 < tracks.count else { return nil }
        let a: FadeTrack = tracks[index]
        let b: FadeTrack = tracks[index + 1]
        guard let geometry = CrossfadeGeometry(
            seconds: seconds, outgoingFrames: a.frameCount, outgoingRate: a.rate, incomingFrames: b.frameCount,
            incomingRate: b.rate)
        else { return nil }
        return CrossfadeLink(outgoing: a.id, incoming: b.id, geometry: geometry)
    }

    private mutating func noteLandings(_ kernel: inout ScratchKernel) -> Bool {
        if kernel.landings == landingsSeen { return false }
        landingsSeen = kernel.landings
        deck.landed(&kernel)
        return true
    }

    /// One callback of `frames` frames.
    mutating func callback(_ kernel: inout ScratchKernel, _ out: UnsafeMutableBufferPointer<Float>) {
        _ = noteLandings(&kernel)
        if deck.isArmed && !partnerListed { deck.abandon(audible: true) }
        var done = 0
        var passes = 0
        while done < out.count && passes < 64 {
            passes += 1
            let timeline: UInt64 = kernel.platter.timeline
            let before: Double = kernel.platter.playhead
            let current: Int = index(of: timeline)
            let track: FadeTrack = tracks[current]
            let crossesBack: Bool = current > 0 && (deck.arrival != .byHand || seconds <= 0)
            let upper: Double = current + 1 < tracks.count ? Double(track.frameCount) : Double.infinity
            let lower: Double = crossesBack ? 0 : -Double.infinity
            let upcoming: CrossfadeLink? = link(from: current)
            let stretch: CrossfadeStretch = deck.stretch(
                position: before, jumping: kernel.platter.pendingJump, upcoming: upcoming, leadSeconds: 0.05,
                lower: lower, upper: upper)
            let part = UnsafeMutableBufferPointer<Float>(rebasing: out[done..<out.count])
            let rendered: Int
            if deck.phase == .idle {
                rendered = kernel.render(
                    window: track.window, left: part, right: nil, frameCount: part.count,
                    lowerBoundary: stretch.lower, upperBoundary: stretch.upper)
            } else {
                let incoming: Bool = timeline == deck.link.incoming
                let other: FadeTrack = tracks[index(of: incoming ? deck.link.outgoing : deck.link.incoming)]
                let voice = CrossfadeVoice(
                    window: other.window, geometry: deck.link.geometry, platterIsIncoming: incoming,
                    isReleasing: deck.phase == .releasing)
                rendered = kernel.render(
                    window: track.window, partner: voice, left: part, right: nil, frameCount: part.count,
                    lowerBoundary: stretch.lower, upperBoundary: stretch.upper)
            }
            done += rendered
            if stretch.limiterOn { limitedFrames += rendered }
            if noteLandings(&kernel) { continue }
            let position: Double = kernel.platter.playhead
            if deck.phase == .idle && (position >= upper || position < lower) {
                let forward: Bool = position >= upper
                let target: FadeTrack = tracks[forward ? current + 1 : current - 1]
                let origin: Double = forward
                    ? upper : -Double(target.frameCount) * track.rate / target.rate
                kernel.rebase(origin: origin, timeline: target.id, sourceSampleRate: target.rate)
                deck.crossedGaplessly(forward: forward)
                changes.append(target.id)
                continue
            }
            let entrance: CrossfadeEntrance = deck.advance(&kernel, from: before, upcoming: upcoming)
            if kernel.platter.timeline != timeline { changes.append(kernel.platter.timeline) }
            if entrance == .none { continue }
            if ready {
                let wanted: CrossfadeLink? = entrance == .start ? upcoming : deck.arrivalLink
                if let wanted { deck.arm(wanted, at: entrance, &kernel) }
            } else if entrance == .start {
                deck.skip()
            }
        }
    }

    /// Renders `frames` frames in callbacks of at most `chunk`, the commands applied at their exact frame.
    mutating func render(
        _ kernel: inout ScratchKernel, frames: Int, chunk: Int, commands: [Int: [ScratchCommand]] = [:]
    ) -> [Float] {
        var output = [Float](repeating: .nan, count: frames)
        let stops: [Int] = commands.keys.filter { $0 > 0 && $0 < frames }.sorted() + [frames]
        output.withUnsafeMutableBufferPointer { (buffer: inout UnsafeMutableBufferPointer<Float>) in
            var done = 0
            for stop in stops {
                if let batch = commands[done] { for command in batch { kernel.apply(command) } }
                while done < stop {
                    let end: Int = min(done + chunk, stop)
                    callback(&kernel, UnsafeMutableBufferPointer<Float>(rebasing: buffer[done..<end]))
                    done = end
                }
            }
        }
        return output
    }
}

final class CrossfadeTests: XCTestCase {
    private func makeKernel(output: Double = 48_000, on track: FadeTrack, frame: Double) -> ScratchKernel {
        var config = PlatterConfig()
        config.outputSampleRate = output
        var kernel = ScratchKernel(platter: PlatterModel(config: config))
        kernel.apply(.load(frame: frame, timeline: track.id, sourceSampleRate: track.rate, motorOn: true))
        return kernel
    }

    /// Seconds since the start of the outgoing track of `link`, whichever track the platter is in.
    private func time(_ kernel: ScratchKernel, _ link: CrossfadeLink) -> Double {
        let g: CrossfadeGeometry = link.geometry
        if kernel.platter.timeline == link.outgoing { return kernel.platter.playhead / g.outgoingRate }
        return g.outgoingStart / g.outgoingRate + kernel.platter.playhead / g.incomingRate
    }

    private func tone(_ frequency: Double, rate: Double, seconds: Double, amplitude: Double) -> [Float] {
        sine(count: Int(rate * seconds), cyclesPerFrame: frequency / rate, amplitude: amplitude)
    }

    // MARK: Geometry

    func testGainsAreEqualPowerExactAtTheEndsAndEqualInTheMiddle() {
        XCTAssertEqual(CrossfadeGeometry.gains(0).outgoing, 1)
        XCTAssertEqual(CrossfadeGeometry.gains(0).incoming, 0)
        XCTAssertEqual(CrossfadeGeometry.gains(-3).outgoing, 1)
        XCTAssertEqual(CrossfadeGeometry.gains(-3).incoming, 0)
        XCTAssertEqual(CrossfadeGeometry.gains(1).outgoing, 0)
        XCTAssertEqual(CrossfadeGeometry.gains(1).incoming, 1)
        XCTAssertEqual(CrossfadeGeometry.gains(7).incoming, 1)
        let middle: (outgoing: Double, incoming: Double) = CrossfadeGeometry.gains(0.5)
        XCTAssertEqual(middle.outgoing, middle.incoming)
        var previous: (outgoing: Double, incoming: Double) = CrossfadeGeometry.gains(0)
        for k in 1...10_000 {
            let gains: (outgoing: Double, incoming: Double) = CrossfadeGeometry.gains(Double(k) / 10_000)
            let power: Double = gains.outgoing * gains.outgoing + gains.incoming * gains.incoming
            XCTAssertEqual(power, 1, accuracy: 1e-12)
            XCTAssertLessThanOrEqual(gains.outgoing, previous.outgoing + 1e-15)
            XCTAssertGreaterThanOrEqual(gains.incoming, previous.incoming - 1e-15)
            XCTAssertLessThan(abs(gains.incoming - previous.incoming), 1.75e-4)
            XCTAssertLessThan(abs(gains.outgoing - previous.outgoing), 1.75e-4)
            previous = gains
        }
    }

    func testGeometryLimitsTheLengthAndMapsBothWays() throws {
        let g = try XCTUnwrap(CrossfadeGeometry(
            seconds: 3, outgoingFrames: 441_000, outgoingRate: 44_100, incomingFrames: 480_000, incomingRate: 48_000))
        XCTAssertEqual(g.seconds, 3, accuracy: 1e-12)
        XCTAssertEqual(g.outgoingStart, 441_000 - 132_300)
        XCTAssertEqual(g.incomingLength, 144_000, accuracy: 1e-6)
        XCTAssertEqual(g.progress(outgoing: g.outgoingMiddle), 0.5, accuracy: 1e-12)
        XCTAssertEqual(g.progress(incoming: g.incomingMiddle), 0.5, accuracy: 1e-12)
        for k in 0...20 {
            let a: Double = g.outgoingStart + Double(k) * 7_000.5
            let b: Double = g.incomingPosition(outgoing: a)
            XCTAssertEqual(b, (a - g.outgoingStart) / 44_100 * 48_000, accuracy: 1e-6)
            XCTAssertEqual(g.outgoingPosition(incoming: b), a, accuracy: 1e-6)
            XCTAssertEqual(g.progress(incoming: b), g.progress(outgoing: a), accuracy: 1e-12)
        }
        // Half of the shorter track.
        let short = try XCTUnwrap(CrossfadeGeometry(
            seconds: 12, outgoingFrames: 480_000, outgoingRate: 48_000, incomingFrames: 44_100, incomingRate: 44_100))
        XCTAssertEqual(short.seconds, 0.5, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(short.seconds, 0.5)
        // No fade.
        func none(_ seconds: Double, _ nA: Int, _ nB: Int) -> Bool {
            CrossfadeGeometry(
                seconds: seconds, outgoingFrames: nA, outgoingRate: 48_000, incomingFrames: nB, incomingRate: 48_000)
                == nil
        }
        XCTAssertTrue(none(0, 48_000, 48_000))
        XCTAssertTrue(none(-1, 48_000, 48_000))
        XCTAssertTrue(none(.nan, 48_000, 48_000))
        XCTAssertTrue(none(3, 48_000, 400), "half of the shorter track is 4 ms")
        XCTAssertTrue(none(3, 0, 48_000))
        XCTAssertFalse(none(3, 48_000, 4_800))
    }

    // MARK: Playing through

    func testPlayingThroughAFadeIsTheSumUnderTheGains() throws {
        let rates: [(Double, Double)] = [(48_000, 48_000), (44_100, 48_000), (48_000, 44_100)]
        for (rateA, rateB) in rates {
            let tracks = makeFadeTracks([
                (rateA, tone(440, rate: rateA, seconds: 2, amplitude: 0.4)),
                (rateB, tone(660, rate: rateB, seconds: 2, amplitude: 0.3)),
            ])
            var renderer = FadeRenderer(tracks: tracks, seconds: 0.5)
            let link: CrossfadeLink = try XCTUnwrap(renderer.link(from: 0))
            var kernel = makeKernel(on: tracks[0], frame: rateA)
            var worst = 0.0
            var changeTime = 0.0
            for _ in 0..<120_000 {
                let t: Double = time(kernel, link)
                let before: UInt64 = kernel.platter.timeline
                let y = Double(renderer.render(&kernel, frames: 1, chunk: 1)[0])
                if kernel.platter.timeline != before { changeTime = t }
                let gains: (outgoing: Double, incoming: Double) = CrossfadeGeometry.gains((t - 1.5) / 0.5)
                let a: Double = 0.4 * sin(2 * Double.pi * 440 * t)
                let b: Double = 0.3 * sin(2 * Double.pi * 660 * (t - 1.5))
                worst = max(worst, abs(y - (gains.outgoing * a + gains.incoming * b)))
                if t > 3.2 { break }
            }
            XCTAssertLessThan(worst, 1e-3, "\(rateA) -> \(rateB)")
            XCTAssertEqual(changeTime, 1.75, accuracy: 1e-3, "the timeline changes in the middle")
            XCTAssertEqual(renderer.changes, [2])
            XCTAssertEqual(kernel.starvedFrames, 0)
            let counts: CrossfadeCounts = renderer.deck.takeCounts()
            XCTAssertEqual(counts.completed, 1)
            XCTAssertEqual(counts.skipped, 0)
            XCTAssertEqual(counts.abandoned, 0)
            XCTAssertEqual(Double(renderer.limitedFrames), 0.55 * 48_000, accuracy: 4, "50 ms before, then the fade")
        }
    }

    /// Two tracks of whole frames at one rate: outside the fade the output is the PCM, bit for bit.
    func testOutsideTheFadeTheOutputIsBitExact() throws {
        let a: [Float] = noise(count: 30_000, seed: 31)
        let b: [Float] = noise(count: 30_001, seed: 32)
        let tracks = makeFadeTracks([(48_000, a), (48_000, b)])
        var renderer = FadeRenderer(tracks: tracks, seconds: 0.1)
        var kernel = makeKernel(on: tracks[0], frame: 0)
        let total: Int = 30_000 + 30_001 - 4_800
        let output: [Float] = renderer.render(&kernel, frames: total, chunk: 512)
        XCTAssertEqual(Array(output[0..<25_200]), Array(a[0..<25_200]))
        XCTAssertEqual(Array(output[30_000..<total]), Array(b[4_800..<30_001]))
        XCTAssertEqual(kernel.starvedFrames, 0)
    }

    func testTheOutputDoesNotDependOnTheBlockSize() {
        let tracks = makeFadeTracks([
            (44_100, noise(count: 44_100, seed: 41)), (48_000, noise(count: 48_000, seed: 42)),
            (44_100, noise(count: 30_000, seed: 43)),
        ])
        // Plays into the first fade, a baby scratch across its middle and both its ends, then on to the last track.
        let commands = handCommands(
            startFrame: 14_000, touchSeconds: 1.2, release: (seconds: 1.25, turnsPerSecond: 0.2),
            hand: { (t: Double) -> Double in 0.25 * sin(2 * Double.pi * 1.5 * t) })
        var reference: [UInt32] = []
        for chunk in [4_096, 256, 7, 1] {
            var renderer = FadeRenderer(tracks: tracks, seconds: 0.2)
            var kernel = makeKernel(on: tracks[0], frame: 24_000)
            let output: [Float] = renderer.render(&kernel, frames: 160_000, chunk: chunk, commands: commands)
            let bits: [UInt32] = output.map { $0.bitPattern }
            if reference.isEmpty {
                reference = bits
                XCTAssertGreaterThanOrEqual(renderer.changes.count, 4, "the scratch crossed the middle both ways")
                XCTAssertEqual(kernel.platter.timeline, 3)
            } else {
                XCTAssertEqual(bits.count, reference.count)
                let first: Int? = bits.indices.first { bits[$0] != reference[$0] }
                XCTAssertNil(first, "chunk \(chunk)")
            }
            XCTAssertEqual(kernel.starvedFrames, 0)
        }
    }

    // MARK: Scratching

    /// Back and forth over the whole zone: every frame is the same function of the position, whatever the direction,
    /// the timeline or the number of passages, and the position itself never jumps.
    func testAScratchOverTheWholeZoneFollowsThePosition() throws {
        for rates in [(44_100.0, 48_000.0), (48_000.0, 44_100.0)] {
            let tracks = makeFadeTracks([
                (rates.0, tone(300, rate: rates.0, seconds: 1.5, amplitude: 0.5)),
                (rates.1, tone(450, rate: rates.1, seconds: 1.5, amplitude: 0.5)),
            ])
            var renderer = FadeRenderer(tracks: tracks, seconds: 0.1)
            let link: CrossfadeLink = try XCTUnwrap(renderer.link(from: 0))
            // The fade lies between 1.4 and 1.5 s; the hand swings 0.18 s (0.1 turns) around its middle.
            var kernel = makeKernel(on: tracks[0], frame: 1.3 * rates.0)
            let commands = handCommands(
                startFrame: 4_800, touchSeconds: 3,
                hand: { (t: Double) -> Double in 0.1 * sin(2 * Double.pi * 0.8 * t) })
            var worst = 0.0
            var worstMove = 0.0
            var previous: Double = time(kernel, link)
            for n in 0..<Int(3 * 48_000) {
                if let batch = commands[n] { for command in batch { kernel.apply(command) } }
                let t: Double = time(kernel, link)
                let rate: Double = abs(kernel.platter.rate)
                let y = Double(renderer.render(&kernel, frames: 1, chunk: 1)[0])
                worstMove = max(worstMove, abs(t - previous) * 48_000)
                previous = t
                // Below 1x the reader does not filter: the output is the plain sum at this position.
                if rate > 0.99 { continue }
                let gains: (outgoing: Double, incoming: Double) = CrossfadeGeometry.gains((t - 1.4) / 0.1)
                let a: Double = t < 1.5 ? 0.5 * sin(2 * Double.pi * 300 * t) : 0
                let b: Double = t > 1.4 ? 0.5 * sin(2 * Double.pi * 450 * (t - 1.4)) : 0
                worst = max(worst, abs(y - (gains.outgoing * a + gains.incoming * b)))
            }
            XCTAssertLessThan(worst, 2e-3, "rates \(rates)")
            XCTAssertLessThan(worstMove, 6.01, "the position never jumps")
            XCTAssertGreaterThanOrEqual(renderer.changes.count, 4, "several passages: \(renderer.changes)")
            XCTAssertEqual(kernel.starvedFrames, 0)
        }
    }

    // MARK: Memory

    func testAJumpForgetsTheFadeAndZeroStaysInTheTrack() {
        let tracks = makeFadeTracks([
            (48_000, [Float](repeating: 0.25, count: 48_000)), (48_000, [Float](repeating: 0.5, count: 48_000)),
        ])
        var renderer = FadeRenderer(tracks: tracks, seconds: 0.4)
        var kernel = makeKernel(on: tracks[0], frame: 28_000)
        _ = renderer.render(&kernel, frames: 15_000, chunk: 512)
        XCTAssertEqual(renderer.changes, [2], "past the middle (38_400)")
        kernel.apply(.jump(frame: 0, timeline: 2, sourceSampleRate: 48_000))
        let output: [Float] = renderer.render(&kernel, frames: 4_000, chunk: 512)
        XCTAssertEqual(renderer.changes, [2], "position 0 lies before the middle, and stays in the track")
        XCTAssertEqual(output[1_000], 0.5, "alone, at full gain")
        XCTAssertEqual(renderer.deck.phase, .idle)
        XCTAssertEqual(renderer.deck.arrival, .byHand)

        // Back over its start: silence.
        kernel.apply(.handBegin(timestamp: 10))
        var last: [Float] = []
        for k in 1...20 {
            kernel.apply(.handMove(deltaTurns: -0.01, timestamp: 10 + Double(k) / 60))
            last = renderer.render(&kernel, frames: 800, chunk: 800)
        }
        XCTAssertEqual(kernel.platter.timeline, 2)
        XCTAssertLessThan(kernel.platter.playhead, 0)
        XCTAssertEqual(last.last, 0)
        XCTAssertEqual(kernel.starvedFrames, 0)
    }

    func testASeekIntoTheZoneAndALateDecoderStayGapless() {
        let tracks = makeFadeTracks([
            (48_000, [Float](repeating: 0.25, count: 48_000)), (48_000, [Float](repeating: 0.5, count: 48_000)),
        ])
        // Landing inside the zone: nothing is armed and nothing is counted.
        var renderer = FadeRenderer(tracks: tracks, seconds: 0.4)
        var kernel = makeKernel(on: tracks[0], frame: 1_000)
        _ = renderer.render(&kernel, frames: 512, chunk: 512)
        kernel.apply(.jump(frame: 40_000, timeline: 1, sourceSampleRate: 48_000))
        var output: [Float] = renderer.render(&kernel, frames: 9_000, chunk: 512)
        XCTAssertTrue(output[400..<8_000].allSatisfy { (y: Float) -> Bool in y == 0.25 }, "A to its real end")
        XCTAssertEqual(output.last, 0.5)
        var counts: CrossfadeCounts = renderer.deck.takeCounts()
        XCTAssertEqual(counts, CrossfadeCounts())

        // Not ready when the platter gets there: gapless, also when the PCM comes a little later.
        renderer = FadeRenderer(tracks: tracks, seconds: 0.4)
        renderer.ready = false
        kernel = makeKernel(on: tracks[0], frame: 28_000)
        output = renderer.render(&kernel, frames: 2_000, chunk: 512)
        renderer.ready = true
        output += renderer.render(&kernel, frames: 20_000, chunk: 512)
        XCTAssertTrue(output[0..<20_000].allSatisfy { (y: Float) -> Bool in y == 0.25 })
        XCTAssertTrue(output[20_000...].allSatisfy { (y: Float) -> Bool in y == 0.5 })
        counts = renderer.deck.takeCounts()
        XCTAssertEqual(counts.skipped, 1)
        XCTAssertEqual(renderer.deck.arrival, .gapless)
    }

    func testALostPartnerFadesOutWithoutAStep() {
        let tracks = makeFadeTracks([
            (48_000, [Float](repeating: 0.25, count: 48_000)), (48_000, [Float](repeating: 0.5, count: 48_000)),
        ])
        for (frames, own) in [(8_000, Float(0.25)), (14_000, Float(0.5))] {
            var renderer = FadeRenderer(tracks: tracks, seconds: 0.4)
            var kernel = makeKernel(on: tracks[0], frame: 28_000)
            var output: [Float] = renderer.render(&kernel, frames: frames, chunk: 512)
            renderer.partnerListed = false
            output += renderer.render(&kernel, frames: 2_000, chunk: 512)
            var step: Float = 0
            for n in 1..<output.count { step = max(step, abs(output[n] - output[n - 1])) }
            XCTAssertLessThan(step, 0.01)
            XCTAssertTrue(output[(frames + 150)...].allSatisfy { (y: Float) -> Bool in y == own }, "full gain again")
            let counts: CrossfadeCounts = renderer.deck.takeCounts()
            XCTAssertEqual(counts.abandoned, 1)
            XCTAssertEqual(renderer.deck.phase, .idle)
            XCTAssertEqual(kernel.starvedFrames, 0)
        }
    }

    /// The other track's window ends in the middle of the fade: only that voice fades, the platter's track does not.
    func testAHoleInTheOtherVoiceDoesNotSilenceTheTrack() {
        let b = TestPCM(left: [Float](repeating: 0.5, count: 10_000))
        let a = TestPCM(left: [Float](repeating: 0.25, count: 48_000))
        guard let geometry = CrossfadeGeometry(
            seconds: 0.5, outgoingFrames: 48_000, outgoingRate: 48_000, incomingFrames: 48_000, incomingRate: 48_000)
        else { return XCTFail("no geometry") }
        var kernel = ScratchKernel(platter: PlatterModel(playheadFrame: 24_000, motorOn: true))
        kernel.beginPartner()
        let voice = CrossfadeVoice(
            window: b.window(startFrame: 0, trackFrameCount: 48_000), geometry: geometry, platterIsIncoming: false,
            isReleasing: false)
        var output = [Float](repeating: 0, count: 12_000)
        let rendered: Int = output.withUnsafeMutableBufferPointer {
            kernel.render(
                window: a.window(), partner: voice, left: $0, right: nil, frameCount: 12_000,
                lowerBoundary: -Double.infinity, upperBoundary: Double.infinity)
        }
        XCTAssertEqual(rendered, 12_000)
        var step: Float = 0
        for n in 1..<output.count { step = max(step, abs(output[n] - output[n - 1])) }
        XCTAssertLessThan(step, 0.002)
        let gains: (outgoing: Double, incoming: Double) = CrossfadeGeometry.gains(11_000.0 / 24_000.0)
        XCTAssertEqual(Double(output[11_000]), 0.25 * gains.outgoing, accuracy: 1e-6, "the track alone")
        XCTAssertEqual(kernel.availabilityGain, 1)
        XCTAssertGreaterThan(kernel.starvedFrames, 1_000, "heard, so counted")
    }
}
