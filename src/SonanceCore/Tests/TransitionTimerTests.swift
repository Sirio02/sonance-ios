import SonanceCore
import XCTest

final class TransitionTimerTests: XCTestCase {
    func testOneTransitionFromInputToCompletion() {
        var timer = TransitionTimer()
        XCTAssertFalse(timer.isRunning)
        timer.begin(.open, inputTimestamp: 10.0)
        XCTAssertTrue(timer.isRunning)
        XCTAssertEqual(timer.runningKind, .open)
        XCTAssertTrue(timer.markMovingFrame(timestamp: 10.020))
        XCTAssertFalse(timer.markMovingFrame(timestamp: 10.036))  // only the first one counts
        let sample = timer.complete(timestamp: 10.330)
        XCTAssertFalse(timer.isRunning)
        XCTAssertEqual(sample?.kind, .open)
        XCTAssertEqual(sample?.totalDuration ?? 0, 0.330, accuracy: 1e-9)
        XCTAssertEqual(sample?.startDelay ?? 0, 0.020, accuracy: 1e-9)
        XCTAssertEqual(timer.samples.count, 1)
    }

    func testCompleteOrFrameWithoutBeginRecordNothing() {
        var timer = TransitionTimer()
        XCTAssertFalse(timer.markMovingFrame(timestamp: 1))
        XCTAssertNil(timer.complete(timestamp: 2))
        XCTAssertEqual(timer.summary().count, 0)
        XCTAssertNil(timer.summary().totalP50)
        XCTAssertNil(timer.summary().delayMax)
    }

    func testANewBeginInterruptsTheRunningTransition() {
        var timer = TransitionTimer()
        timer.begin(.open, inputTimestamp: 1.0)
        timer.markMovingFrame(timestamp: 1.02)
        timer.begin(.close, inputTimestamp: 1.1)  // closed again mid-flight
        XCTAssertEqual(timer.interrupted, 1)
        XCTAssertEqual(timer.runningKind, .close)
        let sample = timer.complete(timestamp: 1.4)
        XCTAssertEqual(sample?.kind, .close)
        XCTAssertNil(sample?.startDelay)  // the open's frame does not leak into the close
        XCTAssertEqual(sample?.totalDuration ?? 0, 0.3, accuracy: 1e-9)
        timer.begin(.open, inputTimestamp: 5)
        timer.cancel()
        XCTAssertEqual(timer.interrupted, 2)
        XCTAssertEqual(timer.samples.count, 1)
        timer.cancel()  // nothing running: not counted
        XCTAssertEqual(timer.interrupted, 2)
    }

    func testPercentilesPerKind() {
        var timer = TransitionTimer()
        var t = 100.0
        // Opens: 0.301 ... 0.320 s, start delay 0.010 ... 0.029 s.
        for k in 1...20 {
            timer.begin(.open, inputTimestamp: t)
            timer.markMovingFrame(timestamp: t + 0.009 + Double(k) * 0.001)
            timer.complete(timestamp: t + 0.300 + Double(k) * 0.001)
            t += 1
        }
        // Closes: 0.25 s, no moving frame marked.
        for _ in 0..<4 {
            timer.begin(.close, inputTimestamp: t)
            timer.complete(timestamp: t + 0.25)
            t += 1
        }
        let open = timer.summary(for: .open)
        XCTAssertEqual(open.count, 20)
        XCTAssertEqual(open.totalP50 ?? 0, 0.310, accuracy: 1e-9)
        XCTAssertEqual(open.totalP95 ?? 0, 0.319, accuracy: 1e-9)
        XCTAssertEqual(open.totalMax ?? 0, 0.320, accuracy: 1e-9)
        XCTAssertEqual(open.delayCount, 20)
        XCTAssertEqual(open.delayP50 ?? 0, 0.019, accuracy: 1e-9)
        XCTAssertEqual(open.delayMax ?? 0, 0.029, accuracy: 1e-9)

        let close = timer.summary(for: .close)
        XCTAssertEqual(close.count, 4)
        XCTAssertEqual(close.totalP95 ?? 0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(close.delayCount, 0)
        XCTAssertNil(close.delayP50)

        let all = timer.summary()
        XCTAssertEqual(all.count, 24)
        XCTAssertEqual(all.totalMax ?? 0, 0.320, accuracy: 1e-9)
    }

    func testKeepsOnlyTheLatestSamples() {
        var timer = TransitionTimer(capacity: 3)
        for k in 0..<5 {
            let start = Double(k) * 10
            let completion = start + Double(k + 1) * 0.1
            timer.record(TransitionSample(kind: .open, start: start, firstMovingFrame: nil, completion: completion))
        }
        XCTAssertEqual(timer.samples.count, 3)
        XCTAssertEqual(timer.samples.first?.start, 20)
        XCTAssertEqual(timer.summary().totalMax ?? 0, 0.5, accuracy: 1e-9)
        timer.reset()
        XCTAssertTrue(timer.samples.isEmpty)
        XCTAssertEqual(timer.interrupted, 0)
        XCTAssertFalse(timer.isRunning)
    }

    func testNonFiniteCompletionIsDropped() {
        var timer = TransitionTimer()
        timer.begin(.open, inputTimestamp: 1)
        XCTAssertNil(timer.complete(timestamp: .nan))
        XCTAssertFalse(timer.isRunning)
        XCTAssertEqual(timer.samples.count, 0)
    }
}
