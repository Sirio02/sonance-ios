import Foundation
import SonanceAudio
import XCTest

/// The finished sound taken out of the real engine, offline (ADR 0070). The ring itself is tested in `SonanceDSPTests`. Offline
/// buffers carry no host time and a tap's buffers come when they like: both are looked at on the phone.
@MainActor
final class OutputCaptureTests: XCTestCase {
    private static let rate: Double = 48_000

    private func makeEngine(outputSampleRate: Double? = 48_000) throws -> PlaybackEngine {
        try PlaybackEngine(configuration: PlaybackEngine.Configuration(
            outputSampleRate: outputSampleRate, manualRendering: true, maximumFrameCount: 1_024, synchronousFeeding: true,
            managesAudioSession: false))
    }

    private func makeNoise(
        _ directory: FixtureDirectory, frames: Int, rate: Double = 48_000
    ) throws -> (url: URL, pcm: [[Float]]) {
        let url: URL = directory.file("noise-\(Int(rate)).caf")
        let pcm: [[Float]] = [Fixtures.noise(count: frames, seed: 1), Fixtures.noise(count: frames, seed: 2)]
        try Fixtures.writePCM(pcm, sampleRate: rate, to: url)
        return (url, pcm)
    }

    /// Everything there is to read, in pieces of 1 000 frames, and the index of its first frame.
    private func readAll(_ capture: OutputCapture) -> (first: UInt64?, samples: [Int16]) {
        var piece = [Int16](repeating: 0, count: 2_000)
        var samples: [Int16] = []
        var first: UInt64?
        while true {
            let chunk: OutputCaptureChunk = piece.withUnsafeMutableBufferPointer { buffer -> OutputCaptureChunk in
                capture.read(into: buffer.baseAddress!, capacityFrames: 1_000)
            }
            if chunk.frames == 0 { return (first, samples) }
            XCTAssertEqual(chunk.firstFrame, (first ?? chunk.firstFrame) + UInt64(samples.count / 2), "continuous")
            if first == nil { first = chunk.firstFrame }
            samples.append(contentsOf: piece[0..<(2 * chunk.frames)])
        }
    }

    private func assertSame(
        _ samples: [Int16], _ pcm: [[Float]], _ range: Range<Int>, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertEqual(samples.count, 2 * range.count, file: file, line: line)
        guard samples.count == 2 * range.count else { return }
        var wrong = 0
        for (place, frame) in range.enumerated() {
            for channel in 0..<2 where samples[2 * place + channel] != Int16((pcm[channel][frame] * 32_768).rounded()) {
                wrong += 1
            }
        }
        XCTAssertEqual(wrong, 0, "samples that differ", file: file, line: line)
    }

    func testTheRingGivesTheFinishedSoundAndSilencesThePhoneOnlyMeanwhile() throws {
        let directory = try FixtureDirectory()
        let noise = try makeNoise(directory, frames: 96_000)
        let engine: PlaybackEngine = try makeEngine()
        try engine.load([PlaybackEngine.Source(url: noise.url)], playing: true)
        try engine.start()
        let before: [[Float]] = try engine.renderOffline(frameCount: 12_000)
        assertBitExact(before[0][...], noise.pcm[0][0..<12_000], "before")

        let heard: OutputCapture = engine.startOutputCapture(.renderRing, silencesLocalOutput: false)
        XCTAssertEqual(heard.source, .renderRing)
        XCTAssertEqual(heard.sampleRate, Self.rate)
        XCTAssertEqual(heard.generation, 0)
        let along: [[Float]] = try engine.renderOffline(frameCount: 12_000)
        assertBitExact(along[1][...], noise.pcm[1][12_000..<24_000], "the phone plays on")
        let first = readAll(heard)
        XCTAssertEqual(first.first, 0)
        assertSame(first.samples, noise.pcm, 12_000..<24_000)
        XCTAssertGreaterThan(heard.lastChunkFrames, 0)

        // A second capture takes the place of the first one and counts from 0.
        let silent: OutputCapture = engine.startOutputCapture(.renderRing, silencesLocalOutput: true)
        let muted: [[Float]] = try engine.renderOffline(frameCount: 24_000)
        XCTAssertTrue(muted[0].allSatisfy { (x: Float) -> Bool in x == 0 })
        XCTAssertTrue(muted[1].allSatisfy { (x: Float) -> Bool in x == 0 })
        let second = readAll(silent)
        XCTAssertEqual(second.first, 0)
        assertSame(second.samples, noise.pcm, 24_000..<48_000)
        XCTAssertEqual(silent.lostFrames, 0)
        XCTAssertNil(readAll(heard).first, "an ended capture gives nothing")

        engine.stopOutputCapture()
        let after: [[Float]] = try engine.renderOffline(frameCount: 24_000)
        assertBitExact(after[0][...], noise.pcm[0][48_000..<72_000], "after")
        XCTAssertNil(readAll(silent).first)
        XCTAssertEqual(engine.statistics.starvedFrames, 0)
    }

