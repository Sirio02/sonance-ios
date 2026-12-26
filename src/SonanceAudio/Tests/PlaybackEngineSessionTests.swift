import AVFoundation
import Dispatch
import Foundation
@testable import SonanceAudio
import SonanceCore
import SonanceDSP
import Synchronization
import XCTest

/// A stand-in for the audio session: another app that plays or not, activations that wait for the test, refusals.
private final class FakeSession: PlaybackSession, @unchecked Sendable {
    enum Call: Equatable, Sendable {
        case activate(onMain: Bool)
        case deactivate(onMain: Bool)
    }

    struct Refused: Error {}

    private struct State: Sendable {
        var otherPlays = false
        var refuses = false
        /// Activations and deactivations off the main thread wait for `finishOne()`.
        var waits = false
        var calls: [Call] = []
        var active = false
    }

    private let state = Mutex<State>(State())
    private let gate = DispatchSemaphore(value: 0)

    init(otherPlays: Bool, waits: Bool = false, refuses: Bool = false) {
        state.withLock { s in
            s.otherPlays = otherPlays
            s.waits = waits
            s.refuses = refuses
        }
    }

    var calls: [Call] { state.withLock { s in s.calls } }
    var isActive: Bool { state.withLock { s in s.active } }
    /// Lets one waiting call end.
    func finishOne() { gate.signal() }

    var isOtherAudioPlaying: Bool { state.withLock { s in s.otherPlays } }

    func setCategory() throws {}

    func activate() throws {
        let onMain: Bool = Thread.isMainThread
        let waits: Bool = state.withLock { s in
            s.calls.append(.activate(onMain: onMain))
            return s.waits && !onMain
        }
        if waits { gate.wait() }
        let refused: Bool = state.withLock { s in
            if s.refuses { return true }
            s.active = true
            s.otherPlays = false
            return false
        }
        if refused { throw Refused() }
    }

    func deactivate() throws {
        let onMain: Bool = Thread.isMainThread
        let waits: Bool = state.withLock { s in
            s.calls.append(.deactivate(onMain: onMain))
            return s.waits && !onMain
        }
        if waits { gate.wait() }
        state.withLock { s in
            s.active = false
            s.otherPlays = true
        }
    }
}

/// What the engine told the app.
@MainActor
private final class PlayLog {
    var changes = 0
    var failures = 0
    var refusals = 0

    init(_ engine: PlaybackEngine) {
        engine.onStateChange = { self.changes += 1 }
        engine.onPlayFailed = { (error: any Error) in
            self.failures += 1
            if error is FakeSession.Refused { self.refusals += 1 }
        }
    }
}

/// A play over another app activates the session off the main actor (slice 9.0): what comes meanwhile wins, the session is
/// never left active with nothing playing, and every other play starts in the call as before.
@MainActor
final class PlaybackEngineSessionTests: XCTestCase {
    private let rate = 48_000.0
    /// Kept for the whole test: its end deletes the files the engine reads.
    private var directory: FixtureDirectory?

    private func makeEngine(_ session: FakeSession, synchronous: Bool = true) throws -> PlaybackEngine {
        let directory = try FixtureDirectory()
        self.directory = directory
        var urls: [URL] = []
        for index in 0..<2 {
            let url: URL = directory.file("session\(index).caf")
            try Fixtures.writePCM(
                [Fixtures.tone(frequency: 200, rate: rate, count: Int(3 * rate), amplitude: 0.5)], sampleRate: rate,
                to: url)
            urls.append(url)
        }
        let engine = try PlaybackEngine(
            configuration: PlaybackEngine.Configuration(
                outputSampleRate: rate, manualRendering: true, maximumFrameCount: 4_096,
                synchronousFeeding: synchronous, managesAudioSession: false),
            session: session)
        try engine.load(urls)
        return engine
    }

    private func waitUntil(_ what: String, line: UInt = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<2_000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("never: \(what)", line: line)
    }

    /// A play over another app whose activation is under way.
    private func playInFlight(_ engine: PlaybackEngine, _ session: FakeSession) async throws {
        try engine.play()
        try await waitUntil("the activation begins") { session.calls.count == 1 }
        XCTAssertEqual(session.calls, [.activate(onMain: false)])
        XCTAssertTrue(engine.isActivatingSession)
        XCTAssertFalse(engine.isEngineRunning)
    }

