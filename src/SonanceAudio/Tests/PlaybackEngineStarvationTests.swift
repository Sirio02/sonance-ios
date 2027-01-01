import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import SonanceDSP
import XCTest

// Slice 5.0b: 0 starved frames on the queue paths, with background feeding as on the device. The device showed
// starved frames after slice 5.0 (rule: 0); every engine action the queue uses is replayed here with the render
// "thread" (the test, rendering offline one IO buffer at a time) running right after the action, before the
// decoder had a turn, as a real render callback would. Before the fix each jump landed where nothing was decoded
// yet (skip, seek, load while running, the load after a queue end) and a start after a load while stopped
// rendered before the first window; now the engine holds the jump (or the start) until the decoder has published
// PCM at the target. Small windows (4 s) so that targets fall outside the decoded PCM within a few seconds.
// The last two tests cover the attribution API (`onStarved`), with a file that cannot be decoded.

/// Records the track events and the starved reports of one engine.
@MainActor
private final class EngineLog {
    var changes: [UInt64] = []
    var ends = 0
    var starved: [StarvedEvent] = []

    init(_ engine: PlaybackEngine) {
        engine.onTrackChange = { (track: PlaybackEngine.Track) in self.changes.append(track.id) }
        engine.onQueueEnd = { self.ends += 1 }
        engine.onStarved = { (event: StarvedEvent) in self.starved.append(event) }
    }

    var starvedFrames: UInt64 { starved.reduce(0) { $0 + $1.frames } }
}

@MainActor
final class PlaybackEngineStarvationTests: XCTestCase {
    private static let rate = 48_000.0
    /// One render callback in these tests (about 21 ms of audio).
    private static let block = 1_024

    private func makeEngine(background: Bool = true) throws -> PlaybackEngine {
        var configuration = PlaybackEngine.Configuration(
            outputSampleRate: Self.rate, manualRendering: true, maximumFrameCount: 4_096,
            synchronousFeeding: !background, managesAudioSession: false)
        configuration.windowSeconds = 4
        configuration.behindSeconds = 1
        configuration.refillAheadSeconds = 1.5
        configuration.refillBehindSeconds = 0.5
        configuration.keepPreviousSeconds = 1
        configuration.slotCapacityFrames = Int(4 * Self.rate)
        return try PlaybackEngine(configuration: configuration)
    }

    private func makeTrack(_ directory: FixtureDirectory, _ name: String, seconds: Double, seed: UInt64) throws -> URL {
        let url = directory.file("\(name).caf")
        let frames = Int(seconds * Self.rate)
        try Fixtures.writePCM(
            [
                Fixtures.noise(count: frames, seed: seed, amplitude: 0.25),
                Fixtures.noise(count: frames, seed: seed + 500, amplitude: 0.25),
            ],
            sampleRate: Self.rate, to: url)
        return url
    }

