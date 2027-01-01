import SonanceCore
import XCTest
@testable import Sonance

/// Slice 5.4: the measurements the self-test relies on, and the promise that it leaves the user's data alone.
@MainActor
final class SelfTestTests: XCTestCase {
    private let frame: Double = 1.0 / 60

    private func record(_ lab: VinylLab, from start: Double, frames: Int, scratching: Bool = false) -> Double {
        var time: Double = start
        for _ in 0..<frames {
            lab.recordFrame(timestamp: time, targetTimestamp: time + frame, scratching: scratching)
            time += frame
        }
        return time
    }

    /// The player closed and opened again within half a second: until 5.4 the pause counted as dropped frames.
    func testAPausedDisplayLinkIsNoDroppedFrame() {
        let lab = VinylLab()
        let end: Double = record(lab, from: 100, frames: 60)
        lab.frameSequenceBroken()
        _ = record(lab, from: end + 0.433, frames: 60)
        XCTAssertEqual(lab.framePacing.droppedFrames, 0)
        // Without the break the same pause would be a hitch.
        let end2: Double = record(lab, from: 200, frames: 60)
        _ = record(lab, from: end2 + 0.433, frames: 60)
        XCTAssertGreaterThan(lab.framePacing.droppedFrames, 20)
    }

    func testScratchFramesAreCountedApart() {
        let lab = VinylLab()
        var time: Double = record(lab, from: 100, frames: 30)
        time = record(lab, from: time, frames: 30, scratching: true)
        time = record(lab, from: time + 0.2, frames: 30)  // a hitch with no hand on the disc
        _ = record(lab, from: time, frames: 30, scratching: true)
        XCTAssertEqual(lab.scratchPacing.frames, 58)
        XCTAssertEqual(lab.scratchPacing.droppedFrames, 0)
        XCTAssertGreaterThan(lab.framePacing.droppedFrames, 0)
    }

    func testSimulatedScratchLeavesTheUsersNumbersAlone() {
        let lab = VinylLab()
        var time: Double = record(lab, from: 100, frames: 10, scratching: true)
        let before: Int = lab.framePacing.frames
        lab.isSimulating = true
        lab.handGrabbed(sent: true)
        time = record(lab, from: time, frames: 30, scratching: true)
        XCTAssertEqual(lab.simulatedPacing.frames, 29)
        lab.isSimulating = false
        XCTAssertEqual(lab.framePacing.frames, before)
        XCTAssertEqual(lab.grabs, 0)
    }

    func testIsolatedShellMeasurementsDoNotReachTheUsersTotals() {
        let lab = ShellLab()
        let users: ShellMeasurementRecord = lab.takeIsolated()  // not isolated yet: only read
        lab.beginIsolated()
        lab.beginTransition(.open, start: 10)
        lab.completeTransition(timestamp: 10.3)
        XCTAssertEqual(lab.takeIsolated().samples.count, 1)
        XCTAssertEqual(lab.takeIsolated().samples.count, 0)
        // The close at the end of the test is still the test's.
        lab.beginTransition(.close, start: 12)
        lab.completeTransition(timestamp: 12.3)
        lab.endIsolated()
        XCTAssertEqual(lab.takeIsolated(), users)
    }

    /// Pause before the sound, then play again: the second play has its own measurement, and the late end of the
    /// first one does not clear it.
    func testACancelledPlayMeasurementLeavesTheNextOneAlone() async throws {
        let meter = PlayLatencyMeter()
        meter.begin { nil }
        XCTAssertTrue(meter.isMeasuring)
        meter.cancel()
        XCTAssertFalse(meter.isMeasuring)
        meter.begin { nil }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(meter.isMeasuring)
        meter.cancel()
        XCTAssertTrue(meter.samples.isEmpty)
    }

    func testTracksAreSpreadAndLongEnough() {
        func row(_ id: Int64, seconds: Int) -> TrackRow {
            TrackRow(id: id, title: "t", artist: "a", durationMs: seconds * 1_000, sortKey: "t")
        }
        let short: [TrackRow] = (1...5).map { (id: Int64) -> TrackRow in row(id, seconds: 20) }
        XCTAssertTrue(SelfTestModel.pickTracks(short).isEmpty)
        let long: [TrackRow] = (1...112).map { (id: Int64) -> TrackRow in row(id, seconds: 200) }
        let picked: [TrackRow] = SelfTestModel.pickTracks(short + long)
        XCTAssertEqual(picked.count, SelfTestModel.trackCount)
        XCTAssertEqual(Set(picked.map(\.id)).count, picked.count)
        XCTAssertTrue(picked.allSatisfy { ($0.durationMs ?? 0) >= 45_000 })
    }

    func testThePlayersQueueComesBack() {
        let player = PlayerModel()
        let before: [QueueEntry] = player.queue.entries
        player.beginSelfTest()
        XCTAssertTrue(player.isSelfTesting)
        player.endSelfTest()
        XCTAssertFalse(player.isSelfTesting)
        XCTAssertEqual(player.queue.entries, before)
        XCTAssertFalse(player.isPlaying)
    }
}
