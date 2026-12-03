import AVFoundation
import Foundation
import SonanceAudio
import SonanceCore
import SonanceDSP
import XCTest

// Spike S0.3a, audio side, offline: the latency statistics count the callbacks that consumed hand
// commands, the scratch window is tracked, the tuning and route API behave in manual rendering.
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

    func testHandCommandsShowUpInLatencyStatistics() throws {
        let directory = try FixtureDirectory()
        let engine = try loadedEngine(directory)
        _ = try engine.renderOffline(frameCount: 4_096)
        XCTAssertEqual(engine.latencyStatistics.count, 0, "no touch yet")
        XCTAssertEqual(engine.latencyStatistics.scratchCallbacks, 0, "plain playback is not a scratch window")

        // Timestamps on the touch clock (seconds of uptime), as UITouch would give them.
        let now = ProcessInfo.processInfo.systemUptime
        engine.controller.begin(angle: 0, timestamp: now)
        _ = try engine.renderOffline(frameCount: 4_096)
        var statistics = engine.latencyStatistics
        XCTAssertEqual(statistics.count, 1, "one callback drained the grab")
        XCTAssertTrue(statistics.drainMax.isFinite)
        XCTAssertTrue(statistics.drainP50.isFinite)
        XCTAssertTrue(statistics.presentMax.isFinite)
        XCTAssertGreaterThanOrEqual(statistics.scratchCallbacks, 1)
        XCTAssertGreaterThan(statistics.scratchMaximumCallbackSeconds, 0)
        XCTAssertGreaterThan(statistics.scratchBufferSecondsAtMaximum, 0)

        engine.controller.move(deltaAngle: 0.2, timestamp: now + 0.008)
        engine.controller.end(angularVelocity: 0, timestamp: now + 0.016)
        _ = try engine.renderOffline(frameCount: 4_096)
        XCTAssertEqual(engine.latencyStatistics.count, 2, "move and end were drained by one callback")

        let output = try engine.renderOffline(frameCount: 4_096 * 4)
        statistics = engine.latencyStatistics
        XCTAssertEqual(statistics.count, 2, "callbacks without hand commands are not latency samples")
        XCTAssertGreaterThanOrEqual(statistics.scratchCallbacks, 3, "the release belongs to the scratch window")
        XCTAssertTrue(output[0].allSatisfy { $0.isFinite })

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
