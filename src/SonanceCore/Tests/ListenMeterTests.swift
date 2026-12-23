import SonanceCore
import XCTest

final class ListenMeterTests: XCTestCase {
    private func started(duration: Double?, at now: Double = 0) -> ListenMeter {
        var meter = ListenMeter()
        meter.begin(entryID: 1, trackID: 7, duration: duration)
        meter.setPlaying(true, now: now, date: 1_000)
        return meter
    }

    func testThirtySecondsOfALongTrackAreAListenOnce() {
        var meter = started(duration: 240)
        XCTAssertEqual(meter.secondsUntilListen(now: 20) ?? -1, 10, accuracy: 1e-9)
        XCTAssertNil(meter.becameListen(now: 29.9))
        let listen = meter.becameListen(now: 30)
        XCTAssertEqual(listen?.trackID, 7)
        XCTAssertEqual(listen?.startedAt, 1_000)
        XCTAssertNil(meter.becameListen(now: 31), "reported once")
        XCTAssertNil(meter.secondsUntilListen(now: 31))
    }

    func testHalfOfAShortTrackIsAListen() {
        var meter = started(duration: 40)
        XCTAssertNil(meter.becameListen(now: 19.9))
        XCTAssertNotNil(meter.becameListen(now: 20))
    }

    func testUnknownDurationWaitsForThirtySecondsAndLearnsItLater() {
        var meter = started(duration: nil)
        XCTAssertNil(meter.becameListen(now: 25))
        meter.setDuration(40)
        XCTAssertNotNil(meter.becameListen(now: 25))
        var odd = started(duration: 0)
        XCTAssertNil(odd.becameListen(now: 29))
        XCTAssertNotNil(odd.becameListen(now: 30))
    }

    func testPausesDoNotCount() {
        var meter = started(duration: 240)
        meter.setPlaying(false, now: 20, date: 2_000)
        XCTAssertNil(meter.becameListen(now: 500))
        XCTAssertNil(meter.secondsUntilListen(now: 500))
        meter.setPlaying(true, now: 500, date: 3_000)
        XCTAssertNil(meter.becameListen(now: 509))
        let listen = meter.becameListen(now: 510)
        XCTAssertEqual(listen?.heard ?? 0, 30, accuracy: 1e-9)
        XCTAssertEqual(listen?.startedAt, 1_000, "the first sound, not the last play")
    }

    func testRepeatedPlayingStateDoesNotCountTwice() {
        var meter = started(duration: 240)
        meter.setPlaying(true, now: 10, date: 2_000)
        meter.setPlaying(true, now: 20, date: 3_000)
        XCTAssertEqual(meter.end(.ended, now: 29), .nothing)
    }

    func testLeavingEarlyIsASkipButSearchingIsNot() {
        var meter = started(duration: 240)
        guard case .skip(let pass) = meter.end(.left, now: 12) else { return XCTFail("a skip was expected") }
        XCTAssertEqual(pass.heard, 12, accuracy: 1e-9)
        XCTAssertNil(meter.pass)
        var searching = started(duration: 240)
        XCTAssertEqual(searching.end(.left, now: 1.9), .nothing)
        var silent = ListenMeter()
        silent.begin(entryID: 1, trackID: 7, duration: 240)
        XCTAssertEqual(silent.end(.left, now: 100), .nothing)
    }

    func testAnEndOrAnInterruptionIsNeverASkip() {
        var ended = started(duration: 240)
        XCTAssertEqual(ended.end(.ended, now: 12), .nothing)
        var interrupted = started(duration: 240)
        XCTAssertEqual(interrupted.end(.interrupted, now: 12), .nothing)
    }

    func testTheFinalTimeOfAListenComesWithItsEnd() {
        var meter = started(duration: 200)
        XCTAssertNotNil(meter.becameListen(now: 30))
        guard case .finalTime(let pass) = meter.end(.left, now: 150) else { return XCTFail("a final time was expected") }
        XCTAssertEqual(pass.heard, 150, accuracy: 1e-9)
    }