    /// Renders like the device: one callback at a time, and the decoder's timer and the engine's main-actor tasks
    /// get a turn between callbacks (about 4x faster than real time). The first callback comes at once.
    private func renderPaced(_ engine: PlaybackEngine, seconds: Double) async throws {
        let blocks = Int((seconds * Self.rate / Double(Self.block)).rounded(.up))
        for _ in 0..<blocks {
            _ = try engine.renderOffline(frameCount: Self.block)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Slip mode with a hand that stays longer than the decoded window: the place it comes back to is there.
    func testASlipReturnAfterALongHoldFindsItsAudio() throws {
        let directory = try FixtureDirectory()
        let engine = try makeEngine(background: false)
        try engine.load([try makeTrack(directory, "long", seconds: 20, seed: 9)], startSeconds: 0)
        engine.controller.setSlip(true)
        try engine.play()
        func render(_ seconds: Double) throws {
            for _ in 0..<Int((seconds * Self.rate / Double(Self.block)).rounded()) {
                _ = try engine.renderOffline(frameCount: Self.block)
            }
        }
        try render(2)
        let before: Double = engine.currentTime
        engine.controller.begin(angle: 0, timestamp: 1_000)
        try render(8)  // twice the window
        XCTAssertEqual(engine.currentTime, before, accuracy: 0.1, "the record is held")
        engine.controller.end(angularVelocity: 0, timestamp: 1_008)
        try render(1)
        XCTAssertEqual(engine.currentTime, before + 9, accuracy: 0.2, "as if nobody had touched it")
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    /// Yields until `condition` holds (at most `seconds`).
    private func waitUntil(seconds: Double = 2, _ condition: () -> Bool) async throws {
        var waited = 0.0
        while !condition() && waited < seconds {
            try await Task.sleep(for: .milliseconds(2))
            waited += 0.002
        }
    }

    /// A background engine playing `urls` from the start, its first window decoded, 0.5 s in.
    private func startPlaying(_ engine: PlaybackEngine, _ urls: [URL]) async throws {
        try engine.load(urls, playing: true)
        try engine.start()
        try await waitUntil { !engine.isWaitingForWindow }
        XCTAssertFalse(engine.isWaitingForWindow, "the first window was decoded")
        try await renderPaced(engine, seconds: 0.5)
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "plain playback")
    }

    // MARK: Jumps

    func testSkipIntoATrackWithoutPCMWaitsForItsWindow() async throws {
        let directory = try FixtureDirectory()
        let urls = try (0..<3).map { try makeTrack(directory, "skip\($0)", seconds: 8, seed: UInt64(70 + $0)) }
        let engine = try makeEngine()
        try await startPlaying(engine, urls)
        let first = engine.tracks[0].id
        let third = engine.tracks[2].id

        // Next-next: no PCM of the third track yet (the first one is 8 s long, its window 4 s).
        engine.skip(to: 2)
        XCTAssertEqual(engine.currentTrack?.id, third, "the reads answer with the target at once")
        _ = try engine.renderOffline(frameCount: Self.block)
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "skip: the jump waits for the window")
        try await renderPaced(engine, seconds: 1)
        XCTAssertFalse(engine.isWaitingForWindow)
        XCTAssertEqual(engine.platterState.platter.timeline, third)
        XCTAssertGreaterThan(engine.currentTime, 0.25)

        // Back to the first track, whose start was retired long ago.
        engine.skip(to: 0)
        _ = try engine.renderOffline(frameCount: Self.block)
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "skip back: the jump waits for the window")
        try await renderPaced(engine, seconds: 1)
        XCTAssertEqual(engine.platterState.platter.timeline, first)
        XCTAssertGreaterThan(engine.currentTime, 0.25)

        XCTAssertEqual(engine.statistics.starvedFrames, 0)
        XCTAssertEqual(engine.releasedUnready, 0)
        XCTAssertEqual(engine.decodeFailures, 0)
    }

