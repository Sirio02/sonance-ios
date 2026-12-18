import SonanceCore
import XCTest

final class SleepTimerTests: XCTestCase {
    func testOffDoesNothing() {
        let timer = SleepTimer()
        XCTAssertFalse(timer.isActive)
        XCTAssertNil(timer.remaining(now: 100))
        XCTAssertFalse(timer.isExpired(now: 100))
        XCTAssertFalse(timer.isFading(now: 100))
        XCTAssertEqual(timer.gain(now: 100), 1)
        XCTAssertNil(timer.nextCheck(now: 100))
    }

    func testTimedStopFadesInTheLastSecondsThenExpires() {
        var timer = SleepTimer()
        timer.start(seconds: 300, now: 1_000)
        XCTAssertTrue(timer.isActive)
        XCTAssertFalse(timer.stopsAtTrackEnd)
        XCTAssertEqual(timer.remaining(now: 1_060), 240)
        XCTAssertEqual(timer.gain(now: 1_290), 1, "the fade starts after this instant")
        XCTAssertFalse(timer.isFading(now: 1_290))
        XCTAssertTrue(timer.isFading(now: 1_291))
        XCTAssertEqual(timer.gain(now: 1_295), 0.25, accuracy: 1e-9)
        var last = 1.0
        for tick in 0...200 {
            let gain = timer.gain(now: 1_290 + Double(tick) * 0.05)
            XCTAssertLessThanOrEqual(gain, last)
            last = gain
        }
        XCTAssertEqual(timer.gain(now: 1_300), 0)
        XCTAssertTrue(timer.isExpired(now: 1_300))
        XCTAssertEqual(timer.remaining(now: 5_000), 0)
    }

    func testChecksWaitForTheFadeThenStepThroughIt() {
        var timer = SleepTimer()
        timer.start(seconds: 60, now: 0)
        XCTAssertEqual(timer.nextCheck(now: 0), 50)
        XCTAssertEqual(timer.nextCheck(now: 55) ?? 0, 0.05, accuracy: 1e-9)
        XCTAssertEqual(timer.nextCheck(now: 59.98) ?? 0, 0.02, accuracy: 1e-9)
        XCTAssertNil(timer.nextCheck(now: 60))
    }

    func testEndOfTrackHasNoTimeAndNoFade() {
        var timer = SleepTimer()
        timer.startEndOfTrack()
        XCTAssertTrue(timer.isActive)
        XCTAssertTrue(timer.stopsAtTrackEnd)
        XCTAssertNil(timer.remaining(now: 10))
        XCTAssertEqual(timer.gain(now: 10), 1)
        XCTAssertFalse(timer.isExpired(now: 10))
        timer.cancel()
        XCTAssertFalse(timer.isActive)
    }

    func testRestartReplacesAndInvalidInputIsIgnored() {
        var timer = SleepTimer()
        timer.start(seconds: .nan, now: 0)
        timer.start(seconds: 0, now: 0)
        XCTAssertFalse(timer.isActive)
        timer.startEndOfTrack()
        timer.start(seconds: 30, now: 10)
        XCTAssertEqual(timer.mode, .until(40))
        timer.start(seconds: -1, now: 10)
        XCTAssertEqual(timer.mode, .until(40))
    }
}
