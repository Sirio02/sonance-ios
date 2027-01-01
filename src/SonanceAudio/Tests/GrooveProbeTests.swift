import AVFoundation
import Foundation
import SonanceAudio
import XCTest

/// The volume of a file over its length (ADR 0058). Synthetic files only.
final class GrooveProbeTests: XCTestCase {
    /// Two seconds quiet, two loud, longer than one piece; the last stretch is not whole.
    func testAQuietAndALoudHalf() async throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("halves.caf")
        let tone: [Float] = Fixtures.tone(frequency: 1_000, rate: 48_000, count: 194_400)  // amplitude 0.5
        let halves: [Float] = tone.enumerated().map { (item: (offset: Int, element: Float)) -> Float in
            item.offset < 96_000 ? item.element * 0.1 : item.element
        }
        try Fixtures.writePCM([halves, halves], sampleRate: 48_000, to: url)
        let reading: GrooveReading = try await GrooveProbe.measure(url: url)
        XCTAssertEqual(reading.seconds, 4.05, accuracy: 1e-6)
        XCTAssertEqual(reading.rms.count, 41)
        for value: Float in reading.rms.prefix(20) { XCTAssertEqual(value, 0.0354, accuracy: 0.001) }
        for value: Float in reading.rms.suffix(21) { XCTAssertEqual(value, 0.3536, accuracy: 0.003) }
    }

    func testAMonoFileReadsLikeTheSameInTwoChannels() async throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("mono.wav")
        try Fixtures.writePCM(
            [Fixtures.tone(frequency: 441, rate: 44_100, count: 44_100)], sampleRate: 44_100, to: url, bitDepth: 16)
        let reading: GrooveReading = try await GrooveProbe.measure(url: url)
        XCTAssertEqual(reading.rms.count, 10)
        for value: Float in reading.rms { XCTAssertEqual(value, 0.3536, accuracy: 0.003) }
    }

    func testAFileThatIsNotAudioThrows() async throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("text.m4a")
        try Data("not audio".utf8).write(to: url)
        do {
            _ = try await GrooveProbe.measure(url: url)
            XCTFail("it read a text file")
        } catch {}
    }
}
