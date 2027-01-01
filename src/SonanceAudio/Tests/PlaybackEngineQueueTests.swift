import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import SonanceDSP
import XCTest

// Slice 5.0: the engine as the window of a long queue. `setUpcoming` replaces the tracks after the
// platter's one without a jump, the engine reports the changes the platter made by itself
// (`onTrackChange`, `onQueueEnd`), and the reads answer with the app's target at once, also on a
// stopped engine. Offline manual rendering, synchronous feeding, synthetic fixtures.

/// Records the track events of one engine.
@MainActor
private final class TrackEventLog {
    var changes: [UInt64] = []
    var ends = 0

    init(_ engine: PlaybackEngine) {
        engine.onTrackChange = { (track: PlaybackEngine.Track) in self.changes.append(track.id) }
        engine.onQueueEnd = { self.ends += 1 }
    }
}

@MainActor
final class PlaybackEngineQueueTests: XCTestCase {
    private func makeEngine() throws -> PlaybackEngine {
        let configuration = PlaybackEngine.Configuration(
            outputSampleRate: 48_000, manualRendering: true, maximumFrameCount: 4_096, synchronousFeeding: true,
            managesAudioSession: false)
        return try PlaybackEngine(configuration: configuration)
    }

    /// Background feeding, as on the device: the feeder's 20 ms timer decodes and reports track events; the
    /// test yields (sleeps) so that the timer and the main-actor hops run.
    private func makeBackgroundEngine() throws -> PlaybackEngine {
        let configuration = PlaybackEngine.Configuration(
            outputSampleRate: 48_000, manualRendering: true, maximumFrameCount: 4_096, synchronousFeeding: false,
            managesAudioSession: false)
        return try PlaybackEngine(configuration: configuration)
    }

    /// A stereo noise track at 48 kHz and AVAudioFile's decode of it.
    private func makeTrack(
        _ directory: FixtureDirectory, _ name: String, frames: Int, seed: UInt64
    ) throws -> (url: URL, pcm: [[Float]]) {
        let url = directory.file("\(name).caf")
        try Fixtures.writePCM(
            [Fixtures.noise(count: frames, seed: seed), Fixtures.noise(count: frames, seed: seed + 100)],
            sampleRate: 48_000, to: url)
        let pcm = try Fixtures.decode(url)
        XCTAssertEqual(pcm[0].count, frames)
        return (url, pcm)
    }

    // MARK: setUpcoming