    func testSeeksOutsideTheWindowWaitForTheirWindow() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "seek-a", seconds: 12, seed: 80)
        let b = try makeTrack(directory, "seek-b", seconds: 4, seed: 81)
        let engine = try makeEngine()
        let log = EngineLog(engine)
        try await startPlaying(engine, [a, b])
        let aID = engine.tracks[0].id
        let bID = engine.tracks[1].id

        // Scrub forward, far outside the window.
        engine.seek(toSeconds: 9)
        _ = try engine.renderOffline(frameCount: Self.block)
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "seek forward: the jump waits for the window")
        try await renderPaced(engine, seconds: 0.6)
        XCTAssertEqual(engine.platterState.platter.timeline, aID)
        XCTAssertGreaterThan(engine.currentTime, 9.1)

        // Back, behind the window (it keeps 1 s behind the playhead).
        engine.seek(toSeconds: 2)
        _ = try engine.renderOffline(frameCount: Self.block)
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "seek back: the jump waits for the window")
        try await renderPaced(engine, seconds: 0.6)
        XCTAssertGreaterThan(engine.currentTime, 2.1)
        XCTAssertLessThan(engine.currentTime, 4)

        // Near the end, where the next track's head is not decoded yet: the jump also waits for that head, so
        // the crossing right after it is armed.
        engine.seek(toSeconds: 11.8)
        _ = try engine.renderOffline(frameCount: Self.block)
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "seek near the end: the jump waits for the window")
        try await renderPaced(engine, seconds: 1)
        XCTAssertEqual(engine.platterState.platter.timeline, bID, "crossed into the next track")
        try await waitUntil { log.changes == [bID] }
        XCTAssertEqual(log.changes, [bID], "a seek is not a track change; the crossing is")

        XCTAssertEqual(engine.statistics.starvedFrames, 0)
        XCTAssertEqual(engine.releasedUnready, 0)
        XCTAssertTrue(log.starved.isEmpty)
    }

    func testLoadWhileRunningWaitsForTheWindow() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "load-a", seconds: 8, seed: 82)
        let b = try makeTrack(directory, "load-b", seconds: 8, seed: 83)
        let c = try makeTrack(directory, "load-c", seconds: 8, seed: 84)
        let engine = try makeEngine()
        try await startPlaying(engine, [a])

        // A tap on a track outside the window: a new queue, at a position (as a restored place would be).
        try engine.load([b, c], startSeconds: 3, playing: true)
        let bID = engine.tracks[0].id
        _ = try engine.renderOffline(frameCount: Self.block)
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "load at a position: the jump waits for the window")
        try await renderPaced(engine, seconds: 0.6)
        XCTAssertEqual(engine.platterState.platter.timeline, bID)
        XCTAssertGreaterThan(engine.currentTime, 3.1)

        // And at the start of a track.
        try engine.load([c], playing: true)
        let cID = engine.tracks[0].id
        _ = try engine.renderOffline(frameCount: Self.block)
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "load: the jump waits for the window")
        try await renderPaced(engine, seconds: 0.6)
        XCTAssertEqual(engine.platterState.platter.timeline, cID)

        XCTAssertEqual(engine.statistics.starvedFrames, 0)
        XCTAssertEqual(engine.releasedUnready, 0)
    }

    /// The app at the end of the engine's window: `onQueueEnd`, then a load while the engine still runs.
    func testQueueEndThenLoadDoesNotStarve() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "end-a", seconds: 1.5, seed: 85)
        let b = try makeTrack(directory, "end-b", seconds: 8, seed: 86)
        let engine = try makeEngine()
        let log = EngineLog(engine)
        engine.onQueueEnd = { [unowned engine, log] in
            log.ends += 1
            try? engine.load([b], playing: true)
        }
        try await startPlaying(engine, [a])
        try await renderPaced(engine, seconds: 1.5)
        try await waitUntil { log.ends == 1 }
        XCTAssertEqual(log.ends, 1)
        try await renderPaced(engine, seconds: 0.5)
        XCTAssertEqual(engine.currentTrack?.url, b)
        XCTAssertEqual(engine.platterState.platter.timeline, engine.tracks[0].id)
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "past the end is silence; the load waits for its window")
        XCTAssertEqual(engine.releasedUnready, 0)
    }

    // MARK: Start

    /// A queue restored at a position while the engine is stopped, then play: the device renders as soon as the
    /// engine starts, so `play()` starts it only once the restored position is decoded.
    func testPlayAfterALoadWhileStoppedStartsWithThePCMDecoded() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "restore", seconds: 10, seed: 87)
        let engine = try makeEngine()
        try engine.load([a], startSeconds: 6)
        try engine.play()
        XCTAssertTrue(engine.isPlaying)
        try await waitUntil { engine.isEngineRunning }
        XCTAssertTrue(engine.isEngineRunning)
        XCTAssertFalse(engine.isWaitingForWindow)
        _ = try engine.renderOffline(frameCount: Self.block)
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "the first callback has PCM at the restored position")
        try await renderPaced(engine, seconds: 0.5)
        XCTAssertGreaterThan(engine.currentTime, 6.05)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
        XCTAssertEqual(engine.releasedUnready, 0)
    }

    // MARK: setUpcoming and repeat one

    func testSetUpcomingKeepsTheFollowingTracksWithTheSameFiles() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "up-a", seconds: 3, seed: 88)
        let b = try makeTrack(directory, "up-b", seconds: 3, seed: 89)
        let c = try makeTrack(directory, "up-c", seconds: 3, seed: 90)
        let d = try makeTrack(directory, "up-d", seconds: 3, seed: 91)
        let engine = try makeEngine()
        let log = EngineLog(engine)
        try await startPlaying(engine, [a, b, c])
        let ids = engine.tracks.map(\.id)

        // The window after A becomes B, D (a queue edit after B): B is the same file, so it stays as it is, with
        // its decoded head; only D is new.
        let upcoming = try engine.setUpcoming(after: ids[0], urls: [b, d], loopCurrent: false)
        XCTAssertEqual(upcoming.count, 2)
        XCTAssertEqual(upcoming.first?.id, ids[1], "B keeps its id")
        XCTAssertEqual(upcoming.last?.url, d)
        let dID = try XCTUnwrap(upcoming.last?.id)
        XCTAssertFalse(ids.contains(dID))
        XCTAssertEqual(engine.tracks.map(\.id), [ids[0], ids[1], dID])

        // A ends 2.5 s later: the crossing into B is gapless and not starved.
        try await renderPaced(engine, seconds: 3)
        XCTAssertEqual(engine.platterState.platter.timeline, ids[1])
        try await waitUntil { log.changes == [ids[1]] }
        XCTAssertEqual(log.changes, [ids[1]])
        XCTAssertEqual(log.ends, 0)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    func testRepeatOneLoopsAndEndsWithoutStarving() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "one-a", seconds: 2, seed: 92)
        let b = try makeTrack(directory, "one-b", seconds: 2, seed: 93)
        let engine = try makeEngine()
        let log = EngineLog(engine)
        try await startPlaying(engine, [a, b])
        let aID = engine.tracks[0].id

        _ = try engine.setUpcoming(after: aID, urls: [], loopCurrent: true)
        try await renderPaced(engine, seconds: 3)
        XCTAssertEqual(engine.platterState.platter.timeline, aID, "A loops with its own id")
        XCTAssertEqual(log.changes, [])

        let added = try engine.setUpcoming(after: aID, urls: [b], loopCurrent: false)
        let bID = try XCTUnwrap(added.first?.id)
        try await renderPaced(engine, seconds: 2)
        XCTAssertEqual(engine.platterState.platter.timeline, bID)
        try await waitUntil { log.changes == [bID] }
        XCTAssertEqual(log.changes, [bID])
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    /// The launch (ADR 0042): a track loaded and paused, never rendered; the user moves along it, then plays. The
    /// first callback must not fade out of the place loaded first, which has no window any more.
    func testASeekBeforeTheFirstRenderDoesNotStarve() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "launch", seconds: 12, seed: 110)
        let engine = try makeEngine()
        try engine.load([a], startSeconds: 1)
        try await waitUntil { !engine.isWaitingForWindow }
        engine.seek(toSeconds: 8)
        try await waitUntil { !engine.isWaitingForWindow }
        XCTAssertEqual(engine.currentTime, 8, accuracy: 0.001)
        try engine.play()
        try await waitUntil { engine.isEngineRunning }
        try await renderPaced(engine, seconds: 1)
        XCTAssertGreaterThan(engine.currentTime, 8.1, "the motor is on")
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    /// The same with the play asked first, while its start still waits for the window.
    func testASeekWhileTheFirstStartWaitsStillPlays() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "launch-play", seconds: 12, seed: 111)
        let engine = try makeEngine()
        try engine.load([a], startSeconds: 1)
        try engine.play()
        engine.seek(toSeconds: 8)
        try await waitUntil { engine.isEngineRunning && !engine.isWaitingForWindow }
        try await renderPaced(engine, seconds: 1)
        XCTAssertGreaterThan(engine.currentTime, 8.1, "the motor is on")
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    /// Review finding: a neighbour that cannot be decoded (its next-head decode and the guard reads fail every
    /// round) must not release a jump to a healthy track before that track's window is published.
    func testAFailingNeighbourDoesNotReleaseAJumpEarly() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "nb-a", seconds: 8, seed: 98)
        let b = try makeTrack(directory, "nb-b", seconds: 3, seed: 99)
        let c = try makeTrack(directory, "nb-c", seconds: 8, seed: 100)
        let engine = try makeEngine()
        // `load` opens every file. The first window (4 s) is all inside A (8 s), so the decoder has no use for B yet:
        // B is removed for certain before it is read. Near A's end the window wants B's head every round, and B
        // fails every time.
        try engine.load([a, b, c], playing: true)
        try await waitUntil { !engine.isWaitingForWindow }
        try FileManager.default.removeItem(at: b)
        try engine.start()
        try await renderPaced(engine, seconds: 0.1)
        engine.seek(toSeconds: 6.2)
        _ = try engine.renderOffline(frameCount: Self.block)
        try await waitUntil { !engine.isWaitingForWindow }
        XCTAssertEqual(engine.releasedUnready, 0, "B's failures do not release a jump inside A")
        try await renderPaced(engine, seconds: 0.5)
        let cID = engine.tracks[2].id

        engine.skip(to: 2)
        _ = try engine.renderOffline(frameCount: Self.block)
        try await renderPaced(engine, seconds: 0.8)
        XCTAssertGreaterThan(engine.decodeFailures, 0, "the neighbour failed meanwhile")
        XCTAssertEqual(engine.platterState.platter.timeline, cID)
        XCTAssertEqual(engine.releasedUnready, 0, "only the target's own failures release its jump")
        XCTAssertEqual(engine.statistics.starvedFrames, 0)

        // And a seek inside the healthy track, far from its window.
        engine.seek(toSeconds: 6)
        _ = try engine.renderOffline(frameCount: Self.block)
        try await renderPaced(engine, seconds: 0.5)
        XCTAssertGreaterThan(engine.currentTime, 6.1)
        XCTAssertEqual(engine.releasedUnready, 0)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    /// Review finding: a stopped engine whose target can never be decoded (here its file is gone; a file shorter
    /// than its header behaves alike: the round decodes nothing there) must not stay held and polling: the round
    /// that decoded for it and published nothing that holds it releases it, and `play()` then starts.
    func testAStoppedEngineReleasesATargetThatCannotBeDecoded() async throws {
        let directory = try FixtureDirectory()
        let x = try makeTrack(directory, "first", seconds: 6, seed: 103)
        let a = try makeTrack(directory, "never", seconds: 6, seed: 102)
        let engine = try makeEngine()
        try engine.load([x, a])
        try await waitUntil { !engine.isWaitingForWindow }
        XCTAssertEqual(engine.releasedUnready, 0, "the first track's window was decoded")
        // The second track was never read by the decoder (the first window ends before the first track does).
        try FileManager.default.removeItem(at: a)
        engine.skip(to: 1)
        try await waitUntil { !engine.isWaitingForWindow }
        XCTAssertFalse(engine.isWaitingForWindow, "released by the failed round, not after a deadline")
        XCTAssertEqual(engine.releasedUnready, 1)
        try engine.play()
        try await waitUntil { engine.isEngineRunning }
        XCTAssertTrue(engine.isEngineRunning, "play() does not wait for a window that will not come")
        XCTAssertFalse(engine.isWaitingForWindow)
    }

    // MARK: Attribution (onStarved)

    /// Synchronous feeding: the next track's file is gone before its PCM was decoded. The skip waits for a window
    /// that cannot come, gives up at the decode failure, and the starved frames are reported with the skip.
    func testStarvedFramesAreReportedWithTheSkipBeforeThem() throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "gone-a", seconds: 8, seed: 94)
        let b = try makeTrack(directory, "gone-b", seconds: 8, seed: 95)
        let engine = try makeEngine(background: false)
        let log = EngineLog(engine)
        try engine.load([a, b], playing: true)
        try engine.start()
        _ = try engine.renderOffline(frameCount: 24_000)
        XCTAssertTrue(log.starved.isEmpty)

        try FileManager.default.removeItem(at: b)
        engine.skip(to: 1)
        XCTAssertFalse(engine.isWaitingForWindow, "a decode failure releases the jump")
        XCTAssertEqual(engine.releasedUnready, 1)
        _ = try engine.renderOffline(frameCount: 4_096)

        let starved = engine.statistics.starvedFrames
        XCTAssertGreaterThan(starved, 0)
        XCTAssertEqual(log.starved.count, 1, "one report per render block that starved")
        XCTAssertEqual(log.starvedFrames, starved)
        XCTAssertEqual(log.starved.first?.lastEvent, .skip)
        XCTAssertEqual(log.starved.first?.releasedUnready, 1)
        let milliseconds = try XCTUnwrap(log.starved.first?.millisecondsSinceEvent)
        XCTAssertGreaterThanOrEqual(milliseconds, 0)
        XCTAssertLessThan(milliseconds, 10_000)
    }

    /// Background feeding: the reports come from the decoder's timer and add up to the starved count.
    func testBackgroundStarvedReportsAddUpToTheCount() async throws {
        let directory = try FixtureDirectory()
        let a = try makeTrack(directory, "gone-bg-a", seconds: 8, seed: 96)
        let b = try makeTrack(directory, "gone-bg-b", seconds: 8, seed: 97)
        let engine = try makeEngine()
        let log = EngineLog(engine)
        try await startPlaying(engine, [a, b])
        XCTAssertTrue(log.starved.isEmpty)

        try FileManager.default.removeItem(at: b)
        engine.seek(toSeconds: 0.25)  // an event that is not the cause
        try await renderPaced(engine, seconds: 0.2)
        engine.skip(to: 1)
        try await waitUntil { !engine.isWaitingForWindow }
        XCTAssertEqual(engine.releasedUnready, 1, "the decode failure released the jump")
        try await renderPaced(engine, seconds: 0.3)
        let starved = engine.statistics.starvedFrames
        XCTAssertGreaterThan(starved, 0)
        try await waitUntil { log.starvedFrames == starved }
        XCTAssertEqual(log.starvedFrames, starved, "the reports add up to the count")
        XCTAssertTrue(log.starved.allSatisfy { $0.lastEvent == .skip }, "\(log.starved.map(\.lastEvent))")
        XCTAssertTrue(log.starved.allSatisfy { $0.frames > 0 && $0.millisecondsSinceEvent >= 0 })
    }
}
