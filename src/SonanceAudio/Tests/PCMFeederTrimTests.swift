import AVFoundation
import Foundation
@testable import SonanceAudio
import SonanceCore
import SonanceDSP
import XCTest

/// The decoder and a cut track (ADR 0064), one window at a time: where the cut meets the file.
final class PCMFeederTrimTests: XCTestCase {
    private static let rate = 48_000.0

    private struct Decoded {
        let window: WindowDescriptor
        let samples: [Float]
        /// The 16 frames before the window and the 16 after it.
        let head: [Float]
        let tail: [Float]
        /// The length the render thread is told.
        let trackFrames: Int?
    }

    private func writeNoise(_ directory: FixtureDirectory, frames: Int) throws -> (url: URL, samples: [Float]) {
        let url: URL = directory.file("noise.caf")
        let samples: [Float] = Fixtures.noise(count: frames, seed: 640)
        try Fixtures.writePCM([samples], sampleRate: Self.rate, to: url)
        return (url, samples)
    }

    /// The first window decoded for a jump to `frame`.
    private func decode(
        _ entry: PCMFeeder.Entry, at frame: Double, behind: Double, ahead: Double, chunk: Int = 32_768
    ) throws -> Decoded {
        var settings = PCMFeeder.Settings()
        settings.jumpBehindSeconds = behind
        settings.jumpAheadSeconds = ahead
        settings.chunkFrames = chunk
        let pool = PCMSlotPool(slotCount: 3, capacity: 96_000, guardFrames: 16)
        let exchange = FeedExchange(pool: pool)
        let feeder = PCMFeeder(
            exchange: exchange, mailbox: PlatterStateMailbox(), settings: settings, mode: .synchronous)
        feeder.setQueue([entry], repeatAll: true)
        feeder.setTarget(id: entry.id, frame: frame, token: 1)
        XCTAssertTrue(feeder.service(), "a table was published")
        let window: WindowDescriptor = try XCTUnwrap(exchange.publishedWindows().first)
        let core: UnsafeMutablePointer<Float> = pool.core(slot: window.slot, channel: 0)
        let count: Int = window.frameCount
        return Decoded(
            window: window, samples: (0..<count).map { (k: Int) -> Float in core[k] },
            head: (0..<16).map { (k: Int) -> Float in core[k - 16] },
            tail: (0..<16).map { (k: Int) -> Float in core[count + k] },
            trackFrames: exchange.publishedEntries().first?.frameCount)
    }

    /// A frame near an edge has one value, wherever a window or a piece of a read begins; the frames the other end of a
    /// loop borrows are the same ones.
    func testTheFadeDependsOnTheFrameAlone() throws {
        let directory = try FixtureDirectory()
        let file = try writeNoise(directory, frames: 72_000)
        let range: Range<Int> = 12_000..<60_000
        let expected: [Float] = Fixtures.cut(file.samples, to: range, rate: Self.rate)
        let entry = PCMFeeder.Entry(
            id: 7, url: file.url, sampleRate: Self.rate, startFrame: range.lowerBound, cutEnd: range.count,
            frameCount: range.count, channels: 1, gain: 1)
        for chunk: Int in [32_768, 1_000, 7] {
            for frame: Double in [0, 300, 700, 24_000, 47_700, 48_000] {
                let decoded: Decoded = try decode(entry, at: frame, behind: 0.005, ahead: 0.1, chunk: chunk)
                let window: WindowDescriptor = decoded.window
                let place: String = "read by \(chunk), window from \(window.startFrame)"
                XCTAssertLessThanOrEqual(window.endFrame, range.count, place)
                assertEqualSamples(decoded.samples[...], expected[window.startFrame..<window.endFrame], place)
                if frame == 0 {
                    XCTAssertEqual(window.headGuard, 16, place)
                    assertEqualSamples(decoded.head[...], expected[(range.count - 16)...], "\(place): head guard")
                }
                if frame == 48_000 {
                    XCTAssertEqual(window.tailGuard, 16, place)
                    assertEqualSamples(decoded.tail[...], expected[0..<16], "\(place): tail guard")
                }
            }
        }
    }

    /// A header that promises more than the file holds, up to a cut that lies there: the track ends with the file, and
    /// that end is not a cut edge.
    func testAFileThatEndsBeforeItsCutEndsTheTrackUnfaded() throws {
        let directory = try FixtureDirectory()
        let file = try writeNoise(directory, frames: 48_000)
        let entry = PCMFeeder.Entry(
            id: 7, url: file.url, sampleRate: Self.rate, startFrame: 12_000, cutEnd: 60_000, frameCount: 60_000,
            channels: 1, gain: 1)
        let decoded: Decoded = try decode(entry, at: 30_000, behind: 1, ahead: 5)
        XCTAssertEqual(decoded.window.startFrame, 0)
        XCTAssertEqual(decoded.window.frameCount, 36_000)
        XCTAssertEqual(decoded.trackFrames, 36_000, "counted from the cut")
        let expected: [Float] = Fixtures.cut(file.samples, to: 12_000..<48_000, rate: Self.rate)
        assertEqualSamples(decoded.samples[...], expected[...], "to the file's last frame")
    }
}