    private func loudest(_ engine: PlaybackEngine) throws -> Float {
        try engine.renderOffline(frameCount: 48_000)[0].map { abs($0) }.max() ?? 0
    }

    // MARK: The ordinary play

    func testWithNoOtherAppThePlayStartsInTheCall() throws {
        let session = FakeSession(otherPlays: false)
        let engine = try makeEngine(session)
        try engine.play()
        XCTAssertEqual(session.calls, [.activate(onMain: true)])
        XCTAssertTrue(engine.isEngineRunning)
        XCTAssertTrue(engine.isPlaying)
        XCTAssertFalse(engine.isActivatingSession)
        XCTAssertGreaterThan(try loudest(engine), 0.4)
    }

    func testAnOrdinaryRefusalIsThrown() throws {
        let session = FakeSession(otherPlays: false, refuses: true)
        let engine = try makeEngine(session)
        XCTAssertThrowsError(try engine.play()) { (error: any Error) in XCTAssertTrue(error is FakeSession.Refused) }
        XCTAssertFalse(engine.isPlaying)
        XCTAssertFalse(engine.isEngineRunning)
    }

    func testARunningEngineNeverTakesTheDetour() throws {
        let session = FakeSession(otherPlays: true)
        let engine = try makeEngine(session)
        try engine.start()  // as while the record brakes
        try engine.play()
        XCTAssertEqual(session.calls, [.activate(onMain: true)])
        XCTAssertTrue(engine.isPlaying)
    }

    // MARK: Over another app

    func testOverAnotherAppTheSoundStartsOnceTheSessionIsActive() async throws {
        let session = FakeSession(otherPlays: true, waits: true)
        let engine = try makeEngine(session)
        let log = PlayLog(engine)
        try await playInFlight(engine, session)
        XCTAssertTrue(engine.isPlaying, "the app sees the play at once")
        XCTAssertFalse(engine.takesHand)
        XCTAssertFalse(engine.handDown(), "a hand waits too: it must not activate the session beside the play")
        session.finishOne()
        try await waitUntil("the engine starts") { engine.isEngineRunning && !engine.isActivatingSession }
        XCTAssertEqual(log.changes, 1)
        XCTAssertEqual(log.failures, 0)
        XCTAssertTrue(engine.isPlaying)
        XCTAssertTrue(engine.takesHand)
        XCTAssertGreaterThan(try loudest(engine), 0.4)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
        XCTAssertEqual(session.calls.count, 1)
    }

    func testARefusalArrivesLater() async throws {
        let session = FakeSession(otherPlays: true, waits: true, refuses: true)
        let engine = try makeEngine(session)
        let log = PlayLog(engine)
        try await playInFlight(engine, session)
        session.finishOne()
        try await waitUntil("the refusal") { log.failures == 1 }
        XCTAssertEqual(log.refusals, 1)
        XCTAssertEqual(log.changes, 1)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertFalse(engine.isEngineRunning)
        XCTAssertFalse(engine.isActivatingSession)
        XCTAssertEqual(session.calls.count, 1, "nothing was taken: nothing to give back")
    }

    /// Every way the play can be withdrawn while the session is being activated.
    func testWhatStopsThePlayMeanwhileWins() async throws {
        let stops: [(name: String, stop: @MainActor (PlaybackEngine) throws -> Void)] = [
            ("pause", { (engine: PlaybackEngine) in engine.pause() }),
            ("stop at once", { (engine: PlaybackEngine) in engine.pauseAtOnce() }),
            ("interruption", { (engine: PlaybackEngine) in engine.interruptionBegan() }),
            ("load", { (engine: PlaybackEngine) in try engine.load([engine.tracks[1].url]) }),
        ]
        for (name, stop) in stops {
            let session = FakeSession(otherPlays: true, waits: true)
            let engine = try makeEngine(session)
            try await playInFlight(engine, session)
            try stop(engine)
            XCTAssertFalse(engine.isPlaying, name)
            session.finishOne()
            try await waitUntil("\(name): the session is given back") { session.calls.count == 2 }
            XCTAssertEqual(session.calls.last, .deactivate(onMain: false), name)
            session.finishOne()
            try await waitUntil("\(name): the end") { !engine.isActivatingSession }
            XCTAssertFalse(session.isActive, name)
            XCTAssertFalse(engine.isEngineRunning, name)
            XCTAssertFalse(engine.isPlaying, name)
        }
    }