    /// Double speed: a track is whole in half its time, and that is a listen. The time stored stays the clock's.
    func testTheSpeedCountsTheMusicNotTheClock() {
        var meter = started(duration: 50)
        meter.setSpeed(2, now: 0)
        XCTAssertEqual(meter.secondsUntilListen(now: 2) ?? -1, 10.5, accuracy: 1e-9)
        guard case .listen(let pass) = meter.end(.ended, now: 24) else { return XCTFail("a listen was expected") }
        XCTAssertEqual(pass.heard, 24, accuracy: 1e-9)
        meter.begin(entryID: 2, trackID: 8, duration: 240)
        meter.setPlaying(true, now: 100, date: 5)
        meter.setSpeed(1, now: 105)  // 10 seconds of music so far
        XCTAssertEqual(meter.secondsUntilListen(now: 105) ?? -1, 20, accuracy: 1e-9)
    }

    func testALateCheckDoesNotLoseTheListen() {
        var meter = started(duration: 200)
        guard case .listen(let pass) = meter.end(.left, now: 45) else { return XCTFail("a listen was expected") }
        XCTAssertTrue(pass.isListen)
        XCTAssertEqual(pass.heard, 45, accuracy: 1e-9)
    }

    func testWithoutAPassNothingHappens() {
        var meter = ListenMeter()
        meter.setPlaying(true, now: 0, date: 0)
        XCTAssertNil(meter.becameListen(now: 100))
        XCTAssertNil(meter.secondsUntilListen(now: 100))
        XCTAssertEqual(meter.end(.left, now: 100), .nothing)
    }

    func testAClockGoingBackAddsNothing() {
        var meter = started(duration: 200, at: 100)
        XCTAssertNil(meter.becameListen(now: 50))
        XCTAssertEqual(meter.pass?.heard, 0)
    }

    // MARK: A track that repeats itself

    func testAPositionBackAtTheStartIsANewPass() {
        var watch = LoopWatch()
        XCTAssertFalse(watch.moved(to: 238.5, duration: 240), "nothing to compare with")
        XCTAssertFalse(watch.moved(to: 239.5, duration: 240))
        XCTAssertTrue(watch.moved(to: 0.5, duration: 240))
        XCTAssertFalse(watch.moved(to: 1.5, duration: 240), "said once")
    }

    func testASeekBackAndAHeldRecordAreNotANewPass() {
        var watch = LoopWatch()
        XCTAssertFalse(watch.moved(to: 200, duration: 240))
        watch.jumped()
        XCTAssertFalse(watch.moved(to: 0, duration: 240))
        for _ in 0..<300 { XCTAssertFalse(watch.moved(to: 10, duration: 240)) }
    }

    func testAScratchBackOverTheStartAndForwardIsTheSamePass() {
        var watch = LoopWatch()
        XCTAssertFalse(watch.moved(to: 2, duration: 240))
        XCTAssertFalse(watch.moved(to: 239, duration: 240))
        XCTAssertFalse(watch.moved(to: 1, duration: 240), "the start it had already crossed")
        XCTAssertFalse(watch.moved(to: 239, duration: 240))
        XCTAssertFalse(watch.moved(to: 1, duration: 240))
        XCTAssertFalse(watch.moved(to: 120, duration: 240))
        XCTAssertFalse(watch.moved(to: 239, duration: 240))
        XCTAssertTrue(watch.moved(to: 1, duration: 240))
    }

    func testAnUnknownLengthNeverLoops() {
        var watch = LoopWatch()
        XCTAssertFalse(watch.moved(to: 30, duration: 0))
        XCTAssertFalse(watch.moved(to: 0, duration: 0))
        XCTAssertFalse(watch.moved(to: 0, duration: .nan))
    }
}
