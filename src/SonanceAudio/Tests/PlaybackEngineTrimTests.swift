import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import SonanceDSP
import SonanceFixtures
import XCTest

// Slice 10.6b: cut tracks through the engine (ADR 0064), offline, synchronous feeding. The noise tracks say which frame of
// the file is heard; the level tracks are loud outside their cut, so that one frame too many shows.

/// Records the track events of one engine.
@MainActor
private final class TrimLog {
    var changes: [UInt64] = []
    var ends = 0

    init(_ engine: PlaybackEngine) {
        engine.onTrackChange = { (track: PlaybackEngine.Track) in self.changes.append(track.id) }
        engine.onQueueEnd = { self.ends += 1 }
    }
}

@MainActor
final class PlaybackEngineTrimTests: XCTestCase {
    /// Outside the cut of the level tracks.
    private static let loud: Float = 0.9

    private func makeEngine(rate: Double = 48_000) throws -> PlaybackEngine {
        let configuration = PlaybackEngine.Configuration(
            outputSampleRate: rate, manualRendering: true, maximumFrameCount: 1_024, synchronousFeeding: true,
            managesAudioSession: false)
        return try PlaybackEngine(configuration: configuration)
    }

    /// A stereo noise file.
    private func makeNoise(
        _ directory: FixtureDirectory, _ name: String, seconds: Double, seed: UInt64, rate: Double = 48_000
    ) throws -> (url: URL, pcm: [[Float]]) {
        let url: URL = directory.file("\(name).caf")
        let count = Int((seconds * rate).rounded())
        let pcm: [[Float]] = [
            Fixtures.noise(count: count, seed: seed), Fixtures.noise(count: count, seed: seed + 500),
        ]
        try Fixtures.writePCM(pcm, sampleRate: rate, to: url)
        return (url, pcm)
    }

    /// A mono track of `seconds` at `level`, cut out of a file with a second of `loud` before and after it.
    private func makeLevel(
        _ directory: FixtureDirectory, _ name: String, seconds: Double, level: Float, rate: Double = 48_000
    ) throws -> PlaybackEngine.Source {
        let url: URL = directory.file("\(name).caf")
        let around = [Float](repeating: Self.loud, count: Int(rate))
        let inside = [Float](repeating: level, count: Int((seconds * rate).rounded()))
        try Fixtures.writePCM([around + inside + around], sampleRate: rate, to: url)
        let end: Int = 1_000 + Int((seconds * 1_000).rounded())
        return PlaybackEngine.Source(url: url, trim: TrackTrim(startMs: 1_000, endMs: end))
    }

    /// The largest step between two samples; `before`: what was heard before the first one.
    private func largestStep(_ samples: [Float], before: Float = 0) -> Float {
        var step: Float = 0
        var last: Float = before
        for sample: Float in samples {
            step = max(step, abs(sample - last))
            last = sample
        }
        return step
    }

    private func peak(_ samples: [Float]) -> Float {
        samples.reduce(0) { (result: Float, sample: Float) -> Float in max(result, abs(sample)) }
    }

    private func assertLevel(
        _ samples: ArraySlice<Float>, _ level: Float, _ message: String, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        if let wrong: Int = samples.firstIndex(where: { (sample: Float) -> Bool in !(abs(sample - level) < 1e-5) }) {
            XCTFail("\(message): \(samples[wrong]) at \(wrong), expected \(level)", file: file, line: line)
        }
    }