    func testSetUpcomingCrossesGaplesslyIntoTheNewTrackWithoutAJump() throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "a", frames: 72_011, seed: 1)
        let b = try makeTrack(directory, "b", frames: 30_000, seed: 2)
        let c = try makeTrack(directory, "c", frames: 50_021, seed: 3)

        let engine = try makeEngine()
        let log = TrackEventLog(engine)
        try engine.load([a.url, b.url], playing: true)
        try engine.start()
        let aID = engine.tracks[0].id
        let head = try engine.renderOffline(frameCount: 20_000)
        assertBitExact(head[0][...], a.pcm[0][0..<20_000], "into A")

        // A's window was decoded with B's head as its tail guard: it must not leak into the crossing.
        let added = try engine.setUpcoming(after: aID, urls: [c.url], loopCurrent: false)
        XCTAssertEqual(added.count, 1)
        XCTAssertEqual(added.first?.url, c.url)
        let cID = try XCTUnwrap(added.first?.id)
        XCTAssertEqual(engine.tracks.map(\.id), [aID, cID])
        XCTAssertFalse(engine.repeatAll)
        XCTAssertEqual(engine.currentTrack?.id, aID)

        let rest = 72_011 - 20_000
        let output = try engine.renderOffline(frameCount: rest + 50_021)
        for channel in 0..<2 {
            let expected: [Float] = Array(a.pcm[channel][20_000...]) + c.pcm[channel]
            assertBitExact(output[channel][...], expected[...], "channel \(channel): A then C, 0 gap, 0 overlap")
        }
        XCTAssertEqual(log.changes, [cID], "one crossing, one event, with the new track")
        XCTAssertEqual(engine.currentIndex, 1)

        let after = try engine.renderOffline(frameCount: 2_000)
        XCTAssertTrue(after[0].allSatisfy { $0 == 0 }, "after the last track: silence")
        XCTAssertEqual(log.ends, 1)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
        XCTAssertEqual(engine.decodeFailures, 0)
    }

    func testLoopCurrentLoopsGaplesslyAndEndingItCrossesIntoTheNewTrack() throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "a", frames: 40_000, seed: 4)
        let b = try makeTrack(directory, "b", frames: 30_000, seed: 5)

        let engine = try makeEngine()
        let log = TrackEventLog(engine)
        try engine.load([a.url, b.url], playing: true)
        try engine.start()
        let aID = engine.tracks[0].id
        _ = try engine.renderOffline(frameCount: 10_000)

        // Repeat one: A alone, looping with its own id.
        let none = try engine.setUpcoming(after: aID, urls: [], loopCurrent: true)
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(engine.tracks.map(\.id), [aID])
        XCTAssertTrue(engine.repeatAll)
        let loop = try engine.renderOffline(frameCount: 40_000)
        for channel in 0..<2 {
            let expected: [Float] = Array(a.pcm[channel][10_000...]) + Array(a.pcm[channel][0..<10_000])
            assertBitExact(loop[channel][...], expected[...], "channel \(channel): A loops gaplessly")
        }
        XCTAssertEqual(log.changes, [], "a repeat-one restart keeps the track id: no event")
        XCTAssertEqual(engine.currentTrack?.id, aID)

        // Repeat off, B after A: the next crossing goes into B.
        let added = try engine.setUpcoming(after: aID, urls: [b.url], loopCurrent: false)
        let bID = try XCTUnwrap(added.first?.id)
        XCTAssertEqual(engine.tracks.map(\.id), [aID, bID])
        XCTAssertFalse(engine.repeatAll)
        let output = try engine.renderOffline(frameCount: 30_000 + 30_000)
        for channel in 0..<2 {
            let expected: [Float] = Array(a.pcm[channel][10_000...]) + b.pcm[channel]
            assertBitExact(output[channel][...], expected[...], "channel \(channel): rest of A then B")
        }
        XCTAssertEqual(log.changes, [bID])
        _ = try engine.renderOffline(frameCount: 2_000)
        XCTAssertEqual(log.ends, 1)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
        XCTAssertEqual(engine.decodeFailures, 0)
    }

    /// The sleep timer's "Fine del brano" (slice 5.3a): the track ends whole, nothing of the next one is heard.
    func testNoUpcomingTrackEndsTheCurrentOneWholeThenSilence() throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "a", frames: 40_000, seed: 21)
        let b = try makeTrack(directory, "b", frames: 30_000, seed: 22)

        let engine = try makeEngine()
        let log = TrackEventLog(engine)
        try engine.load([a.url, b.url], playing: true)
        try engine.start()
        let aID = engine.tracks[0].id
        _ = try engine.renderOffline(frameCount: 10_000)
        let added = try engine.setUpcoming(after: aID, urls: [], loopCurrent: false)
        XCTAssertTrue(added.isEmpty)
        XCTAssertEqual(engine.tracks.map(\.id), [aID])

        let output = try engine.renderOffline(frameCount: 30_000 + 5_000)
        for channel in 0..<2 {
            assertBitExact(output[channel][0..<30_000], a.pcm[channel][10_000...], "channel \(channel): all of A")
            XCTAssertTrue(output[channel][30_000...].allSatisfy { $0 == 0 }, "channel \(channel): then silence")
        }
        XCTAssertEqual(log.changes, [])
        XCTAssertEqual(log.ends, 1)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    /// The sleep timer's fade is the main mixer's volume: back at 1 the output is bit-exact again.
    func testOutputVolumeScalesTheSignalAndOneIsTransparent() throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "a", frames: 60_000, seed: 23)
        let engine = try makeEngine()
        XCTAssertEqual(engine.outputVolume, 1)
        try engine.load([a.url], playing: true)
        try engine.start()
        _ = try engine.renderOffline(frameCount: 4_096)

        engine.outputVolume = 0.25
        _ = try engine.renderOffline(frameCount: 8_192)  // the mixer may ramp
        let quiet = try engine.renderOffline(frameCount: 4_096)
        for i in 0..<4_096 {
            XCTAssertEqual(quiet[0][i], 0.25 * a.pcm[0][12_288 + i], accuracy: 1e-5)
        }
        engine.outputVolume = .nan
        XCTAssertEqual(engine.outputVolume, 1)
        _ = try engine.renderOffline(frameCount: 8_192)
        let full = try engine.renderOffline(frameCount: 4_096)
        assertBitExact(full[0][...], a.pcm[0][24_576..<28_672], "volume 1 is transparent")

        engine.outputVolume = 0
        try engine.play()
        XCTAssertEqual(engine.outputVolume, 1, "play never stays silent")
    }

    func testSetUpcomingWithAStaleTrackThrowsAndChangesNothing() throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "a", frames: 20_000, seed: 6)
        let b = try makeTrack(directory, "b", frames: 40_000, seed: 7)
        let c = try makeTrack(directory, "c", frames: 10_000, seed: 8)

        let engine = try makeEngine()
        try engine.load([a.url, b.url], playing: true)
        try engine.start()
        let ids = engine.tracks.map(\.id)

        XCTAssertThrowsError(try engine.setUpcoming(after: 999_999, urls: [c.url], loopCurrent: false)) { error in
            guard case .staleTrack? = error as? PlaybackEngine.EngineError else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(engine.tracks.map(\.id), ids)
        let first = try engine.renderOffline(frameCount: 25_000)

        // The platter is already in B: replacing what follows A would replace B under it.
        XCTAssertEqual(engine.currentIndex, 1)
        XCTAssertThrowsError(try engine.setUpcoming(after: ids[0], urls: [c.url], loopCurrent: false)) { error in
            guard case .staleTrack? = error as? PlaybackEngine.EngineError else { return XCTFail("\(error)") }
        }
        XCTAssertEqual(engine.tracks.map(\.id), ids)
        let second = try engine.renderOffline(frameCount: 35_000)

        for channel in 0..<2 {
            let output: [Float] = first[channel] + second[channel]
            let expected: [Float] = a.pcm[channel] + b.pcm[channel]
            assertBitExact(output[...], expected[...], "channel \(channel): A then B, untouched")
        }
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    // MARK: Track events

    func testTrackEventsFireOnlyForChangesThePlatterMadeByItself() throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "a", frames: 30_000, seed: 9)
        let b = try makeTrack(directory, "b", frames: 30_000, seed: 10)
        let c = try makeTrack(directory, "c", frames: 30_000, seed: 11)
        let d = try makeTrack(directory, "d", frames: 20_000, seed: 12)
        let e = try makeTrack(directory, "e", frames: 20_000, seed: 13)

        let engine = try makeEngine()
        let log = TrackEventLog(engine)
        try engine.load([a.url, b.url, c.url], playing: true)
        try engine.start()
        let cID = engine.tracks[2].id
        _ = try engine.renderOffline(frameCount: 10_000)
        XCTAssertEqual(log.changes, [])

        // An app-caused change is not reported; the reads answer with its target at once.
        engine.skip(to: 1)
        XCTAssertEqual(engine.currentIndex, 1)
        XCTAssertEqual(engine.currentTime, 0)
        _ = try engine.renderOffline(frameCount: 4_096)
        XCTAssertEqual(log.changes, [], "a skip is not reported")
        XCTAssertEqual(engine.currentIndex, 1)

        // B (about 3_950 frames in) runs into C by itself.
        _ = try engine.renderOffline(frameCount: 30_000)
        XCTAssertEqual(log.changes, [cID])

        try engine.load([d.url, e.url], playing: true)
        let dID = engine.tracks[0].id
        let eID = engine.tracks[1].id
        _ = try engine.renderOffline(frameCount: 10_000)
        XCTAssertEqual(log.changes, [cID], "a load is not reported")
        XCTAssertEqual(engine.currentTrack?.id, dID)

        _ = try engine.renderOffline(frameCount: 20_000)
        XCTAssertEqual(log.changes, [cID, eID])
        XCTAssertEqual(log.ends, 0)

        _ = try engine.renderOffline(frameCount: 20_000)
        XCTAssertEqual(log.ends, 1, "the end of the last track, repeat off")
        _ = try engine.renderOffline(frameCount: 8_000)
        XCTAssertEqual(log.ends, 1, "once")

        // A seek arms it again (and is not a track change).
        engine.seek(toSeconds: 0.1)
        _ = try engine.renderOffline(frameCount: 20_000)
        XCTAssertEqual(log.ends, 2)
        XCTAssertEqual(log.changes, [cID, eID], "a seek is not reported")
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    // MARK: Background feeding (the device path)

    /// Review finding: the feeder reports only changes, so an end it saw while a seek was still pending must be
    /// judged again once the seek settled.
    func testBackgroundFeedingDeliversAnEndSeenWhileASeekWasPending() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "a", frames: 24_000, seed: 18)

        let engine = try makeBackgroundEngine()
        let log = TrackEventLog(engine)
        try engine.load([a.url], playing: true)
        try engine.start()
        try await Task.sleep(for: .milliseconds(200))  // the feeder decodes A
        _ = try engine.renderOffline(frameCount: 8_192)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(log.ends, 0)

        // The first block lands at the very end; the feeder reports it while the seek is pending (one
        // publication since the request). The second block settles the seek; the feeder sees no change then.
        engine.seek(toSeconds: 0.5)
        _ = try engine.renderOffline(frameCount: 4_096)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(log.ends, 0, "not judged while the seek is pending")
        _ = try engine.renderOffline(frameCount: 4_096)
        var waited = 0
        while log.ends == 0 && waited < 100 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        XCTAssertEqual(log.ends, 1, "judged again once the seek settled")
        XCTAssertEqual(log.changes, [])
    }

    /// Review finding: the platter can cross into the old next track after `setUpcoming` returned and before
    /// the feeder published the splice. That track is no longer in `tracks`: reported as `onQueueEnd`.
    func testACrossingIntoAReplacedTrackIsReported() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "a", frames: 20_000, seed: 19)
        let b = try makeTrack(directory, "b", frames: 20_000, seed: 20)
        let c = try makeTrack(directory, "c", frames: 20_000, seed: 21)

        let engine = try makeBackgroundEngine()
        let log = TrackEventLog(engine)
        try engine.load([a.url, b.url], playing: true)
        try engine.start()
        try await Task.sleep(for: .milliseconds(200))  // the feeder decodes A and B's head
        _ = try engine.renderOffline(frameCount: 18_000)
        try await Task.sleep(for: .milliseconds(100))
        let aID = engine.tracks[0].id

        let added = try engine.setUpcoming(after: aID, urls: [c.url], loopCurrent: false)
        let cID = try XCTUnwrap(added.first?.id)
        // Across A's end at once: unless the feeder's timer published the splice in between (rare), the render
        // thread still has the old table and crosses into the old B.
        _ = try engine.renderOffline(frameCount: 4_096)
        var waited = 0
        while log.ends == 0 && log.changes.isEmpty && waited < 100 {
            try await Task.sleep(for: .milliseconds(20))
            _ = try engine.renderOffline(frameCount: 1_024)
            waited += 1
        }
        if log.ends == 0 {
            XCTAssertEqual(log.changes, [cID], "the feeder took the splice first: a normal crossing into C")
        } else {
            XCTAssertEqual(log.ends, 1)
            XCTAssertEqual(log.changes, [], "the old B is not a track of the queue")
            XCTAssertNil(engine.currentTrack, "the platter is in the old B")
        }
    }

    // MARK: Stopped engine and start position

    func testReadsAnswerWithTheTargetOnAStoppedEngine() throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "a", frames: 48_000, seed: 14)
        let b = try makeTrack(directory, "b", frames: 96_000, seed: 15)
        let c = try makeTrack(directory, "c", frames: 48_000, seed: 16)

        let engine = try makeEngine()
        XCTAssertNil(engine.currentTrack)
        try engine.load([a.url, b.url], startIndex: 1, startSeconds: 0.5)
        XCTAssertEqual(engine.currentIndex, 1)
        XCTAssertEqual(engine.currentTrack?.id, engine.tracks[1].id)
        XCTAssertEqual(engine.currentTime, 0.5, accuracy: 1e-9)

        engine.seek(toSeconds: 1.25)
        XCTAssertEqual(engine.currentIndex, 1, "the seek stays in the loaded track")
        XCTAssertEqual(engine.currentTime, 1.25, accuracy: 1e-9)

        engine.skip(to: 0)
        XCTAssertEqual(engine.currentIndex, 0)
        XCTAssertEqual(engine.currentTime, 0)

        try engine.load([c.url], startSeconds: 0.75)
        XCTAssertEqual(engine.currentTrack?.url, c.url)
        XCTAssertEqual(engine.currentTime, 0.75, accuracy: 1e-9)
    }

    func testLoadStartsAtTheGivenPosition() throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "a", frames: 96_000, seed: 17)

        let engine = try makeEngine()
        try engine.load([a.url], startSeconds: 0.5, playing: true)
        try engine.start()
        let output = try engine.renderOffline(frameCount: 8_000)
        assertBitExact(output[0][...], a.pcm[0][24_000..<32_000], "left from 0.5 s")
        assertBitExact(output[1][...], a.pcm[1][24_000..<32_000], "right from 0.5 s")
        XCTAssertEqual(engine.currentTime, 32_000.0 / 48_000.0, accuracy: 1e-9)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }
}
