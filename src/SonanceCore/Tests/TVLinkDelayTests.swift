import SonanceCore
import XCTest

final class TVLinkDelayTests: XCTestCase {
    private let second: UInt64 = 1_000_000_000

    func testTicks() {
        // The phone's ratio: 24 million ticks are a second.
        XCTAssertEqual(TVLinkDelay.nanoseconds(ticks: 24_000_000, numerator: 125, denominator: 3), second)
        XCTAssertEqual(TVLinkDelay.nanoseconds(ticks: 42, numerator: 1, denominator: 1), 42)
        XCTAssertEqual(TVLinkDelay.nanoseconds(ticks: 42, numerator: 1, denominator: 0), 42)
    }

    func testClockOffset() {
        // Sent at 11.000, back at 11.010: the television said 16.005 at 11.005.
        XCTAssertEqual(
            TVLinkDelay.clockOffset(sent: 11_000_000_000, received: 11_010_000_000, television: 16_005_000_000),
            5_000_000_000)
        // A television switched on after the phone.
        XCTAssertEqual(
            TVLinkDelay.clockOffset(sent: 11_000_000_000, received: 11_010_000_000, television: 1_005_000_000),
            -10_000_000_000)
    }

    func testPhoneTime() {
        let anchor: TVLinkAnchor = TVLinkAnchor(frame: 48_000, clock: 10 * second)
        XCTAssertEqual(TVLinkDelay.phoneTime(of: 91_200, anchor: anchor, sampleRate: 48_000), 10_900_000_000)
        XCTAssertEqual(TVLinkDelay.phoneTime(of: 24_000, anchor: anchor, sampleRate: 48_000), 9_500_000_000)
        XCTAssertEqual(TVLinkDelay.phoneTime(of: 91_200, anchor: anchor, sampleRate: 0), 10_000_000_000)
    }

    func testDelay() {
        // Frame 91 200 would have left the phone at 10.900; the television plays it at 16.150 of its clock, which is 11.150.
        let delay: Double = TVLinkDelay.milliseconds(
            playedFrame: 91_200, televisionClock: 16_150_000_000, clockOffset: 5_000_000_000,
            anchor: TVLinkAnchor(frame: 48_000, clock: 10 * second), sampleRate: 48_000)
        XCTAssertEqual(delay, 250, accuracy: 0.000_001)
        // The same with a television whose clock is behind.
        let behind: Double = TVLinkDelay.milliseconds(
            playedFrame: 91_200, televisionClock: 1_150_000_000, clockOffset: -10_000_000_000,
            anchor: TVLinkAnchor(frame: 48_000, clock: 10 * second), sampleRate: 48_000)
        XCTAssertEqual(behind, 250, accuracy: 0.000_001)
    }

    private func stats(clock: UInt64, played: UInt64?) -> TVLinkStats {
        TVLinkStats(
            clock: clock, playedFrame: played, bufferedFrames: 0, underruns: 0, droppedFrames: 0, insertedFrames: 0,
            drawnPerSecondTimes10: 0)
    }

    func testSteady() {
        let first: TVLinkStats = stats(clock: second, played: 1_000)
        func isSteady(_ later: TVLinkStats) -> Bool {
            TVLinkDelay.isSteady(from: first, to: later, sampleRate: 48_000)
        }
        XCTAssertTrue(isSteady(stats(clock: 2 * second, played: 49_000)))
        XCTAssertTrue(isSteady(stats(clock: 2 * second, played: 49_096)), "a few frames more or less")
        XCTAssertFalse(isSteady(stats(clock: 2 * second, played: 1_000)), "a pause")
        XCTAssertFalse(isSteady(stats(clock: 2 * second, played: 25_000)), "half a pause")
        XCTAssertFalse(isSteady(stats(clock: 2 * second, played: nil)))
        XCTAssertFalse(isSteady(stats(clock: 2 * second, played: 10)), "another stream")
    }

    func testAnchorHistory() {
        var history: TVLinkAnchorHistory = TVLinkAnchorHistory(capacity: 3, spacing: 100)
        XCTAssertNil(history.anchor(for: 5))
        let first: TVLinkAnchor = TVLinkAnchor(frame: 100, clock: 1)
        let second: TVLinkAnchor = TVLinkAnchor(frame: 200, clock: 50)
        history.add(first)
        let near: TVLinkAnchor = TVLinkAnchor(frame: 150, clock: 2)
        history.add(near)
        XCTAssertEqual(history.anchor(for: 160), near, "the newest is always there")
        history.add(second)
        XCTAssertEqual(history.anchor(for: 199), first)
        XCTAssertEqual(history.anchor(for: 200), second)
        XCTAssertEqual(history.anchor(for: 10), first)
        history.add(TVLinkAnchor(frame: 300, clock: 60))
        history.add(TVLinkAnchor(frame: 400, clock: 70))
        XCTAssertEqual(history.anchor(for: 199), second, "the oldest is gone")
        let restarted: TVLinkAnchor = TVLinkAnchor(frame: 0, clock: 80)
        history.add(restarted)
        XCTAssertEqual(history.anchor(for: 500), restarted)
        history.reset()
        XCTAssertNil(history.latest)
    }

    func testClockTakesTheQuickestPing() {
        var clock: TVLinkClock = TVLinkClock(capacity: 2)
        XCTAssertNil(clock.offset)
        clock.add(sent: 0, received: 2_000_000, television: 101_000_000)
        clock.add(sent: 1_000_000_000, received: 1_040_000_000, television: 1_130_000_000)
        XCTAssertEqual(clock.offset, 100_000_000)
        XCTAssertEqual(clock.roundTripMilliseconds ?? 0, 40, accuracy: 0.000_001)
        clock.add(sent: 2_000_000_000, received: 2_010_000_000, television: 2_106_000_000)
        XCTAssertEqual(clock.offset, 101_000_000, "the first one is forgotten")
    }

    func testSpreadAndCounter() {
        var spread: TVLinkSpread = TVLinkSpread()
        XCTAssertEqual(spread.mean, 0)
        for value: Double in [250, 240, 290] { spread.add(value) }
        spread.add(Double.nan)
        XCTAssertEqual([spread.least, spread.mean, spread.most, spread.latest], [240, 260, 290, 290])
        XCTAssertEqual(spread.count, 3)
        var counter: TVLinkCounter = TVLinkCounter()
        for value: UInt32 in [2, 5, 5, 1, 3] { counter.read(value) }
        XCTAssertEqual(counter.total, 8)
    }

    func testWrappedDegrees() {
        XCTAssertEqual(TVLinkDelay.wrappedDegrees(370), 10)
        XCTAssertEqual(TVLinkDelay.wrappedDegrees(-90), 270)
        XCTAssertEqual(TVLinkDelay.wrappedDegrees(359.999_999_999), 0, "360 as a Float")
        XCTAssertEqual(TVLinkDelay.wrappedDegrees(Double.infinity), 0)
    }

    func testAddress() {
        XCTAssertEqual(TVLinkAddress(" televisore.local ")?.host, "televisore.local")
        XCTAssertEqual(TVLinkAddress("televisore.local")?.port, 47_800)
        XCTAssertEqual(TVLinkAddress("televisore.local:5000")?.port, 5_000)
        for wrong: String in ["", "  ", ":5000", "a:", "a:0", "a:b", "a:70000", "a:1:2"] {
            XCTAssertNil(TVLinkAddress(wrong), wrong)
        }
    }
}