    private func assertHealthy(_ engine: PlaybackEngine, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "starved", file: file, line: line)
        XCTAssertEqual(engine.statistics.limitedFrames, 0, "limited", file: file, line: line)
        XCTAssertEqual(engine.decodeFailures, 0, "decode failures", file: file, line: line)
    }

    // MARK: One track

    func testACutTrackPlaysItsPartAndNothingElse() throws {
        let directory = try FixtureDirectory()
        let file = try makeNoise(directory, "a", seconds: 4, seed: 1)
        let cuts: [(start: Int?, end: Int?, frames: Range<Int>)] = [
            (1_000, 3_000, 48_000..<144_000), (1_000, nil, 48_000..<192_000), (nil, 3_000, 0..<144_000),
        ]
        for cut in cuts {
            let trim = TrackTrim(startMs: cut.start, endMs: cut.end)
            let engine = try makeEngine()
            let log = TrimLog(engine)
            try engine.load([PlaybackEngine.Source(url: file.url, trim: trim)], playing: true)
            try engine.start()
            let track: PlaybackEngine.Track = try XCTUnwrap(engine.tracks.first)
            XCTAssertEqual(track.trim, trim)
            XCTAssertEqual(track.startFrame, cut.frames.lowerBound)
            XCTAssertEqual(track.frameCount, cut.frames.count)
            XCTAssertEqual(engine.currentDuration, Double(cut.frames.count) / 48_000, accuracy: 1e-9)

            var output: [[Float]] = try engine.renderOffline(frameCount: 48_000)
            XCTAssertEqual(engine.currentTime, 1, accuracy: 1e-6)
            XCTAssertEqual(log.ends, 0)
            let rest: [[Float]] = try engine.renderOffline(frameCount: cut.frames.count - 48_000 + 4_000)
            for channel in 0..<2 {
                output[channel] += rest[channel]
                let expected: [Float] = Fixtures.cut(file.pcm[channel], to: cut.frames, rate: 48_000)
                assertEqualSamples(output[channel][0..<expected.count], expected[...], "\(cut.frames), \(channel)")
                XCTAssertTrue(output[channel][expected.count...].allSatisfy { $0 == 0 }, "nothing after the cut")
            }
            XCTAssertEqual(log.ends, 1)
            assertHealthy(engine)
        }
    }

    func testTheEdgesDoNotClick() throws {
        for rate in [44_100.0, 48_000.0] {
            let directory = try FixtureDirectory()
            let engine = try makeEngine()
            try engine.load([try makeLevel(directory, "a", seconds: 1, level: 0.5, rate: rate)], playing: true)
            try engine.start()
            let output: [Float] = try engine.renderOffline(frameCount: 50_000)[0]
            XCTAssertLessThan(largestStep(output), 0.002, "\(rate)")
            assertLevel(output[1_200..<46_800], 0.5, "\(rate): whole inside")
            assertHealthy(engine)
        }
    }

    /// No cut, a cut that ends after the file and a cut that begins after it are the file itself, sample for sample.
    func testAnUncutTrackIsUntouched() throws {
        let directory = try FixtureDirectory()
        let file = try makeNoise(directory, "a", seconds: 2, seed: 2)
        for trim in [TrackTrim.whole, TrackTrim(startMs: nil, endMs: 10_000), TrackTrim(startMs: 5_000, endMs: 9_000)] {
            let engine = try makeEngine()
            try engine.load([PlaybackEngine.Source(url: file.url, trim: trim)], playing: true)
            try engine.start()
            XCTAssertEqual(engine.tracks[0].startFrame, 0)
            XCTAssertEqual(engine.tracks[0].frameCount, 96_000)
            let output: [[Float]] = try engine.renderOffline(frameCount: 96_000)
            assertBitExact(output[0][...], file.pcm[0][...], "\(trim), left")
            assertBitExact(output[1][...], file.pcm[1][...], "\(trim), right")
            assertHealthy(engine)
        }

        // Only the edge that is really cut fades.
        let engine = try makeEngine()
        let long = PlaybackEngine.Source(url: file.url, trim: TrackTrim(startMs: 500, endMs: 10_000))
        try engine.load([long], playing: true)
        try engine.start()
        let output: [Float] = try engine.renderOffline(frameCount: 72_000)[0]
        let expected: [Float] = Fixtures.cut(file.pcm[0], to: 24_000..<96_000, rate: 48_000)
        assertEqualSamples(output[...], expected[...], "to the end of the file")
        XCTAssertEqual(output[71_999], file.pcm[0][95_999])
    }

    func testPositionsCountFromTheCut() throws {
        let directory = try FixtureDirectory()
        let file = try makeNoise(directory, "a", seconds: 6, seed: 3)
        let expected: [Float] = Fixtures.cut(file.pcm[0], to: 72_000..<216_000, rate: 48_000)
        let engine = try makeEngine()
        let source = PlaybackEngine.Source(url: file.url, trim: TrackTrim(startMs: 1_500, endMs: 4_500))
        try engine.load([source], startSeconds: 1, playing: true)
        XCTAssertEqual(engine.currentTime, 1, accuracy: 1e-9)
        try engine.start()
        let first: [Float] = try engine.renderOffline(frameCount: 24_000)[0]
        assertEqualSamples(first[...], expected[48_000..<72_000], "from one second into the cut")

        // After the 3 ms fade out and the 3 ms fade in of a jump (`testSeekLandsBitExactAfterTheDeclick`).
        let fade = 144
        for seconds in [2.0, 0.0] {
            engine.seek(toSeconds: seconds)
            XCTAssertEqual(engine.currentTime, seconds, accuracy: 1e-9)
            let output: [Float] = try engine.renderOffline(frameCount: 8_000)[0]
            let target = Int(seconds * 48_000)
            assertEqualSamples(
                output[(fade + 150)...], expected[(target + 150)..<(target + 8_000 - fade)], "seek to \(seconds)")
        }
        engine.seek(toSeconds: 5)
        XCTAssertEqual(engine.currentTime, 3, accuracy: 1e-9, "the end of the cut, not of the file")
        engine.seek(toSeconds: -1)
        XCTAssertEqual(engine.currentTime, 0, accuracy: 1e-9)
        assertHealthy(engine)
    }

    /// The decoder of a compressed file must begin at the frame it is asked for.
    func testACompressedFileIsCutAtTheRightFrame() throws {
        let rate = 44_100.0
        let count = Int(4 * rate)
        let directory = try FixtureDirectory()
        let chord: [[Float]] = [
            Fixtures.chord(rate: rate, count: count, seed: 0), Fixtures.chord(rate: rate, count: count, seed: 0.5),
        ]
        let aac: URL = directory.file("aac.m4a")
        try Fixtures.writeAAC(chord, sampleRate: rate, to: aac)
        let alac: URL = directory.file("alac.m4a")
        try Fixtures.writeALAC(chord, sampleRate: rate, to: alac)
        let flac: URL = directory.file("flac.flac")
        let integers: [[Int16]] = chord.map { (samples: [Float]) -> [Int16] in
            samples.map { (sample: Float) -> Int16 in Int16(sample * 32_767) }
        }
        try Data(try XCTUnwrap(FLACWriter.build(channels: integers))).write(to: flac)

        // Places inside a packet of every codec (AAC 1024 frames, FLAC and ALAC 4096).
        let trim = TrackTrim(startMs: 1_234, endMs: 3_456)
        for (name, url) in [("AAC", aac), ("ALAC", alac), ("FLAC", flac)] {
            let whole: [Float] = try Fixtures.decode(url)[0]
            XCTAssertEqual(whole.count, count, name)
            let engine = try makeEngine(rate: rate)
            try engine.load([PlaybackEngine.Source(url: url, trim: trim)], playing: true)
            try engine.start()
            let start: Int = engine.tracks[0].startFrame
            let range: Range<Int> = start..<(start + engine.tracks[0].frameCount)
            XCTAssertEqual(range, 54_419..<152_410, name)
            let expected: [Float] = Fixtures.cut(whole, to: range, rate: rate)
            let output: [Float] = try engine.renderOffline(frameCount: expected.count)[0]
            if name == "AAC" {
                var early: Float = 0
                var late: Float = 0
                for k in 0..<expected.count {
                    let error: Float = abs(output[k] - expected[k])
                    if k < 2_048 { early = max(early, error) } else { late = max(late, error) }
                }
                XCTAssertLessThan(late, 1e-4, "AAC in place: one frame off is about 0.01")
                XCTAssertLessThan(early, 1e-3, "AAC, first two packets: decoded with the packet before them")
            } else {
                assertEqualSamples(output[...], expected[...], name)
            }
            assertHealthy(engine)
        }
    }

    // MARK: Boundaries

    func testTwoCutTracksCrossGaplessly() throws {
        for rate in [44_100.0, 48_000.0] {
            let directory = try FixtureDirectory()
            let a = try makeNoise(directory, "a", seconds: 2, seed: 4, rate: rate)
            let b = try makeNoise(directory, "b", seconds: 2, seed: 5, rate: rate)
            let engine = try makeEngine(rate: rate)
            let log = TrimLog(engine)
            let sources: [PlaybackEngine.Source] = [
                PlaybackEngine.Source(url: a.url, trim: TrackTrim(startMs: 500, endMs: 1_500)),
                PlaybackEngine.Source(url: b.url, trim: TrackTrim(startMs: 700, endMs: 1_700)),
            ]
            try engine.load(sources, playing: true)
            try engine.start()
            let second = Int(rate)
            let output: [[Float]] = try engine.renderOffline(frameCount: 2 * second + 2_000)
            let fromA = Int(0.5 * rate)
            let fromB = Int((0.7 * rate).rounded())
            for channel in 0..<2 {
                let expected: [Float] = Fixtures.cut(a.pcm[channel], to: fromA..<(fromA + second), rate: rate)
                    + Fixtures.cut(b.pcm[channel], to: fromB..<(fromB + second), rate: rate)
                assertEqualSamples(output[channel][0..<(2 * second)], expected[...], "\(rate), channel \(channel)")
                XCTAssertTrue(output[channel][(2 * second)...].allSatisfy { $0 == 0 }, "then silence")
            }
            XCTAssertEqual(log.changes, [engine.tracks[1].id])
            XCTAssertEqual(log.ends, 1)
            assertHealthy(engine)
        }
    }

    func testCutTracksCrossBetweenSampleRates() throws {
        for (rateA, rateB) in [(44_100.0, 48_000.0), (48_000.0, 44_100.0), (44_100.0, 44_100.0)] {
            let directory = try FixtureDirectory()
            let a: PlaybackEngine.Source = try makeLevel(directory, "a", seconds: 1, level: 0.3, rate: rateA)
            let b: PlaybackEngine.Source = try makeLevel(directory, "b", seconds: 1, level: 0.2, rate: rateB)
            let engine = try makeEngine()
            try engine.load([a, b], playing: true)
            try engine.start()
            let output: [Float] = try engine.renderOffline(frameCount: 72_000)[0]
            let rates: String = "\(rateA) -> \(rateB)"
            XCTAssertLessThan(largestStep(output), 0.002, rates)
            XCTAssertLessThan(peak(output), 0.301, "\(rates): nothing from outside the cuts")
            assertLevel(output[1_200..<46_800], 0.3, "\(rates): A")
            XCTAssertLessThan(abs(output[48_000]), 0.01, "\(rates): the edges meet in silence, on time")
            assertLevel(output[49_200...], 0.2, "\(rates): B")
            XCTAssertEqual(engine.currentIndex, 1)
            XCTAssertEqual(engine.currentTime, 0.5, accuracy: 1e-4)
            assertHealthy(engine)
        }
    }

    func testRepeatOneLoopsTheCut() throws {
        let directory = try FixtureDirectory()
        let file = try makeNoise(directory, "a", seconds: 3, seed: 6)
        let engine = try makeEngine()
        let log = TrimLog(engine)
        let source = PlaybackEngine.Source(url: file.url, trim: TrackTrim(startMs: 1_000, endMs: 2_000))
        try engine.load([source], repeatAll: true, playing: true)
        try engine.start()
        let output: [[Float]] = try engine.renderOffline(frameCount: 120_000)
        for channel in 0..<2 {
            let turn: [Float] = Fixtures.cut(file.pcm[channel], to: 48_000..<96_000, rate: 48_000)
            let expected: [Float] = turn + turn + Array(turn[0..<24_000])
            assertEqualSamples(output[channel][...], expected[...], "channel \(channel)")
        }
        XCTAssertEqual(log.changes, [])
        XCTAssertEqual(log.ends, 0)
        XCTAssertEqual(engine.currentTime, 0.5, accuracy: 1e-6)
        assertHealthy(engine)

        // Read between its frames, so that the guards of the loop are heard.
        let between = try makeEngine()
        try between.load(
            [try makeLevel(directory, "level", seconds: 1, level: 0.3, rate: 44_100)], repeatAll: true, playing: true)
        try between.start()
        let loop: [Float] = try between.renderOffline(frameCount: 120_000)[0]
        XCTAssertLessThan(largestStep(loop), 0.002)
        XCTAssertLessThan(peak(loop), 0.301)
        assertHealthy(between)
    }

    /// The hand takes the record back over the start of a cut track, into the cut end of the one before, and forward again.
    func testTheHandCrossesTheCutEdgesBothWays() throws {
        for (rateA, rateB) in [(48_000.0, 48_000.0), (44_100.0, 48_000.0), (48_000.0, 44_100.0)] {
            let directory = try FixtureDirectory()
            let a: PlaybackEngine.Source = try makeLevel(directory, "a", seconds: 2, level: 0.3, rate: rateA)
            let b: PlaybackEngine.Source = try makeLevel(directory, "b", seconds: 2, level: 0.2, rate: rateB)
            let rates: String = "\(rateA) -> \(rateB)"
            let engine = try makeEngine()
            let log = TrimLog(engine)
            try engine.load([a, b], startSeconds: 1.5, playing: true)
            try engine.start()
            let ids: [UInt64] = engine.tracks.map(\.id)
            var output: [Float] = try engine.renderOffline(frameCount: 38_400)[0]
            XCTAssertEqual(engine.currentTrack?.id, ids[1], rates)

            // 0.6 s back in 0.6 s, from 0.3 s into B; a turn is 1.8 s.
            engine.controller.begin(angle: 0, timestamp: 1_000)
            let steps = 36
            let angle: Double = -2 * Double.pi * (0.6 / 1.8) / Double(steps)
            for k in 1...steps {
                engine.controller.move(deltaAngle: angle, timestamp: 1_000 + Double(k) / 60)
                output += try engine.renderOffline(frameCount: 800)[0]
            }
            output += try engine.renderOffline(frameCount: 4_800)[0]
            XCTAssertEqual(engine.currentTrack?.id, ids[0], rates)
            XCTAssertEqual(engine.currentTime, 1.7, accuracy: 0.05, "\(rates): counted from A's cut")
            XCTAssertEqual(output[output.count - 1], 0.3, accuracy: 1e-5, rates)

            engine.controller.end(angularVelocity: 0, timestamp: 1_001)
            output += try engine.renderOffline(frameCount: 48_000)[0]
            XCTAssertEqual(log.changes, [ids[1], ids[0], ids[1]], rates)
            XCTAssertEqual(output[output.count - 1], 0.2, accuracy: 1e-5, rates)
            XCTAssertLessThan(peak(output), 0.301, "\(rates): nothing from outside the cuts")
            XCTAssertLessThan(largestStep(output, before: 0.3), 0.005, rates)
            assertHealthy(engine)
        }
    }

    func testTheCrossfadeRunsFromTheCutEndIntoTheCutStart() throws {
        let directory = try FixtureDirectory()
        let a: PlaybackEngine.Source = try makeLevel(directory, "a", seconds: 4, level: 0.3)
        let b: PlaybackEngine.Source = try makeLevel(directory, "b", seconds: 4, level: 0.2)
        let engine = try makeEngine()
        let log = TrimLog(engine)
        engine.setCrossfade(seconds: 1)
        try engine.load([a, b], startSeconds: 2.5, playing: true)
        try engine.start()
        let output: [Float] = try engine.renderOffline(frameCount: 120_000)[0]

        /// The fade of a cut edge, by the distance from it.
        func edge(_ distance: Int) -> Double {
            let x: Double = min(max(Double(distance) / 960, 0), 1)
            return x * x * (3 - 2 * x)
        }
        var worst = 0.0
        for (n, sample) in output.enumerated() {
            let frameA: Int = 120_000 + n
            let frameB: Int = frameA - 144_000
            let x: Double = min(max(Double(frameB) / 48_000, 0), 1)
            let power: Double = x * x * (3 - 2 * x)
            let partA: Double = 0.3 * edge(191_999 - frameA) * (1 - power).squareRoot()
            let partB: Double = 0.2 * edge(frameB) * power.squareRoot()
            worst = max(worst, abs(Double(sample) - partA - partB))
        }
        XCTAssertLessThan(worst, 1e-5)
        XCTAssertEqual(log.changes, [engine.tracks[1].id])
        XCTAssertEqual(engine.currentTime, 2, accuracy: 1e-6)
        XCTAssertEqual(engine.statistics.fadesCompleted, 1)
        XCTAssertEqual(engine.statistics.fadesSkipped, 0)
        assertHealthy(engine)
    }

    // MARK: The queue

    func testTheSameFileWithAnotherCutIsAnotherTrack() throws {
        let directory = try FixtureDirectory()
        let file = try makeNoise(directory, "a", seconds: 4, seed: 7)
        func source(_ start: Int, _ end: Int) -> PlaybackEngine.Source {
            PlaybackEngine.Source(url: file.url, trim: TrackTrim(startMs: start, endMs: end))
        }
        let engine = try makeEngine()
        let log = TrimLog(engine)
        try engine.load([source(500, 1_500)], playing: true)
        try engine.start()
        let current: UInt64 = engine.tracks[0].id
        var output: [Float] = try engine.renderOffline(frameCount: 10_000)[0]

        let first: [PlaybackEngine.Track] = try engine.setUpcoming(
            after: current, sources: [source(2_000, 3_000)], loopCurrent: false)
        XCTAssertNotEqual(first.map(\.id), [current])
        output += try engine.renderOffline(frameCount: 10_000)[0]
        let same: [PlaybackEngine.Track] = try engine.setUpcoming(
            after: current, sources: [source(2_000, 3_000)], loopCurrent: false)
        XCTAssertEqual(same, first, "the same file and the same cut are kept")
        let other: [PlaybackEngine.Track] = try engine.setUpcoming(
            after: current, sources: [source(2_500, 3_500)], loopCurrent: false)
        XCTAssertNotEqual(other.map(\.id), first.map(\.id), "another cut: a new track")
        XCTAssertEqual(other.first?.startFrame, 120_000)

        output += try engine.renderOffline(frameCount: 76_000)[0]
        let expected: [Float] = Fixtures.cut(file.pcm[0], to: 24_000..<72_000, rate: 48_000)
            + Fixtures.cut(file.pcm[0], to: 120_000..<168_000, rate: 48_000)
        assertEqualSamples(output[...], expected[...], "the first part, then the last one")
        XCTAssertEqual(log.changes, other.map(\.id))
        assertHealthy(engine)
    }

    /// The track before was cut while this one plays: the app lets it go, without a trace in the sound.
    func testTheTrackBeforeCanLeave() throws {
        let directory = try FixtureDirectory()
        let a = try makeNoise(directory, "a", seconds: 1, seed: 7)
        let b = try makeNoise(directory, "b", seconds: 2, seed: 8)
        let c = try makeNoise(directory, "c", seconds: 1, seed: 9)
        let engine = try makeEngine()
        let log = TrimLog(engine)
        try engine.load([a.url, b.url, c.url], playing: true)
        try engine.start()
        var output: [Float] = try engine.renderOffline(frameCount: 72_000)[0]
        let playing: UInt64 = engine.tracks[1].id
        let last: UInt64 = engine.tracks[2].id
        XCTAssertEqual(log.changes, [playing])
        try engine.setUpcoming(
            after: playing, sources: [PlaybackEngine.Source(url: c.url)], loopCurrent: false, keepsPrevious: false)
        XCTAssertEqual(engine.tracks.map(\.id), [playing, last], "the next one is kept")
        output += try engine.renderOffline(frameCount: 100_000)[0]
        let whole: [Float] = a.pcm[0] + b.pcm[0] + c.pcm[0]
        assertEqualSamples(output[...], whole[..<172_000], "gapless as ever")
        XCTAssertEqual(log.changes, [playing, last])
        assertHealthy(engine)
    }

    /// The tail guard was made from the faded start of the cut; the whole file begins at full level.
    func testAGuardOfAnotherCutIsNotReused() throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("level.caf")
        try Fixtures.writePCM([[Float](repeating: 0.2, count: 88_200)], sampleRate: 44_100, to: url)
        let engine = try makeEngine()
        let cut = PlaybackEngine.Source(url: url, trim: TrackTrim(startMs: 500, endMs: nil))
        try engine.load([PlaybackEngine.Source(url: url), cut], startSeconds: 1, playing: true)
        try engine.start()
        var output: [Float] = try engine.renderOffline(frameCount: 24_000)[0]
        try engine.setUpcoming(after: engine.tracks[0].id, urls: [url], loopCurrent: false)
        output += try engine.renderOffline(frameCount: 48_000)[0]
        XCTAssertEqual(engine.currentIndex, 1)
        assertLevel(output[...], 0.2, "across the boundary")
        assertHealthy(engine)
    }
}
