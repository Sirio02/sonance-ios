import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import XCTest

// Slice 7.5: which part of a file the mood measurement reads. The numbers are checked in `MoodAnalyzerTests`.
final class MoodProbeTests: XCTestCase {
    /// 80 s at 8 kHz: 1 s of a loud high tone at each end, a quieter low one between. Only the middle 75 s count.
    func testOnlyTheMiddleOfALongFileIsRead() async throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("long.wav")
        let edge: [Float] = Fixtures.tone(frequency: 3_000, rate: 8_000, count: 8_000, amplitude: 0.9)
        let middle: [Float] = Fixtures.tone(frequency: 500, rate: 8_000, count: 78 * 8_000, amplitude: 0.25)
        try Fixtures.writePCM([edge + middle + edge], sampleRate: 8_000, to: url, bitDepth: 16)
        let found: MoodFeatures? = try await MoodProbe.measure(url: url)
        let features: MoodFeatures = try XCTUnwrap(found)
        XCTAssertEqual(features.energyDB, -15.05, accuracy: 0.1)
        XCTAssertEqual(features.brightnessHz, 500, accuracy: 20)
        XCTAssertNil(features.tempo)
    }

    /// The mean of the two channels: a tone in one only is 6 dB lower.
    func testAShortStereoFileIsReadWhole() async throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("stereo.caf")
        let tone: [Float] = Fixtures.tone(frequency: 1_000, rate: 44_100, count: 132_300)
        try Fixtures.writePCM([tone, [Float](repeating: 0, count: tone.count)], sampleRate: 44_100, to: url)
        let found: MoodFeatures? = try await MoodProbe.measure(url: url)
        XCTAssertEqual(try XCTUnwrap(found).energyDB, -15.05, accuracy: 0.1)
    }

    func testSilenceGivesNothingAndAFileThatIsNotAudioThrows() async throws {
        let directory = try FixtureDirectory()
        let silent: URL = directory.file("silent.caf")
        try Fixtures.writePCM([[Float](repeating: 0, count: 96_000)], sampleRate: 48_000, to: silent)
        let nothing: MoodFeatures? = try await MoodProbe.measure(url: silent)
        XCTAssertNil(nothing)

        let text: URL = directory.file("text.wav")
        try Data("not audio".utf8).write(to: text)
        do {
            _ = try await MoodProbe.measure(url: text)
            XCTFail("a reading")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
    }

    func testACancelledTaskThrows() async throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("tone.caf")
        try Fixtures.writePCM(
            [Fixtures.tone(frequency: 440, rate: 48_000, count: 96_000)], sampleRate: 48_000, to: url)
        let task = Task { () async throws -> MoodFeatures? in
            while !Task.isCancelled { await Task.yield() }
            return try await MoodProbe.measure(url: url)
        }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("a reading")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }
}
