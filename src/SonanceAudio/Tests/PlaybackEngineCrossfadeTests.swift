import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import SonanceDSP
import XCTest

// Slice 5.3b: the crossfade through the engine (ADR 0040 #3-#9), offline. Most tracks are a constant level each, so
// that every output sample says how loud each track is at that moment.

/// Records the track events of one engine.
@MainActor
private final class FadeLog {
    var changes: [UInt64] = []
    var ends = 0

    init(_ engine: PlaybackEngine) {
        engine.onTrackChange = { (track: PlaybackEngine.Track) in self.changes.append(track.id) }
        engine.onQueueEnd = { self.ends += 1 }
    }
}

@MainActor
final class PlaybackEngineCrossfadeTests: XCTestCase {
    private static let rate = 48_000.0
    /// Levels of the tracks A, B, C: together below the limiter's ceiling.
    private static let levelA: Float = 0.3
    private static let levelB: Float = 0.2
    private static let levelC: Float = 0.4

    private func makeEngine(
        _ edit: (inout PlaybackEngine.Configuration) -> Void = { _ in }
    ) throws -> PlaybackEngine {
        var configuration = PlaybackEngine.Configuration(
            outputSampleRate: Self.rate, manualRendering: true, maximumFrameCount: 1_024, synchronousFeeding: true,
            managesAudioSession: false)
        edit(&configuration)
        return try PlaybackEngine(configuration: configuration)
    }

    /// 4 s windows: the fade's windows must be decoded on the way and compete for the three slots.
    private static func smallWindows(_ configuration: inout PlaybackEngine.Configuration) {
        configuration.windowSeconds = 4
        configuration.behindSeconds = 1
        configuration.refillAheadSeconds = 1.5
        configuration.refillBehindSeconds = 0.5
        configuration.keepPreviousSeconds = 1
        configuration.slotCapacityFrames = Int(4 * rate)
    }

    /// A mono track of one constant level.
    private func makeLevel(
        _ directory: FixtureDirectory, _ name: String, seconds: Double, level: Float, rate: Double = 48_000
    ) throws -> URL {
        let url: URL = directory.file("\(name).caf")
        let samples = [Float](repeating: level, count: Int((seconds * rate).rounded()))
        try Fixtures.writePCM([samples], sampleRate: rate, to: url)
        return url
    }

    /// A, B and C, `seconds` long each.
    private func makeLevels(_ directory: FixtureDirectory, seconds: Double) throws -> [URL] {
        [
            try makeLevel(directory, "a", seconds: seconds, level: Self.levelA),
            try makeLevel(directory, "b", seconds: seconds, level: Self.levelB),
            try makeLevel(directory, "c", seconds: seconds, level: Self.levelC),
        ]
    }

    private func frames(_ seconds: Double) -> Int { Int((seconds * Self.rate).rounded()) }

    /// The equal-power law, written out again: powers 1 - s and s, with s = 3x^2 - 2x^3.
    private func mix(_ from: Float, _ to: Float, _ progress: Double) -> Double {
        let x: Double = min(max(progress, 0), 1)
        let power: Double = x * x * (3 - 2 * x)
        return Double(from) * (1 - power).squareRoot() + Double(to) * power.squareRoot()
    }

    private func largestStep(_ samples: [Float]) -> Float {
        var step: Float = 0
        for k in 1..<samples.count { step = max(step, abs(samples[k] - samples[k - 1])) }
        return step
    }

    private func assertLevel(
        _ samples: ArraySlice<Float>, _ level: Float, _ message: String, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let wrong: Int? = samples.firstIndex { abs($0 - level) > 1e-6 }
        if let wrong {
            XCTFail("\(message): \(samples[wrong]) at \(wrong), expected \(level)", file: file, line: line)
        }
    }

