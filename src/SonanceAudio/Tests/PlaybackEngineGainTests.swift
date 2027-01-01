import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import SonanceDSP
import XCTest

// Slice 7.4: a gain per track (ADR 0050 #1, #2, back with ADR 0067), applied by the decoder. Offline manual rendering, synchronous feeding.
// Noise tracks check exact samples; tracks of a constant level, chosen so that level x gain is the same on both sides
// of a boundary, show any frame that carries the wrong gain, guard frames included.

@MainActor
final class PlaybackEngineGainTests: XCTestCase {
    private static let rate = 48_000.0

    private func makeEngine() throws -> PlaybackEngine {
        let configuration = PlaybackEngine.Configuration(
            outputSampleRate: Self.rate, manualRendering: true, maximumFrameCount: 1_024, synchronousFeeding: true,
            managesAudioSession: false)
        return try PlaybackEngine(configuration: configuration)
    }

    /// A stereo noise track at 48 kHz (32-bit float: the file holds the samples as they are).
    private func makeNoise(
        _ directory: FixtureDirectory, _ name: String, frames: Int, seed: UInt64
    ) throws -> (url: URL, pcm: [[Float]]) {
        let url: URL = directory.file("\(name).caf")
        let pcm: [[Float]] = [
            Fixtures.noise(count: frames, seed: seed), Fixtures.noise(count: frames, seed: seed + 100),
        ]
        try Fixtures.writePCM(pcm, sampleRate: Self.rate, to: url)
        return (url, pcm)
    }

    /// A mono track of one constant level.
    private func makeLevel(
        _ directory: FixtureDirectory, _ name: String, seconds: Double, level: Float, rate: Double
    ) throws -> URL {
        let url: URL = directory.file("\(name).caf")
        let samples = [Float](repeating: level, count: Int((seconds * rate).rounded()))
        try Fixtures.writePCM([samples], sampleRate: rate, to: url)
        return url
    }

    /// `urls` with their gains by position; a missing one is 1.
    private func sources(_ urls: [URL], _ gains: [Float]) -> [PlaybackEngine.Source] {
        urls.enumerated().map { (place: Int, url: URL) -> PlaybackEngine.Source in
            PlaybackEngine.Source(url: url, gain: gains.indices.contains(place) ? gains[place] : 1)
        }
    }

    private func scaled(_ samples: [Float], _ gain: Float) -> [Float] {
        samples.map { (sample: Float) -> Float in sample * gain }
    }

    private func frames(_ seconds: Double) -> Int { Int((seconds * Self.rate).rounded()) }

