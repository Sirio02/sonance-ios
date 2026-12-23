import AVFoundation
import Foundation
import SonanceAudio
import SonanceDSP
import XCTest

// Slice 7.4: the loudness of a file (ADR 0050 #5). The numbers of the standard are checked in `LoudnessMeterTests`
// (SonanceDSP, Linux too); here the way from a file to the meter. Synthetic files only.
final class LoudnessProbeTests: XCTestCase {
    /// The meter on samples already in memory, all at once.
    private func wholeMeter(_ pcm: [[Float]], rate: Double) -> LoudnessMeter {
        var meter = LoudnessMeter(sampleRate: rate, channels: pcm.count)
        pcm[0].withUnsafeBufferPointer { (left: UnsafeBufferPointer<Float>) in
            pcm[pcm.count - 1].withUnsafeBufferPointer { (right: UnsafeBufferPointer<Float>) in
                guard let l = left.baseAddress, let r = right.baseAddress else { return }
                meter.add(left: l, right: r, count: left.count)
            }
        }
        return meter
    }

    /// A sine of amplitude 0.5 is -6.02 dBFS: -6.02 LUFS in two channels. A mono file is played by both speakers: the same.
    func testATonesLoudnessInStereoAndMono() async throws {
        let directory = try FixtureDirectory()
        let tone: [Float] = Fixtures.tone(frequency: 997, rate: 48_000, count: 144_000)
        let stereo: URL = directory.file("stereo.caf")
        try Fixtures.writePCM([tone, tone], sampleRate: 48_000, to: stereo)
        let two: LoudnessReading = try await LoudnessProbe.measure(url: stereo)
        XCTAssertEqual(try XCTUnwrap(two.lufs), -6.02, accuracy: 0.03)
        XCTAssertEqual(two.peak, 0.5, accuracy: 1e-3)

        let mono: URL = directory.file("mono.wav")
        let slower: [Float] = Fixtures.tone(frequency: 997, rate: 44_100, count: 132_300)
        try Fixtures.writePCM([slower], sampleRate: 44_100, to: mono, bitDepth: 16)
        let one: LoudnessReading = try await LoudnessProbe.measure(url: mono)
        XCTAssertEqual(try XCTUnwrap(one.lufs), -6.02, accuracy: 0.03)
        XCTAssertEqual(one.peak, 0.5, accuracy: 1e-3)
    }

    /// Longer than one piece, the two channels different: read in pieces like all at once, each channel once.
    func testReadingInPiecesGivesTheSameAsTheWholeFile() async throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("chord.caf")
        let count = 200_123
        let pcm: [[Float]] = [
            Fixtures.chord(rate: 44_100, count: count, seed: 1), Fixtures.noise(count: count, seed: 2, amplitude: 0.1),
        ]
        try Fixtures.writePCM(pcm, sampleRate: 44_100, to: url)
        let reading: LoudnessReading = try await LoudnessProbe.measure(url: url)
        let whole: LoudnessMeter = wholeMeter(pcm, rate: 44_100)
        XCTAssertEqual(try XCTUnwrap(reading.lufs), try XCTUnwrap(whole.integratedLUFS()), accuracy: 1e-9)
        XCTAssertEqual(reading.peak, Double(whole.peak))
    }

    func testAnAACFileReadsLikeItsSource() async throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("chord.m4a")
        let chord: [Float] = Fixtures.chord(rate: 44_100, count: 176_400, seed: 3)
        try Fixtures.writeAAC([chord, chord], sampleRate: 44_100, to: url)
        let reading: LoudnessReading = try await LoudnessProbe.measure(url: url)
        let source: LoudnessMeter = wholeMeter([chord, chord], rate: 44_100)
        XCTAssertEqual(try XCTUnwrap(reading.lufs), try XCTUnwrap(source.integratedLUFS()), accuracy: 0.3)
    }

    func testSilenceAndAVeryShortFileHaveNoLoudness() async throws {
        let directory = try FixtureDirectory()
        let silent: URL = directory.file("silent.caf")
        try Fixtures.writePCM([[Float](repeating: 0, count: 96_000)], sampleRate: 48_000, to: silent)
        let nothing: LoudnessReading = try await LoudnessProbe.measure(url: silent)
        XCTAssertEqual(nothing, LoudnessReading(lufs: nil, peak: 0))

        let short: URL = directory.file("short.caf")
        try Fixtures.writePCM([[Float](repeating: 0.25, count: 9_600)], sampleRate: 48_000, to: short)
        let brief: LoudnessReading = try await LoudnessProbe.measure(url: short)
        XCTAssertEqual(brief, LoudnessReading(lufs: nil, peak: 0.25))
    }

    func testAFileThatIsNotAudioThrows() async throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("text.wav")
        try Data("not audio".utf8).write(to: url)
        do {
            let reading: LoudnessReading = try await LoudnessProbe.measure(url: url)
            XCTFail("a reading: \(reading)")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
    }

    func testACancelledTaskGivesNoReading() async throws {
        let directory = try FixtureDirectory()
        let url: URL = directory.file("tone.caf")
        try Fixtures.writePCM(
            [Fixtures.tone(frequency: 440, rate: 48_000, count: 96_000)], sampleRate: 48_000, to: url)
        let task = Task { () async throws -> LoudnessReading in
            while !Task.isCancelled { await Task.yield() }
            return try await LoudnessProbe.measure(url: url)
        }
        task.cancel()
        do {
            let reading: LoudnessReading = try await task.value
            XCTFail("a reading: \(reading)")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }
}
