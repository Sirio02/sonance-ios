import Foundation
import XCTest
@testable import SonanceDiagnostics

final class BackgroundLoadTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    func testTheRateIsMeasuredOnlyWhilePlayingInTheBackground() throws {
        var load = BackgroundLoad()
        XCTAssertFalse(load.update(playing: true, inBackground: false, callbacks: 0, now: start))
        XCTAssertFalse(load.update(playing: true, inBackground: true, callbacks: 24_000, now: start + 60))
        XCTAssertNil(load.callbacksPerSecond, "the stretch on screen does not count")
        XCTAssertTrue(load.update(playing: true, inBackground: true, callbacks: 26_820, now: start + 120))
        XCTAssertEqual(try XCTUnwrap(load.callbacksPerSecond), 47, accuracy: 0.001)
        XCTAssertFalse(load.update(playing: true, inBackground: false, callbacks: 50_000, now: start + 180))
        XCTAssertEqual(load.summary, "callback in background 47 al secondo", "the last measure stays")
    }

    func testAShortStretchAndAResetAreNotMeasured() {
        var load = BackgroundLoad()
        load.update(playing: true, inBackground: true, callbacks: 1_000, now: start)
        XCTAssertFalse(load.update(playing: true, inBackground: true, callbacks: 1_090, now: start + 2))
        XCTAssertTrue(load.update(playing: true, inBackground: true, callbacks: 1_470, now: start + 10), "from the first sample")
        XCTAssertFalse(load.update(playing: true, inBackground: true, callbacks: 10, now: start + 20), "the counter was reset")
        XCTAssertTrue(load.update(playing: true, inBackground: true, callbacks: 480, now: start + 30))
        XCTAssertEqual(load.callbacksPerSecond ?? 0, 47, accuracy: 0.001)
    }

    func testAPauseEndsTheStretch() {
        var load = BackgroundLoad()
        load.update(playing: true, inBackground: true, callbacks: 0, now: start)
        load.update(playing: false, inBackground: true, callbacks: 100, now: start + 10)
        XCTAssertFalse(load.update(playing: true, inBackground: true, callbacks: 100, now: start + 600))
        XCTAssertNil(load.callbacksPerSecond)
        XCTAssertEqual(load.summary, "callback in background non misurati")
    }
}
