import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import SonanceDSP
import XCTest

// Spike S0.3a, audio side, offline: one latency sample per drained touch-batch marker (hand commands
// alone are none), `present` stays empty without a host time, the scratch window is tracked, the
// tuning and route API behave in manual rendering.
// Absolute latency values are meaningless offline (no real host time); the device report has them.
// See docs/design/platter-dsp.md, section 13.

@MainActor
final class LatencyStatisticsTests: XCTestCase {
    private func makeEngine() throws -> PlaybackEngine {
        let configuration = PlaybackEngine.Configuration(
            outputSampleRate: 48_000, manualRendering: true, maximumFrameCount: 4_096, synchronousFeeding: true,
            managesAudioSession: false)
        return try PlaybackEngine(configuration: configuration)
    }

    private func loadedEngine(_ directory: FixtureDirectory) throws -> PlaybackEngine {
        let url = directory.file("latency.caf")
        try Fixtures.writePCM([Fixtures.noise(count: 48_000 * 4, seed: 11)], sampleRate: 48_000, to: url)
        let engine = try makeEngine()
        try engine.load([url], playing: true)
        try engine.start()
        return engine
    }

    /// Seconds on the `mach_absolute_time` clock (the clock the render callback reads; `UITouch`
    /// timestamps are on it too).
    private func uptimeSeconds() -> Double {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(mach_absolute_time()) * Double(timebase.numer) / Double(timebase.denom) * 1e-9
    }

    func testTouchBatchMarkersAreTheLatencySamples() throws {
        let directory = try FixtureDirectory()
        let engine = try loadedEngine(directory)
        _ = try engine.renderOffline(frameCount: 4_096)
        XCTAssertEqual(engine.latencyStatistics.count, 0, "no touch yet")
        XCTAssertEqual(engine.latencyStatistics.scratchCallbacks, 0, "plain playback is not a scratch window")

        // Hand commands alone are not latency samples (but they open the scratch window).
        // Every timestamp lies in the past, so every `drain` sample is >= 0 (about 0.5 s offline).
        let now = uptimeSeconds() - 0.5
        engine.controller.begin(angle: 0, timestamp: now)
        _ = try engine.renderOffline(frameCount: 4_096)
        var statistics = engine.latencyStatistics
        XCTAssertEqual(statistics.count, 0, "a grab without a marker is no sample")
        XCTAssertEqual(statistics.drainCount, 0)
        XCTAssertGreaterThanOrEqual(statistics.scratchCallbacks, 1)
        XCTAssertGreaterThan(statistics.scratchMaximumCallbackSeconds, 0)
        XCTAssertGreaterThan(statistics.scratchBufferSecondsAtMaximum, 0)

        // Two batches drained by one callback: two samples. Offline there is no valid host time,
        // so `present` stays empty and must not read as a pass.
        engine.controller.move(deltaAngle: 0.1, timestamp: now + 0.004)
        engine.controller.markTouchBatch(timestamp: now + 0.004)
        engine.controller.move(deltaAngle: 0.1, timestamp: now + 0.012)
        engine.controller.markTouchBatch(timestamp: now + 0.012)
        _ = try engine.renderOffline(frameCount: 4_096)
        statistics = engine.latencyStatistics
        XCTAssertEqual(statistics.count, 2, "one sample per drained marker")
        XCTAssertEqual(statistics.drainCount, 2)
        XCTAssertEqual(statistics.presentCount, 0, "offline: no host time, no present sample")
        XCTAssertEqual(statistics.presentP95, 0)
        XCTAssertEqual(statistics.overflowCount, 0)
        XCTAssertGreaterThan(statistics.drainMax, 0)
        XCTAssertLessThan(statistics.drainMax, 60, "same clock: seconds, not a clock mismatch")

        // More than 8 markers in one callback: the oldest 8 are recorded, the rest counted.
        for k in 0..<10 {
            let t = now + 0.02 + Double(k) * 0.001
            engine.controller.move(deltaAngle: 0.01, timestamp: t)
            engine.controller.markTouchBatch(timestamp: t)
        }
        engine.controller.end(angularVelocity: 0, timestamp: now + 0.03)
        _ = try engine.renderOffline(frameCount: 4_096)
        statistics = engine.latencyStatistics
        XCTAssertEqual(statistics.count, 12)
        XCTAssertEqual(statistics.drainCount, 10)
        XCTAssertEqual(statistics.overflowCount, 2)
        XCTAssertEqual(statistics.presentCount, 0)

        let output = try engine.renderOffline(frameCount: 4_096 * 4)
        statistics = engine.latencyStatistics
        XCTAssertEqual(statistics.count, 12, "callbacks without markers add no samples")
        XCTAssertGreaterThanOrEqual(statistics.scratchCallbacks, 4, "the release belongs to the scratch window")
        XCTAssertTrue(output[0].allSatisfy { $0.isFinite })
        XCTAssertEqual(engine.controller.droppedCommands, 0)

        engine.resetLatencyStatistics()
        XCTAssertEqual(engine.latencyStatistics, LatencyStatistics(), "reset clears everything")
        _ = try engine.renderOffline(frameCount: 4_096 * 2)
        XCTAssertEqual(engine.latencyStatistics, LatencyStatistics(), "coupled again: nothing new recorded")
    }

    func testTuningAndRouteAPIInManualRendering() throws {
        let directory = try FixtureDirectory()
        let engine = try loadedEngine(directory)

        XCTAssertNil(engine.routeInfo.preferredIOBufferDuration, "system default unless set")
        engine.setPreferredIOBufferDuration(0.005)
        var route = engine.routeInfo
        XCTAssertEqual(route.preferredIOBufferDuration, 0.005)
        XCTAssertEqual(route.sampleRate, 48_000)
        XCTAssertEqual(route.output, .unknown)
        XCTAssertFalse(route.latencyGuaranteed)
        XCTAssertEqual(route.outputLatency, 0)
        XCTAssertGreaterThan(route.ioBufferDuration, 0)
        engine.setPreferredIOBufferDuration(.nan)
        XCTAssertNil(engine.routeInfo.preferredIOBufferDuration, "an invalid request means the system default")
        engine.setPreferredIOBufferDuration(1)
        XCTAssertEqual(engine.routeInfo.preferredIOBufferDuration, 0.1, "clamped")
        engine.setPreferredIOBufferDuration(nil)
        route = engine.routeInfo
        XCTAssertNil(route.preferredIOBufferDuration)
        XCTAssertNil(engine.lastError)

        // The dials travel through the ring and are applied by the next callback; they are not touches.
        engine.setHandTuning(lead: 0, flickThreshold: 2, flickDeceleration: 6)
        engine.setReleaseTime(0.1)
        let output = try engine.renderOffline(frameCount: 4_096)
        XCTAssertTrue(output[0].allSatisfy { $0.isFinite })
        XCTAssertEqual(engine.latencyStatistics.count, 0)
        XCTAssertEqual(engine.latencyStatistics.scratchCallbacks, 0)

        XCTAssertTrue(AudioOutputKind.builtInSpeaker.latencyGuaranteed)
        XCTAssertTrue(AudioOutputKind.wired.latencyGuaranteed)
        for kind in [AudioOutputKind.bluetooth, .airPlay, .other, .unknown] {
            XCTAssertFalse(kind.latencyGuaranteed, kind.rawValue)
        }
    }
}