    private func assertHealthy(_ engine: PlaybackEngine, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "starved", file: file, line: line)
        XCTAssertEqual(engine.statistics.limitedFrames, 0, "limited", file: file, line: line)
        XCTAssertEqual(engine.decodeFailures, 0, "decode failures", file: file, line: line)
    }

    /// Moves the record by `seconds` of audio in `duration` seconds with 60 Hz touches, then holds it still for 0.1 s.
    private func scratch(
        _ engine: PlaybackEngine, by seconds: Double, during duration: Double, at timestamp: Double
    ) throws -> [Float] {
        let steps = Int((duration * 60).rounded())
        // One turn is 1.8 s at 33 1/3 rpm.
        let angle: Double = 2 * Double.pi * (seconds / 1.8) / Double(steps)
        var output: [Float] = []
        engine.controller.begin(angle: 0, timestamp: timestamp)
        for k in 1...steps {
            engine.controller.move(deltaAngle: angle, timestamp: timestamp + Double(k) / 60)
            output += try engine.renderOffline(frameCount: 800)[0]
        }
        output += try engine.renderOffline(frameCount: 4_800)[0]
        return output
    }

    // MARK: Playing through

    func testFullFadesOfThreeAndTwelveSecondsFollowTheGains() throws {
        for (fade, length) in [(3.0, 7.0), (12.0, 25.0)] {
            let directory = try FixtureDirectory()
            let a: URL = try makeLevel(directory, "a", seconds: length, level: Self.levelA)
            let b: URL = try makeLevel(directory, "b", seconds: length, level: Self.levelB)
            let engine = try makeEngine()
            let log = FadeLog(engine)
            engine.setCrossfade(seconds: fade)  // on a stopped engine
            let zone: Double = length - fade
            try engine.load([a, b], startSeconds: zone - 0.5, playing: true)
            try engine.start()
            let bID: UInt64 = engine.tracks[1].id

            // To a little after the middle.
            let half: Int = frames(0.5 + fade / 2)
            var output: [Float] = try engine.renderOffline(frameCount: half - 1_000)[0]
            XCTAssertEqual(log.changes, [])
            XCTAssertEqual(engine.currentIndex, 0)
            output += try engine.renderOffline(frameCount: 2_000)[0]
            XCTAssertEqual(log.changes, [bID], "the track changes in the middle")
            XCTAssertEqual(engine.currentTime, fade / 2 + 1_000 / Self.rate, accuracy: 1e-6)
            XCTAssertEqual(engine.currentDuration, length, accuracy: 1e-9)
            XCTAssertEqual(engine.statistics.fadesCompleted, 0)
            output += try engine.renderOffline(frameCount: frames(fade / 2 + 0.5) - 1_000)[0]

            var worst = 0.0
            for (n, sample) in output.enumerated() {
                let progress: Double = (Double(n) / Self.rate - 0.5) / fade
                worst = max(worst, abs(Double(sample) - mix(Self.levelA, Self.levelB, progress)))
            }
            XCTAssertLessThan(worst, 1e-6, "\(fade) s")
            XCTAssertEqual(engine.statistics.fadesCompleted, 1)
            XCTAssertEqual(engine.statistics.fadesSkipped, 0)
            XCTAssertEqual(engine.statistics.fadesAbandoned, 0)
            XCTAssertEqual(log.changes, [bID])
            assertHealthy(engine)
            engine.resetStatistics()
            XCTAssertEqual(engine.statistics.fadesCompleted, 0)
        }
    }

    func testFadesBetweenSampleRatesKeepBothTracksInTime() throws {
        for (rateA, rateB) in [(44_100.0, 48_000.0), (48_000.0, 44_100.0)] {
            let directory = try FixtureDirectory()
            let a: URL = directory.file("a.caf")
            let b: URL = directory.file("b.caf")
            try Fixtures.writePCM(
                [Fixtures.tone(frequency: 440, rate: rateA, count: Int(3 * rateA), amplitude: 0.3)],
                sampleRate: rateA, to: a)
            try Fixtures.writePCM(
                [Fixtures.tone(frequency: 660, rate: rateB, count: Int(3 * rateB), amplitude: 0.3)],
                sampleRate: rateB, to: b)
            let engine = try makeEngine()
            engine.setCrossfade(seconds: 1)
            try engine.load([a, b], startSeconds: 1, playing: true)
            try engine.start()
            // A from 1 s, the fade from 2 s to 3 s, then B alone.
            let output: [Float] = try engine.renderOffline(frameCount: frames(2.5))[0]
            var worst = 0.0
            for (n, sample) in output.enumerated() {
                let t: Double = 1 + Double(n) / Self.rate
                let toneA = Float(0.3 * sin(2 * Double.pi * 440 * t))
                let toneB = Float(0.3 * sin(2 * Double.pi * 660 * (t - 2)))
                worst = max(worst, abs(Double(sample) - mix(toneA, toneB, t - 2)))
            }
            XCTAssertLessThan(worst, 2e-3, "\(rateA) -> \(rateB)")
            XCTAssertEqual(engine.currentIndex, 1)
            XCTAssertEqual(engine.currentTime, 1.5, accuracy: 1e-4)
            XCTAssertEqual(engine.statistics.fadesCompleted, 1)
            assertHealthy(engine)
        }
    }

    /// 0.6 s tracks and the longest setting: every fade is half a track, one ends where the next one starts.
    func testVeryShortTracksFadeOverHalfTheirLengthThreeInARow() throws {
        let directory = try FixtureDirectory()
        let urls: [URL] = try makeLevels(directory, seconds: 0.6)
        let engine = try makeEngine()
        let log = FadeLog(engine)
        engine.setCrossfade(seconds: 12)
        try engine.load(urls, playing: true)
        try engine.start()
        let ids: [UInt64] = engine.tracks.map(\.id)
        let output: [Float] = try engine.renderOffline(frameCount: frames(1.19))[0]
        var worst = 0.0
        for (n, sample) in output.enumerated() {
            let t: Double = Double(n) / Self.rate
            let expected: Double = t < 0.6
                ? mix(Self.levelA, Self.levelB, (t - 0.3) / 0.3) : mix(Self.levelB, Self.levelC, (t - 0.6) / 0.3)
            worst = max(worst, abs(Double(sample) - expected))
        }
        XCTAssertLessThan(worst, 1e-6, "never three tracks together")
        XCTAssertEqual(log.changes, [ids[1], ids[2]])
        XCTAssertEqual(engine.statistics.fadesCompleted, 2)
        XCTAssertEqual(engine.statistics.fadesSkipped, 0)
        assertHealthy(engine)
    }

    func testSmallWindowsHoldEveryFade() throws {
        let directory = try FixtureDirectory()
        let engine = try makeEngine { Self.smallWindows(&$0) }
        let log = FadeLog(engine)
        engine.setCrossfade(seconds: 3)
        try engine.load(try makeLevels(directory, seconds: 8), startSeconds: 2, playing: true)
        try engine.start()
        let output: [Float] = try engine.renderOffline(frameCount: frames(13))[0]
        XCTAssertLessThan(largestStep(output), 1e-4)
        XCTAssertEqual(log.changes.count, 2)
        XCTAssertEqual(engine.statistics.fadesCompleted, 2)
        assertHealthy(engine)
    }

    /// The device path: the decoder works on its own queue.
    func testBackgroundFeedingIsReadyForTheFade() async throws {
        let directory = try FixtureDirectory()
        let engine = try makeEngine {
            Self.smallWindows(&$0)
            $0.synchronousFeeding = false
        }
        engine.setCrossfade(seconds: 2)
        try engine.load(try makeLevels(directory, seconds: 8), startSeconds: 4, playing: true)
        try engine.start()
        var waited = 0
        while engine.isWaitingForWindow && waited < 500 {
            try await Task.sleep(for: .milliseconds(4))
            waited += 1
        }
        var output: [Float] = []
        for _ in 0..<(frames(5) / 1_024) {
            output += try engine.renderOffline(frameCount: 1_024)[0]
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertLessThan(largestStep(output), 1e-3)
        XCTAssertEqual(engine.statistics.fadesCompleted, 1)
        XCTAssertEqual(engine.statistics.fadesSkipped, 0)
        assertHealthy(engine)
    }

    func testRepeatAllWrapsWithAFadeAndRepeatOneDoesNot() throws {
        let directory = try FixtureDirectory()
        let urls: [URL] = try makeLevels(directory, seconds: 4)
        let all = try makeEngine()
        let log = FadeLog(all)
        all.setCrossfade(seconds: 1)
        try all.load([urls[0], urls[1]], startIndex: 1, startSeconds: 2, repeatAll: true, playing: true)
        try all.start()
        let aID: UInt64 = all.tracks[0].id
        let output: [Float] = try all.renderOffline(frameCount: frames(3))[0]
        XCTAssertEqual(log.changes, [aID])
        XCTAssertEqual(all.statistics.fadesCompleted, 1)
        XCTAssertLessThan(largestStep(output), 1e-4)
        XCTAssertEqual(output[frames(3) - 1], Self.levelA)
        assertHealthy(all)

        let one = try makeEngine()
        let oneLog = FadeLog(one)
        one.setCrossfade(seconds: 1)
        try one.load([urls[0]], startSeconds: 2, repeatAll: true, playing: true)
        try one.start()
        let loop: [Float] = try one.renderOffline(frameCount: frames(6))[0]
        assertLevel(loop[...], Self.levelA, "repeat one: full level all the way")
        XCTAssertEqual(oneLog.changes, [])
        XCTAssertEqual(one.statistics.fadesCompleted, 0)
        XCTAssertEqual(one.statistics.fadesSkipped, 0)
        assertHealthy(one)
    }

    /// SPEC 19 #4: two tracks at full scale, in phase (+3 dB at the middle).
    func testTwoHotTracksStayBelowMinusOneDecibel() throws {
        let directory = try FixtureDirectory()
        var urls: [URL] = []
        for name in ["a", "b"] {
            let url: URL = directory.file("\(name).caf")
            try Fixtures.writePCM(
                [Fixtures.tone(frequency: 1_000, rate: Self.rate, count: frames(3), amplitude: 0.99)],
                sampleRate: Self.rate, to: url)
            urls.append(url)
        }
        let engine = try makeEngine()
        engine.setCrossfade(seconds: 1)
        try engine.load(urls, startSeconds: 1, playing: true)
        try engine.start()
        let output: [Float] = try engine.renderOffline(frameCount: frames(2.5))[0]
        func peak(_ from: Double, _ to: Double) -> Double {
            var result = 0.0
            for k in frames(from)..<frames(to) { result = max(result, Double(abs(output[k]))) }
            return result
        }
        XCTAssertGreaterThan(peak(0, 0.94), 0.98, "before the fade nothing is limited")
        XCTAssertLessThanOrEqual(peak(1, 2), pow(10, -1.0 / 20))
        XCTAssertGreaterThan(peak(1, 2), 0.85)
        XCTAssertGreaterThan(engine.statistics.limitedFrames, 1_000)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    // MARK: Changes that stay gapless

    /// The next head cannot hold the fade (4 s windows, 5 s fade): that change is gapless, bit for bit.
    func testADecoderThatIsNotReadyLeavesTheChangeGapless() throws {
        let directory = try FixtureDirectory()
        var urls: [URL] = []
        var pcm: [[Float]] = []
        for index in 0..<2 {
            let url: URL = directory.file("noise\(index).caf")
            let samples: [Float] = Fixtures.noise(count: frames(11), seed: UInt64(110 + index))
            try Fixtures.writePCM([samples], sampleRate: Self.rate, to: url)
            urls.append(url)
            pcm.append(samples)
        }
        let engine = try makeEngine { Self.smallWindows(&$0) }
        let log = FadeLog(engine)
        engine.setCrossfade(seconds: 5)
        try engine.load(urls, startSeconds: 5, playing: true)
        try engine.start()
        let output: [Float] = try engine.renderOffline(frameCount: frames(7))[0]
        let expected: [Float] = Array(pcm[0][frames(5)...]) + Array(pcm[1][0..<frames(1)])
        assertBitExact(output[...], expected[...], "A to its end, then B from its start")
        XCTAssertEqual(log.changes.count, 1)
        XCTAssertEqual(engine.statistics.fadesSkipped, 1)
        XCTAssertEqual(engine.statistics.fadesCompleted, 0)
        assertHealthy(engine)
    }

    func testASeekIntoTheZoneStaysGaplessAndASeekBeforeItFades() throws {
        let directory = try FixtureDirectory()
        let urls: [URL] = try makeLevels(directory, seconds: 4)
        let inside = try makeEngine()
        inside.setCrossfade(seconds: 1)
        try inside.load(urls, playing: true)
        try inside.start()
        _ = try inside.renderOffline(frameCount: 9_000)
        inside.seek(toSeconds: 3.5)
        let output: [Float] = try inside.renderOffline(frameCount: 30_000)[0]
        assertLevel(output[400..<24_000], Self.levelA, "A alone to its real end")
        assertLevel(output[24_200...], Self.levelB, "then B alone")
        XCTAssertEqual(inside.currentIndex, 1)
        XCTAssertEqual(inside.statistics.fadesCompleted + inside.statistics.fadesSkipped, 0)
        assertHealthy(inside)

        // Far outside the decoded window and 0.6 s before the fade: the short window of the jump grows in time.
        let long: URL = try makeLevel(directory, "long", seconds: 80, level: Self.levelA, rate: 8_000)
        let next: URL = try makeLevel(directory, "next", seconds: 20, level: Self.levelB, rate: 8_000)
        let before = try makeEngine()
        before.setCrossfade(seconds: 3)
        try before.load([long, next], playing: true)
        try before.start()
        _ = try before.renderOffline(frameCount: 9_000)
        before.seek(toSeconds: 76.4)
        let faded: [Float] = try before.renderOffline(frameCount: frames(4.5))[0]
        XCTAssertLessThan(largestStep(faded), 0.005)
        XCTAssertEqual(before.currentIndex, 1)
        XCTAssertEqual(before.statistics.fadesCompleted, 1)
        XCTAssertEqual(before.statistics.fadesSkipped, 0)
        assertHealthy(before)
    }

    // MARK: Scratching and the start of a track

    func testBackToTheStartRightAfterTheChangeStaysInTheTrack() throws {
        let directory = try FixtureDirectory()
        let urls: [URL] = try makeLevels(directory, seconds: 4)
        let engine = try makeEngine()
        let log = FadeLog(engine)
        engine.setCrossfade(seconds: 2)
        try engine.load(urls, startSeconds: 1.5, playing: true)
        try engine.start()
        _ = try engine.renderOffline(frameCount: frames(1.5) + 1_000)
        let bID: UInt64 = engine.tracks[1].id
        XCTAssertEqual(log.changes, [bID])
        XCTAssertEqual(engine.currentTime, 1 + 1_000 / Self.rate, accuracy: 1e-6)

        engine.seek(toSeconds: 0)
        let output: [Float] = try engine.renderOffline(frameCount: frames(1))[0]
        assertLevel(output[400...], Self.levelB, "B alone from its start")
        XCTAssertEqual(log.changes, [bID])
        XCTAssertEqual(engine.currentTrack?.id, bID)
        XCTAssertEqual(engine.currentTime, 1, accuracy: 0.01)
        assertHealthy(engine)
    }

    func testAScratchRewindsTheFadeAndPlaysItAgain() throws {
        let directory = try FixtureDirectory()
        let urls: [URL] = try makeLevels(directory, seconds: 4)
        let engine = try makeEngine()
        let log = FadeLog(engine)
        engine.setCrossfade(seconds: 1)
        try engine.load(urls, startSeconds: 2.5, playing: true)
        try engine.start()
        let ids: [UInt64] = engine.tracks.map(\.id)
        // The fade runs from 3 to 4 s: play to 3.6 s, then 0.9 s back, before its start.
        var output: [Float] = try engine.renderOffline(frameCount: frames(1.1))[0]
        XCTAssertEqual(log.changes, [ids[1]])
        output += try scratch(engine, by: -0.9, during: 0.6, at: 1_000)
        XCTAssertEqual(log.changes, [ids[1], ids[0]], "back in A")
        XCTAssertLessThan(engine.currentTime, 2.95)
        XCTAssertEqual(output[output.count - 1], Self.levelA, accuracy: 1e-6, "A alone again")

        engine.controller.end(angularVelocity: 0, timestamp: 1_001)
        output += try engine.renderOffline(frameCount: frames(2.5))[0]
        XCTAssertEqual(log.changes, [ids[1], ids[0], ids[1]], "and forward again")
        XCTAssertEqual(output[output.count - 1], Self.levelB, accuracy: 1e-6)
        XCTAssertLessThan(largestStep(output), 0.001)
        XCTAssertEqual(engine.statistics.fadesCompleted, 1)
        XCTAssertEqual(engine.statistics.fadesAbandoned, 0)
        assertHealthy(engine)
    }

    /// With the crossfade off a scratch over the start of a skipped-to track plays the end of the previous one, as it
    /// always did; with the crossfade on there is silence.
    func testBehindATrackStartedByHandThereIsSilence() throws {
        for fade in [0.0, 1.0] {
            let directory = try FixtureDirectory()
            let urls: [URL] = try makeLevels(directory, seconds: 4)
            let engine = try makeEngine()
            let log = FadeLog(engine)
            engine.setCrossfade(seconds: fade)
            try engine.load(urls, startSeconds: 2.5, playing: true)
            try engine.start()
            let ids: [UInt64] = engine.tracks.map(\.id)
            _ = try engine.renderOffline(frameCount: frames(0.2))
            engine.skip(to: 1)
            _ = try engine.renderOffline(frameCount: frames(0.2))
            let output: [Float] = try scratch(engine, by: -0.6, during: 0.4, at: 1_000)
            if fade > 0 {
                assertLevel(output[(output.count - 2_000)...], 0, "silence before the start")
                XCTAssertEqual(log.changes, [])
                XCTAssertEqual(engine.currentTrack?.id, ids[1])
            } else {
                assertLevel(output[(output.count - 2_000)...], Self.levelA, "the end of the previous track")
                XCTAssertEqual(log.changes, [ids[0]])
            }
            assertHealthy(engine)
        }
    }

    // MARK: The queue and the setting during a fade

    func testReplacingTheNextTrackBeforeTheMiddleFadesItOut() throws {
        let directory = try FixtureDirectory()
        let urls: [URL] = try makeLevels(directory, seconds: 4)
        let engine = try makeEngine()
        let log = FadeLog(engine)
        engine.setCrossfade(seconds: 2)
        try engine.load([urls[0], urls[1]], startSeconds: 1.5, playing: true)
        try engine.start()
        var output: [Float] = try engine.renderOffline(frameCount: frames(1))[0]
        let added = try engine.setUpcoming(after: engine.tracks[0].id, urls: [urls[2]], loopCurrent: false)
        let cID: UInt64 = try XCTUnwrap(added.first?.id)
        output += try engine.renderOffline(frameCount: frames(1.45))[0]
        XCTAssertLessThan(largestStep(output), 0.002, "no click")
        assertLevel(output[(frames(1) + 200)...], Self.levelA, "A alone at full level")
        XCTAssertEqual(engine.statistics.fadesAbandoned, 1)
        XCTAssertEqual(log.changes, [])

        // A ends where it ends, gaplessly into C.
        let rest: [Float] = try engine.renderOffline(frameCount: frames(0.5))[0]
        XCTAssertEqual(rest[rest.count - 1], Self.levelC)
        XCTAssertEqual(log.changes, [cID])
        XCTAssertEqual(engine.statistics.fadesCompleted, 0)
        assertHealthy(engine)
    }

    func testLosingThePreviousTrackAfterTheMiddleFadesItOut() throws {
        let directory = try FixtureDirectory()
        let urls: [URL] = try makeLevels(directory, seconds: 4)
        let engine = try makeEngine()
        let log = FadeLog(engine)
        engine.setCrossfade(seconds: 2)
        try engine.load([urls[0], urls[1]], startSeconds: 1.5, playing: true)
        try engine.start()
        let bID: UInt64 = engine.tracks[1].id
        var output: [Float] = try engine.renderOffline(frameCount: frames(2))[0]
        XCTAssertEqual(log.changes, [bID])
        // Repeat one: B stays alone.
        _ = try engine.setUpcoming(after: bID, urls: [], loopCurrent: true)
        output += try engine.renderOffline(frameCount: frames(3.5))[0]
        XCTAssertLessThan(largestStep(output), 0.002, "no click")
        assertLevel(output[(frames(2) + 200)...], Self.levelB, "B alone, then looping, at full level")
        XCTAssertEqual(log.changes, [bID])
        XCTAssertEqual(engine.statistics.fadesAbandoned, 1)
        XCTAssertEqual(engine.statistics.fadesCompleted, 0)
        assertHealthy(engine)
    }

    /// What the app does at every change: the window of the queue moves on. The fade in progress goes on.
    func testMovingTheWindowOnInTheMiddleDoesNotDisturbTheFade() throws {
        let directory = try FixtureDirectory()
        let urls: [URL] = try makeLevels(directory, seconds: 4)
        let engine = try makeEngine()
        engine.setCrossfade(seconds: 2)
        engine.onTrackChange = { [unowned engine] (track: PlaybackEngine.Track) in
            let next: URL = track.url == urls[1] ? urls[2] : urls[1]
            _ = try? engine.setUpcoming(after: track.id, urls: [next], loopCurrent: false)
        }
        try engine.load([urls[0], urls[1]], startSeconds: 1.5, playing: true)
        try engine.start()
        let output: [Float] = try engine.renderOffline(frameCount: frames(5))[0]
        var worst = 0.0
        for (n, sample) in output.enumerated() {
            let t: Double = 1.5 + Double(n) / Self.rate
            // Three fades back to back: the last 0.5 s are already in the one from C into the next B.
            let expected: Double
            if t < 4 {
                expected = mix(Self.levelA, Self.levelB, (t - 2) / 2)
            } else if t < 6 {
                expected = mix(Self.levelB, Self.levelC, (t - 4) / 2)
            } else {
                expected = mix(Self.levelC, Self.levelB, (t - 6) / 2)
            }
            worst = max(worst, abs(Double(sample) - expected))
        }
        XCTAssertLessThan(worst, 1e-6)
        XCTAssertEqual(engine.currentTrack?.url, urls[2])
        XCTAssertEqual(engine.statistics.fadesCompleted, 2)
        XCTAssertEqual(engine.statistics.fadesAbandoned, 0)
        assertHealthy(engine)
    }

    func testANewSettingAppliesToTheNextFade() throws {
        let directory = try FixtureDirectory()
        let urls: [URL] = try makeLevels(directory, seconds: 4)
        // Turned off during a fade: that one goes on, the next change is gapless.
        let off = try makeEngine()
        off.setCrossfade(seconds: 2)
        try off.load(urls, startSeconds: 1.5, playing: true)
        try off.start()
        var output: [Float] = try off.renderOffline(frameCount: frames(1))[0]
        off.setCrossfade(seconds: 0)
        output += try off.renderOffline(frameCount: frames(4))[0]
        var worst = 0.0
        for n in 0..<frames(4.4) {
            let progress: Double = (Double(n) / Self.rate - 0.5) / 2
            worst = max(worst, abs(Double(output[n]) - mix(Self.levelA, Self.levelB, progress)))
        }
        XCTAssertLessThan(worst, 1e-6)
        XCTAssertEqual(output[output.count - 1], Self.levelC)
        XCTAssertEqual(off.statistics.fadesCompleted, 1)
        assertHealthy(off)

        // Turned on past the new start: this change stays gapless, the next one fades.
        let on = try makeEngine()
        try on.load(urls, startSeconds: 1.5, playing: true)
        try on.start()
        _ = try on.renderOffline(frameCount: frames(1))
        on.setCrossfade(seconds: 2)
        let gapless: [Float] = try on.renderOffline(frameCount: frames(1.5))[0]
        assertLevel(gapless[...], Self.levelA, "A alone to its end")
        XCTAssertEqual(on.statistics.fadesSkipped, 0)
        _ = try on.renderOffline(frameCount: frames(4.5))
        XCTAssertEqual(on.currentIndex, 2)
        XCTAssertEqual(on.statistics.fadesCompleted, 1)
        assertHealthy(on)
    }

    func testTheSettingIsClampedAndSurvivesARateRebuild() throws {
        let directory = try FixtureDirectory()
        let a: URL = try makeLevel(directory, "a", seconds: 2, level: Self.levelA, rate: 44_100)
        let b: URL = try makeLevel(directory, "b", seconds: 2, level: Self.levelB, rate: 44_100)
        let engine = try makeEngine { $0.outputSampleRate = nil }
        XCTAssertEqual(engine.crossfadeSeconds, 0)
        engine.setCrossfade(seconds: 99)
        XCTAssertEqual(engine.crossfadeSeconds, 12)
        engine.setCrossfade(seconds: -1)
        XCTAssertEqual(engine.crossfadeSeconds, 0)
        engine.setCrossfade(seconds: .nan)
        XCTAssertEqual(engine.crossfadeSeconds, 0)
        engine.setCrossfade(seconds: 0.5)
        try engine.load([a, b], startSeconds: 1, playing: true)
        XCTAssertEqual(engine.sampleRate, 44_100, "the render state was rebuilt")
        XCTAssertEqual(engine.crossfadeSeconds, 0.5)
        try engine.start()
        _ = try engine.renderOffline(frameCount: frames(1.2))
        XCTAssertEqual(engine.currentIndex, 1)
        XCTAssertEqual(engine.statistics.fadesCompleted, 1)
        assertHealthy(engine)
    }
}