    func testTheAppsSlowFadesReachTheRing() throws {
        let directory = try FixtureDirectory()
        let noise = try makeNoise(directory, frames: 96_000)
        let engine: PlaybackEngine = try makeEngine()
        try engine.load([PlaybackEngine.Source(url: noise.url)], playing: true)
        try engine.start()
        let capture: OutputCapture = engine.startOutputCapture(.renderRing, silencesLocalOutput: true)
        engine.outputVolume = 0
        _ = try engine.renderOffline(frameCount: 4_000)
        let samples: [Int16] = readAll(capture).samples
        XCTAssertEqual(samples.count, 8_000)
        XCTAssertTrue(samples[2_000...].allSatisfy { (x: Int16) -> Bool in x == 0 }, "silent after 20 ms")
        engine.outputVolume = 1
        _ = try engine.renderOffline(frameCount: 4_000)
        let back: [Int16] = readAll(capture).samples
        assertSame(Array(back[4_000...]), noise.pcm, 6_000..<8_000)
    }

    func testAnotherSampleRateStartsTheStreamAgain() throws {
        let directory = try FixtureDirectory()
        let noise = try makeNoise(directory, frames: 44_100, rate: 44_100)
        let engine: PlaybackEngine = try makeEngine(outputSampleRate: nil)
        XCTAssertEqual(engine.sampleRate, 48_000)
        let capture: OutputCapture = engine.startOutputCapture(.renderRing, silencesLocalOutput: true)
        try engine.load([PlaybackEngine.Source(url: noise.url)], playing: true)
        XCTAssertEqual(engine.sampleRate, 44_100)
        XCTAssertNil(readAll(capture).first)  // this read takes the new stream up
        XCTAssertEqual(capture.generation, 1)
        XCTAssertEqual(capture.sampleRate, 44_100)
        try engine.start()
        let output: [[Float]] = try engine.renderOffline(frameCount: 4_096)
        XCTAssertTrue(output[0].allSatisfy { (x: Float) -> Bool in x == 0 })
        let got = readAll(capture)
        XCTAssertEqual(got.first, 0)
        XCTAssertGreaterThan(got.samples.count, 2 * 2_000)
        assertSame(got.samples, noise.pcm, 0..<(got.samples.count / 2))
    }

    func testTheTapLeavesTheOutputAlone() throws {
        let directory = try FixtureDirectory()
        let noise = try makeNoise(directory, frames: 48_000)
        let engine: PlaybackEngine = try makeEngine()
        try engine.load([PlaybackEngine.Source(url: noise.url)], playing: true)
        let capture: OutputCapture = engine.startOutputCapture(.mixerTap, silencesLocalOutput: true)
        XCTAssertEqual(capture.source, .mixerTap)
        try engine.start()
        let with: [[Float]] = try engine.renderOffline(frameCount: 12_000)
        assertBitExact(with[0][...], noise.pcm[0][0..<12_000], "with the tap")
        engine.stopOutputCapture()
        let without: [[Float]] = try engine.renderOffline(frameCount: 12_000)
        assertBitExact(without[0][...], noise.pcm[0][12_000..<24_000], "without it")
    }
}
