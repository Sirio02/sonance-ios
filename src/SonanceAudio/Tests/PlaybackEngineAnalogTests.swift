import Foundation
import SonanceAudio
import XCTest

/// "Analogico" (ADR 0067) in the real engine, offline: off it leaves the samples alone, on it is heard, and the record's stop
/// silences it. The sound itself is tested in `SonanceDSPTests`.
@MainActor
final class PlaybackEngineAnalogTests: XCTestCase {
    private static let rate: Double = 48_000

    private func makeEngine() throws -> PlaybackEngine {
        try PlaybackEngine(configuration: PlaybackEngine.Configuration(
            outputSampleRate: Self.rate, manualRendering: true, maximumFrameCount: 1_024, synchronousFeeding: true,
            managesAudioSession: false))
    }

    private func highest(_ samples: ArraySlice<Float>) -> Float {
        samples.reduce(0) { (top: Float, x: Float) -> Float in max(top, abs(x)) }
    }

    func testOffExactOnHeardOffExactAgain() throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("noise.caf")
        let pcm: [[Float]] = [
            Fixtures.noise(count: 96_000, seed: 1).map { (x: Float) -> Float in x * 0.5 },
            Fixtures.noise(count: 96_000, seed: 2).map { (x: Float) -> Float in x * 0.5 },
        ]
        try Fixtures.writePCM(pcm, sampleRate: Self.rate, to: url)
        let engine: PlaybackEngine = try makeEngine()
        XCTAssertFalse(engine.isAnalog)
        try engine.load([PlaybackEngine.Source(url: url)], playing: true)
        try engine.start()
        let plain: [[Float]] = try engine.renderOffline(frameCount: 24_000)
        assertBitExact(plain[0][...], pcm[0][0..<24_000], "before")
        engine.isAnalog = true
        let warm: [[Float]] = try engine.renderOffline(frameCount: 24_000)
        XCTAssertNotEqual(Array(warm[0][12_000...]), Array(pcm[0][36_000..<48_000]))
        engine.isAnalog = false
        let after: [[Float]] = try engine.renderOffline(frameCount: 48_000)
        assertBitExact(after[0][9_600...], pcm[0][57_600..<96_000], "after")
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    func testThePausedRecordHasNoNoise() throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("silence.caf")
        try Fixtures.writePCM([[Float](repeating: 0, count: 480_000)], sampleRate: Self.rate, to: url)
        let engine: PlaybackEngine = try makeEngine()
        engine.isAnalog = true
        try engine.load([PlaybackEngine.Source(url: url)], playing: true)
        try engine.start()
        let turning: [[Float]] = try engine.renderOffline(frameCount: 48_000)
        XCTAssertGreaterThan(highest(turning[0][24_000...]), 0.001, "the groove is heard under a silent track")
        engine.pause()
        let still: [[Float]] = try engine.renderOffline(frameCount: 144_000)
        XCTAssertLessThan(highest(still[0][120_000...]), 0.000_01)
    }
}
