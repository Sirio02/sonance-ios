import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import SonanceDSP
import XCTest

// Regression tests for the S0.2 review findings (docs/design/platter-dsp.md, section 12):
// the gate fades in after a load while stopped, the feeder never publishes a table without the
// playing window, and a seek outside the window that completes mid-buffer is not a window miss.

/// Small windows, so that a few seconds of audio need window swaps.
private func smallWindows(_ c: inout PlaybackEngine.Configuration, rate: Double) {
    c.windowSeconds = 4
    c.behindSeconds = 1
    c.refillAheadSeconds = 1.5
    c.refillBehindSeconds = 0.5
    c.keepPreviousSeconds = 1
    c.slotCapacityFrames = Int(4 * rate)
}

@MainActor
final class PlaybackEngineRegressionTests: XCTestCase {
    private func makeEngine(
        rate: Double, _ edit: (inout PlaybackEngine.Configuration) -> Void = { _ in }
    ) throws -> PlaybackEngine {
        var configuration = PlaybackEngine.Configuration(
            outputSampleRate: rate, manualRendering: true, maximumFrameCount: 4_096, synchronousFeeding: true,
            managesAudioSession: false)
        edit(&configuration)
        return try PlaybackEngine(configuration: configuration)
    }

    // Finding 1: a stale gate snap must not open the gate at once on play().
    func testPlayAfterALoadWhileStoppedFadesIn() throws {
        let directory = try FixtureDirectory()
        let url = directory.file("dc.caf")
        // DC is the harshest probe: a stopped record outputs its current sample, here 0.5.
        try Fixtures.writePCM([[Float](repeating: 0.5, count: 96_000)], sampleRate: 48_000, to: url)

        let engine = try makeEngine(rate: 48_000)
        try engine.load([url], playing: false)
        try engine.play()
        let output = try engine.renderOffline(frameCount: 4_800)[0]

        XCTAssertLessThan(abs(output[0]), 0.01, "the gate starts closed and fades in")
        var largestStep: Float = abs(output[0])
        for i in 1..<output.count { largestStep = max(largestStep, abs(output[i] - output[i - 1])) }
        // A 20 ms fade of 0.5 moves about 0.0005 per frame; a snap would move 0.5 in one frame.
        XCTAssertLessThan(largestStep, 0.02)
        XCTAssertGreaterThan(output[4_000], 0.4, "the gate is open after the fade")
    }

    // Finding 2: with every slot named by the published table, the refill decode finds no free
    // slot; the window that holds the playhead must survive into the next table.
    func testTheFeederKeepsThePlayingWindowWhenTheRefillCannotDecode() throws {
        let directory = try FixtureDirectory()
        let rate = 48_000.0
        let lengths = [Int(6 * rate), Int(10 * rate)]
        var urls: [URL] = []
        var expected: [[Float]] = [[], []]
        for (index, length) in lengths.enumerated() {
            let url = directory.file("slots\(index).caf")
            let channels = [
                Fixtures.noise(count: length, seed: UInt64(50 + index), amplitude: 0.25),
                Fixtures.noise(count: length, seed: UInt64(60 + index), amplitude: 0.25),
            ]
            try Fixtures.writePCM(channels, sampleRate: rate, to: url)
            expected[0] += channels[0]
            expected[1] += channels[1]
            urls.append(url)
        }
        // Two slots, and the previous track's tail kept for 3 s into the next track: at 2.5 s into
        // track 2 (its refill point) both slots are named, so the refill cannot be decoded.
        let engine = try makeEngine(rate: rate) {
            smallWindows(&$0, rate: rate)
            $0.slotCount = 2
            $0.keepPreviousSeconds = 3
        }
        try engine.load(urls, playing: true)
        try engine.start()

        let total = expected[0].count
        var done = 0
        var mismatches = 0
        var firstMismatch = -1
        while done < total {
            let block = try engine.renderOffline(frameCount: min(4_096, total - done))
            for i in 0..<block[0].count {
                let k = done + i
                if block[0][i].bitPattern != expected[0][k].bitPattern
                    || block[1][i].bitPattern != expected[1][k].bitPattern {
                    if firstMismatch < 0 { firstMismatch = k }
                    mismatches += 1
                }
            }
            done += block[0].count
        }
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "the playing window was never retired")
        XCTAssertEqual(mismatches, 0, "first mismatch at frame \(firstMismatch)")
        XCTAssertEqual(engine.decodeFailures, 0)
    }

    // Finding 4: the seek completes 144 frames into a 4096-frame buffer, at a position the window
    // in use does not hold; the kernel hands back and the render callback re-plans.
    func testASeekOutsideTheWindowThatCompletesMidBufferIsNotAMiss() throws {
        let directory = try FixtureDirectory()
        let rate = 48_000.0
        let url = directory.file("far-seek.caf")
        let frames = Int(20 * rate)
        try Fixtures.writePCM([Fixtures.noise(count: frames, seed: 7)], sampleRate: rate, to: url)
        let reference = try Fixtures.decode(url)[0]

        let engine = try makeEngine(rate: rate) { smallWindows(&$0, rate: rate) }
        try engine.load([url], playing: true)
        try engine.start()
        _ = try engine.renderOffline(frameCount: 24_000)
        engine.seek(toSeconds: 15)
        let output = try engine.renderOffline(frameCount: 4_096)[0]

        let fade = 144
        let target = Int(15 * rate)
        XCTAssertEqual(output[fade], 0, "the silent switch frame")
        XCTAssertEqual(engine.statistics.starvedFrames, 0, "a seek is not a window miss")
        assertBitExact(
            output[(fade + 150)...], reference[(target + 150)..<(target + 4_096 - fade)], "after the seek")
    }
}