    func testAPauseAndAPlayMeanwhileShareTheActivation() async throws {
        let session = FakeSession(otherPlays: true, waits: true)
        let engine = try makeEngine(session)
        try await playInFlight(engine, session)
        engine.pause()
        try engine.play()
        try engine.play()
        session.finishOne()
        try await waitUntil("the engine starts") { engine.isEngineRunning && !engine.isActivatingSession }
        XCTAssertTrue(engine.isPlaying)
        XCTAssertEqual(session.calls.count, 1)
        XCTAssertGreaterThan(try loudest(engine), 0.4)
    }

    func testAPlayWhileTheSessionIsGivenBackTakesItAgain() async throws {
        let session = FakeSession(otherPlays: true, waits: true)
        let engine = try makeEngine(session)
        try await playInFlight(engine, session)
        engine.pause()
        session.finishOne()
        try await waitUntil("the session is given back") { session.calls.count == 2 }
        try engine.play()
        XCTAssertTrue(engine.isPlaying)
        XCTAssertFalse(engine.isEngineRunning)
        session.finishOne()
        try await waitUntil("a second activation") { session.calls.count == 3 }
        session.finishOne()
        try await waitUntil("the engine starts") { engine.isEngineRunning && !engine.isActivatingSession }
        XCTAssertEqual(session.calls, [.activate(onMain: false), .deactivate(onMain: false), .activate(onMain: false)])
        XCTAssertTrue(session.isActive)
        XCTAssertTrue(engine.isPlaying)
    }

    func testATrackChangeMeanwhileIsTheTrackThatSounds() async throws {
        let session = FakeSession(otherPlays: true, waits: true)
        let engine = try makeEngine(session)
        try await playInFlight(engine, session)
        engine.skip(to: 1)
        XCTAssertTrue(engine.isPlaying)
        session.finishOne()
        try await waitUntil("the engine starts") { engine.isEngineRunning && !engine.isActivatingSession }
        XCTAssertGreaterThan(try loudest(engine), 0.4)
        XCTAssertEqual(engine.currentIndex, 1)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    /// As on the device: the decoder works by itself, and the new track may not be decoded yet when the session is active.
    func testAStartThatWaitsForItsWindowEndsTheActivationToo() async throws {
        let session = FakeSession(otherPlays: true, waits: true)
        let engine = try makeEngine(session, synchronous: false)
        try await playInFlight(engine, session)
        engine.skip(to: 1)
        session.finishOne()
        try await waitUntil("the engine starts") { engine.isEngineRunning && !engine.isActivatingSession }
        XCTAssertTrue(engine.isPlaying)
        XCTAssertFalse(engine.isWaitingForWindow)
        XCTAssertTrue(session.isActive)
        XCTAssertEqual(session.calls.count, 1)
    }

    /// The new track comes while the first one waits for its window, with the session active already: it must be heard.
    func testALoadDuringTheWaitForTheWindowIsHeard() async throws {
        let session = FakeSession(otherPlays: true, waits: true)
        let engine = try makeEngine(session, synchronous: false)
        try await playInFlight(engine, session)
        engine.skip(to: 1)
        session.finishOne()
        try await waitUntil("the session is active") { session.isActive }
        for _ in 0..<200 where !engine.isEngineRunning && !engine.isWaitingForWindow { await Task.yield() }
        try engine.load([engine.tracks[1].url], startSeconds: 1)
        try engine.play()
        try await waitUntil("the engine starts") { engine.isEngineRunning && !engine.isActivatingSession }
        XCTAssertTrue(engine.isPlaying)
        try await waitUntil("the window") { !engine.isWaitingForWindow }
        XCTAssertGreaterThan(try loudest(engine), 0.4)
    }

    /// As the app does for a track outside the engine's window.
    func testALoadAndAPlayMeanwhileStartTheNewTrack() async throws {
        let session = FakeSession(otherPlays: true, waits: true)
        let engine = try makeEngine(session)
        try await playInFlight(engine, session)
        try engine.load([engine.tracks[1].url], startSeconds: 1)
        try engine.play()
        session.finishOne()
        try await waitUntil("the engine starts") { engine.isEngineRunning && !engine.isActivatingSession }
        XCTAssertEqual(session.calls.count, 1)
        XCTAssertGreaterThan(try loudest(engine), 0.4)
        XCTAssertGreaterThan(engine.currentTime, 1)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }
}
