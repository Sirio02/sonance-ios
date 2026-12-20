import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import SonanceDSP
import XCTest

/// A hand on a paused record (ADR 0026 #4, ADR 0044), rendered offline: it sounds under the hand, comes to rest, never
/// starts to play by itself.
@MainActor
final class PlaybackEngineHandTests: XCTestCase {
    private let rate = 48_000.0
    private let block = 800  // one 60 Hz touch

    /// Kept for the whole test: its end deletes the file the engine reads.
    private var directory: FixtureDirectory?

    private func makeEngine(at seconds: Double = 3) throws -> PlaybackEngine {
        let directory = try FixtureDirectory()
        self.directory = directory
        let url = directory.file("tone.caf")
        try Fixtures.writePCM(
            [Fixtures.tone(frequency: 200, rate: rate, count: Int(10 * rate), amplitude: 0.5)], sampleRate: rate, to: url)
        let engine = try PlaybackEngine(configuration: PlaybackEngine.Configuration(
            outputSampleRate: rate, manualRendering: true, maximumFrameCount: 4_096, synchronousFeeding: true,
            managesAudioSession: false, handLingerSeconds: 0.1))
        try engine.load([url], startSeconds: seconds)
        return engine
    }

    /// Turns the record by `turns` per second for `touches` 60 Hz touches; returns what sounded.
    private func turn(
        _ engine: PlaybackEngine, turnsPerSecond: Double, touches: Int, from start: Double = 1_000
    ) throws -> [Float] {
        var output: [Float] = []
        for touch in 1...touches {
            engine.controller.move(
                deltaAngle: turnsPerSecond / 60 * 2 * Double.pi, timestamp: start + Double(touch) / 60)
            output += try engine.renderOffline(frameCount: block)[0]
        }
        return output
    }

    private func largestStep(_ samples: [Float]) -> Float {
        zip(samples, samples.dropFirst()).map { abs($1 - $0) }.max() ?? 0
    }

    func testThePausedRecordSoundsUnderTheHandAndComesToRest() async throws {
        let engine = try makeEngine()
        XCTAssertFalse(engine.isEngineRunning)
        XCTAssertTrue(engine.handDown())
        XCTAssertTrue(engine.isEngineRunning)
        XCTAssertFalse(engine.isPlaying, "a touch is not a play")
        var heard: [Float] = try engine.renderOffline(frameCount: 4_800)[0]
        XCTAssertTrue(heard.allSatisfy { $0 == 0 }, "silent until the hand takes hold")
        XCTAssertEqual(engine.currentTime, 3, accuracy: 1e-6)

        XCTAssertTrue(engine.handEngaged())
        engine.controller.begin(angle: 0, timestamp: 1_000)
        heard += try turn(engine, turnsPerSecond: 0.5, touches: 60)
        XCTAssertGreaterThan(heard.suffix(24_000).map { abs($0) }.max() ?? 0, 0.4, "it sounds under the hand")
        heard += try engine.renderOffline(frameCount: 9_600)[0]  // the finger rests
        XCTAssertEqual(engine.currentTime, 3 + 0.9, accuracy: 0.02, "half a turn = 0.9 s of audio")

        // Back, then the finger leaves.
        heard += try turn(engine, turnsPerSecond: -0.5, touches: 30, from: 1_002)
        engine.controller.end(angularVelocity: -Double.pi, timestamp: 1_002.5)
        engine.handUp()
        heard += try engine.renderOffline(frameCount: 24_000)[0]
        XCTAssertEqual(engine.platterState.platter.rate, 0, "friction stopped it")
        XCTAssertEqual(engine.platterState.platter.mode, .coupled)
        let rest: Double = engine.currentTime
        XCTAssertLessThan(rest, 3.6)
        XCTAssertFalse(engine.isPlaying)

        try await Task.sleep(for: .milliseconds(600))
        heard += try engine.renderOffline(frameCount: 4_800)[0]
        let after = try engine.renderOffline(frameCount: 4_800)[0]
        XCTAssertTrue(after.allSatisfy { $0 == 0 }, "the gate closed")
        XCTAssertFalse(engine.takesHand, "the engine went back to sleep")
        XCTAssertEqual(engine.currentTime, rest, accuracy: 1e-6)
        XCTAssertLessThan(largestStep(heard), 0.03, "no click: the tone's own steps stay under 0.014 at normal speed")
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    func testATapLeavesNoSoundAndPlayTakesOver() async throws {
        let engine = try makeEngine()
        XCTAssertTrue(engine.handDown())
        XCTAssertTrue(try engine.renderOffline(frameCount: 4_800)[0].allSatisfy { $0 == 0 })
        try engine.play()  // the tap
        engine.handUp()
        XCTAssertTrue(engine.isPlaying)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(engine.isPlaying, "the hand's rest does not stop a playing record")
        let output = try engine.renderOffline(frameCount: 96_000)[0]
        XCTAssertGreaterThan(output.suffix(4_800).map { abs($0) }.max() ?? 0, 0.4)
        XCTAssertGreaterThan(engine.currentTime, 4, "the motor runs")
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    func testAPlayDuringTheHandGoesOnAfterIt() throws {
        let engine = try makeEngine()
        engine.handDown()
        engine.handEngaged()
        engine.controller.begin(angle: 0, timestamp: 1_000)
        _ = try turn(engine, turnsPerSecond: 0.3, touches: 20)
        try engine.play()
        XCTAssertTrue(engine.takesHand)
        engine.controller.end(angularVelocity: 0, timestamp: 1_000.4)
        engine.handUp()
        _ = try engine.renderOffline(frameCount: 48_000)
        XCTAssertEqual(engine.platterState.platter.rate, 1, accuracy: 1e-9)
    }

    func testAPauseOrAStopTakesTheHandAway() throws {
        let engine = try makeEngine()
        engine.handDown()
        XCTAssertTrue(engine.takesHand)
        engine.pause()
        XCTAssertFalse(engine.takesHand)
        XCTAssertFalse(engine.handEngaged())
        engine.handDown()  // braking: the hand may take it again
        XCTAssertTrue(engine.takesHand)
        engine.handStopped()
        XCTAssertFalse(engine.takesHand)
    }

    func testWithNothingLoadedTheHandIsRefused() throws {
        let engine = try PlaybackEngine(configuration: PlaybackEngine.Configuration(
            outputSampleRate: rate, manualRendering: true, synchronousFeeding: true, managesAudioSession: false))
        XCTAssertFalse(engine.handDown())
        XCTAssertFalse(engine.isEngineRunning)
        XCTAssertFalse(engine.handEngaged())
    }
}