    private func assertConstant(
        _ samples: [Float], _ level: Float, _ message: String, file: StaticString = #filePath, line: UInt = #line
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

    // MARK: Exact samples

    func testGainOneAndUnusableGainsAreBitExact() throws {
        let directory = try FixtureDirectory()
        let a = try makeNoise(directory, "a", frames: 30_011, seed: 1)
        let b = try makeNoise(directory, "b", frames: 20_023, seed: 2)
        let choices: [[Float]] = [
            [], [1, 1], [Float.nan, Float.infinity], [0, -2], [-Float.infinity],
        ]
        for gains in choices {
            let engine = try makeEngine()
            try engine.load(sources([a.url, b.url], gains), playing: true)
            XCTAssertEqual(engine.tracks.map(\.gain), [1, 1])
            try engine.start()
            let output: [[Float]] = try engine.renderOffline(frameCount: 30_011 + 20_023)
            for channel in 0..<2 {
                let expected: [Float] = a.pcm[channel] + b.pcm[channel]
                assertBitExact(output[channel][...], expected[...], "gains \(gains), channel \(channel)")
            }
            assertHealthy(engine)
        }
    }

    func testEachTrackPlaysWithItsOwnGainUpToTheBoundary() throws {
        let directory = try FixtureDirectory()
        let a = try makeNoise(directory, "a", frames: 30_011, seed: 3)
        let b = try makeNoise(directory, "b", frames: 20_023, seed: 4)
        let c = try makeNoise(directory, "c", frames: 10_007, seed: 5)
        let engine = try makeEngine()
        try engine.load(sources([a.url, b.url, c.url], [0.37, 1.7]), playing: true)  // C: missing, so 1
        XCTAssertEqual(engine.tracks.map(\.gain), [0.37, 1.7, 1])
        try engine.start()
        let output: [[Float]] = try engine.renderOffline(frameCount: 30_011 + 20_023 + 10_007)
        for channel in 0..<2 {
            let expected: [Float] = scaled(a.pcm[channel], 0.37) + scaled(b.pcm[channel], 1.7) + c.pcm[channel]
            assertBitExact(output[channel][...], expected[...], "channel \(channel)")
        }
        assertHealthy(engine)
    }

    // MARK: setUpcoming

    func testAnotherGainReplacesTheFollowingTrackAndNeverTheCurrentOne() throws {
        let directory = try FixtureDirectory()
        let a = try makeNoise(directory, "a", frames: 40_000, seed: 6)
        let b = try makeNoise(directory, "b", frames: 20_000, seed: 7)
        let engine = try makeEngine()
        try engine.load(sources([a.url, b.url], [0.5, 0.5]), playing: true)
        try engine.start()
        let ids: [UInt64] = engine.tracks.map(\.id)
        var output: [[Float]] = try engine.renderOffline(frameCount: 10_000)

        let same = try engine.setUpcoming(after: ids[0], sources: sources([b.url], [0.5]), loopCurrent: false)
        XCTAssertEqual(same.map(\.id), [ids[1]], "same file, same gain: kept")

        let other = try engine.setUpcoming(after: ids[0], sources: sources([b.url], [0.8]), loopCurrent: false)
        XCTAssertEqual(other.map(\.gain), [0.8])
        XCTAssertNotEqual(other.first?.id, ids[1], "another gain: a new track")
        XCTAssertEqual(engine.tracks.map(\.gain), [0.5, 0.8])
        XCTAssertEqual(engine.currentTrack?.id, ids[0])

        let rest: [[Float]] = try engine.renderOffline(frameCount: 50_000)
        for channel in 0..<2 {
            output[channel] += rest[channel]
            let expected: [Float] = scaled(a.pcm[channel], 0.5) + scaled(b.pcm[channel], 0.8)
            assertBitExact(output[channel][...], expected[...], "channel \(channel)")
        }
        assertHealthy(engine)
    }

    func testWithoutGainsAFollowingTrackWithOneIsReplaced() throws {
        let directory = try FixtureDirectory()
        let a = try makeNoise(directory, "a", frames: 20_000, seed: 8)
        let b = try makeNoise(directory, "b", frames: 20_000, seed: 9)
        let engine = try makeEngine()
        try engine.load(sources([a.url, b.url], [0.5, 0.5]), playing: true)
        try engine.start()
        let aID: UInt64 = engine.tracks[0].id
        try engine.setUpcoming(after: aID, urls: [b.url], loopCurrent: false)
        XCTAssertEqual(engine.tracks.map(\.gain), [0.5, 1])
    }

    func testRepeatOneKeepsTheGain() throws {
        let directory = try FixtureDirectory()
        let a = try makeNoise(directory, "a", frames: 20_000, seed: 10)
        let engine = try makeEngine()
        try engine.load(sources([a.url], [0.6]), playing: true)
        try engine.start()
        try engine.setUpcoming(after: engine.tracks[0].id, sources: sources([], []), loopCurrent: true)
        XCTAssertEqual(engine.tracks.map(\.gain), [0.6])
        let output: [[Float]] = try engine.renderOffline(frameCount: 40_000)
        let once: [Float] = scaled(a.pcm[0], 0.6)
        assertBitExact(output[0][...], (once + once)[...], "twice, at its gain")
        assertHealthy(engine)
    }

    // MARK: Guard frames

    /// 0.4 x 0.5 and 0.1 x 2 are both 0.2. A 44.1 kHz track in a 48 kHz engine is read between its frames, so the
    /// frames around the boundary come from the guards: with another gain there they would leave 0.2.
    func testGuardFramesCarryTheirOwnTracksGain() throws {
        for (rateA, rateB) in [(44_100.0, 44_100.0), (44_100.0, 48_000.0), (48_000.0, 44_100.0)] {
            let directory = try FixtureDirectory()
            let a: URL = try makeLevel(directory, "a", seconds: 3, level: 0.4, rate: rateA)
            let b: URL = try makeLevel(directory, "b", seconds: 3, level: 0.1, rate: rateB)
            let engine = try makeEngine()
            try engine.load(sources([a, b], [0.5, 2]), startSeconds: 2.5, playing: true)
            try engine.start()
            let bID: UInt64 = engine.tracks[1].id
            var output: [Float] = try engine.renderOffline(frameCount: frames(0.8))[0]
            XCTAssertEqual(engine.currentTrack?.id, bID)

            // The hand takes the record back over the boundary, then lets it run forward again.
            engine.controller.begin(angle: 0, timestamp: 1_000)
            let steps = 36
            let angle: Double = -2 * Double.pi * (0.6 / 1.8) / Double(steps)  // 0.6 s in all; a turn is 1.8 s
            for k in 1...steps {
                engine.controller.move(deltaAngle: angle, timestamp: 1_000 + Double(k) / 60)
                output += try engine.renderOffline(frameCount: 800)[0]
            }
            output += try engine.renderOffline(frameCount: 4_800)[0]
            XCTAssertEqual(engine.currentIndex, 0, "back in the first track")
            engine.controller.end(angularVelocity: 0, timestamp: 1_001)
            output += try engine.renderOffline(frameCount: frames(1.5))[0]
            XCTAssertEqual(engine.currentTrack?.id, bID, "and forward again")

            assertConstant(output, 0.2, "\(rateA) -> \(rateB)")
            assertHealthy(engine)
        }
    }

    /// The current window was decoded with the next track's head at the old gain as its tail guard.
    func testAGuardMadeWithTheOldGainIsNotReused() throws {
        let directory = try FixtureDirectory()
        let a: URL = try makeLevel(directory, "a", seconds: 3, level: 0.4, rate: 44_100)
        let b: URL = try makeLevel(directory, "b", seconds: 3, level: 0.1, rate: 44_100)
        let engine = try makeEngine()
        try engine.load(sources([a, b], [0.5, 1]), startSeconds: 2, playing: true)
        try engine.start()
        var output: [Float] = try engine.renderOffline(frameCount: frames(0.5))[0]
        try engine.setUpcoming(after: engine.tracks[0].id, sources: sources([b], [2]), loopCurrent: false)
        output += try engine.renderOffline(frameCount: frames(1))[0]
        XCTAssertEqual(engine.currentIndex, 1)
        assertConstant(output, 0.2, "across the boundary")
        assertHealthy(engine)
    }

    /// The cut's fade and the gain meet in the same place (ADR 0064, 0067).
    func testACutTrackCarriesItsGain() throws {
        let directory = try FixtureDirectory()
        let file = try makeNoise(directory, "a", frames: 15 * 48_000, seed: 11)
        let engine = try makeEngine()
        let trim = TrackTrim(startMs: 1_000, endMs: 13_000)
        try engine.load([PlaybackEngine.Source(url: file.url, trim: trim, gain: 0.5)], startSeconds: 1, playing: true)
        try engine.start()
        let output: [[Float]] = try engine.renderOffline(frameCount: 48_000)
        for channel in 0..<2 {
            // Away from the faded edges: second 2 of the file is second 1 of the track.
            assertBitExact(
                output[channel][...], scaled(Array(file.pcm[channel][96_000..<144_000]), 0.5)[...], "channel \(channel)")
        }
        assertHealthy(engine)
    }

    // MARK: Crossfade

    func testACrossfadeMixesTheTwoGains() throws {
        let directory = try FixtureDirectory()
        let a: URL = try makeLevel(directory, "a", seconds: 3, level: 0.4, rate: Self.rate)
        let b: URL = try makeLevel(directory, "b", seconds: 3, level: 0.1, rate: Self.rate)
        let engine = try makeEngine()
        engine.setCrossfade(seconds: 1)
        try engine.load(sources([a, b], [0.5, 3]), startSeconds: 1.5, playing: true)
        try engine.start()
        // A alone at 0.2, the fade from 0.5 to 1.5 s, then B alone at 0.3.
        let output: [Float] = try engine.renderOffline(frameCount: frames(2))[0]
        var worst: Double = 0
        for (n, sample) in output.enumerated() {
            let x: Double = min(max(Double(n) / Self.rate - 0.5, 0), 1)
            let power: Double = x * x * (3 - 2 * x)  // the equal-power law of ADR 0040
            let expected: Double = 0.2 * (1 - power).squareRoot() + 0.3 * power.squareRoot()
            worst = max(worst, abs(Double(sample) - expected))
        }
        XCTAssertLessThan(worst, 1e-6)
        XCTAssertEqual(engine.statistics.fadesCompleted, 1)
        assertHealthy(engine)
    }
}
