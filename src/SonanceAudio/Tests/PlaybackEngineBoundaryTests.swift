import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import SonanceDSP
import XCTest

// The frames around the boundary between two tracks (the guards of `PCMFeeder`). Two tracks of one constant level: any
// frame that is missing or comes from another track leaves that level. Offline manual rendering, synchronous feeding.

@MainActor
final class PlaybackEngineBoundaryTests: XCTestCase {
    private static let rate = 48_000.0

    private func makeEngine() throws -> PlaybackEngine {
        let configuration = PlaybackEngine.Configuration(
            outputSampleRate: Self.rate, manualRendering: true, maximumFrameCount: 1_024, synchronousFeeding: true,
            managesAudioSession: false)
        return try PlaybackEngine(configuration: configuration)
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

    /// A 44.1 kHz track in a 48 kHz engine is read between its frames, so the frames around the boundary come from the
    /// guards, in both directions.
    func testTheHandTakesTheRecordBackOverTheBoundaryWithoutAGap() throws {
        for (rateA, rateB) in [(44_100.0, 44_100.0), (44_100.0, 48_000.0), (48_000.0, 44_100.0)] {
            let directory = try FixtureDirectory()
            let a: URL = try makeLevel(directory, "a", seconds: 3, level: 0.2, rate: rateA)
            let b: URL = try makeLevel(directory, "b", seconds: 3, level: 0.2, rate: rateB)
            let engine = try makeEngine()
            try engine.load([a, b], startSeconds: 2.5, playing: true)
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

    /// The current window was decoded with the head of the track that followed then as its tail guard.
    func testAGuardOfAReplacedTrackIsNotReused() throws {
        let directory = try FixtureDirectory()
        let a: URL = try makeLevel(directory, "a", seconds: 3, level: 0.2, rate: 44_100)
        let other: URL = try makeLevel(directory, "other", seconds: 3, level: 0.1, rate: 44_100)
        let b: URL = try makeLevel(directory, "b", seconds: 3, level: 0.2, rate: 44_100)
        let engine = try makeEngine()
        try engine.load([a, other], startSeconds: 2, playing: true)
        try engine.start()
        let ids: [UInt64] = engine.tracks.map(\.id)
        var output: [Float] = try engine.renderOffline(frameCount: frames(0.5))[0]

        let same: [PlaybackEngine.Track] = try engine.setUpcoming(after: ids[0], urls: [other], loopCurrent: false)
        XCTAssertEqual(same.map(\.id), [ids[1]], "the same file is kept")
        let new: [PlaybackEngine.Track] = try engine.setUpcoming(after: ids[0], urls: [b], loopCurrent: false)
        XCTAssertNotEqual(new.first?.id, ids[1], "another file: a new track")

        output += try engine.renderOffline(frameCount: frames(1))[0]
        XCTAssertEqual(engine.currentIndex, 1)
        assertConstant(output, 0.2, "across the boundary")
        assertHealthy(engine)
    }
}
