import SonanceCore
import XCTest

final class TapClassifierTests: XCTestCase {
    private let origin = DiscPoint(x: 100, y: 100)

    func testDeferredShortStillTouchIsATap() {
        var classifier = TapClassifier(strategy: .deferred)
        XCTAssertNil(classifier.down(at: origin, timestamp: 10))
        XCTAssertEqual(classifier.phase, .pending)
        XCTAssertNil(classifier.moved(to: DiscPoint(x: 103, y: 100), timestamp: 10.05))
        XCTAssertNil(classifier.tick(now: 10.09))
        let release = classifier.up(at: DiscPoint(x: 103, y: 101), timestamp: 10.1)
        XCTAssertEqual(release, TapClassifier.Release(wasEngaged: false, isTap: true))
        XCTAssertEqual(classifier.phase, .idle)
    }

    func testDeferredMovementEngagesAtTheCrossingSample() {
        var classifier = TapClassifier(strategy: .deferred)
        _ = classifier.down(at: origin, timestamp: 10)
        XCTAssertNil(classifier.moved(to: DiscPoint(x: 105, y: 100), timestamp: 10.02))
        XCTAssertEqual(classifier.moved(to: DiscPoint(x: 109, y: 100), timestamp: 10.03), 10.03)
        XCTAssertEqual(classifier.phase, .engaged)
        XCTAssertNil(classifier.moved(to: DiscPoint(x: 120, y: 100), timestamp: 10.04))
        XCTAssertEqual(
            classifier.up(at: DiscPoint(x: 120, y: 100), timestamp: 10.08),
            TapClassifier.Release(wasEngaged: true, isTap: false))
    }

    func testDeferredHoldEngagesOnTick() {
        var classifier = TapClassifier(strategy: .deferred)
        _ = classifier.down(at: origin, timestamp: 10)
        XCTAssertNil(classifier.tick(now: 10.1))
        XCTAssertEqual(classifier.tick(now: 10.16), 10.16)
        XCTAssertEqual(classifier.phase, .engaged)
        XCTAssertEqual(classifier.up(at: origin, timestamp: 10.5), TapClassifier.Release(wasEngaged: true, isTap: false))
    }

    func testDeferredSlowSampleEngagesByDuration() {
        var classifier = TapClassifier(strategy: .deferred)
        _ = classifier.down(at: origin, timestamp: 10)
        XCTAssertEqual(classifier.moved(to: DiscPoint(x: 102, y: 100), timestamp: 10.2), 10.2)
    }

    func testImmediateEngagesAtTouchDownAndStillReportsTaps() {
        var classifier = TapClassifier(strategy: .immediate)
        XCTAssertEqual(classifier.down(at: origin, timestamp: 10), 10)
        XCTAssertEqual(classifier.phase, .engaged)
        XCTAssertEqual(
            classifier.up(at: DiscPoint(x: 102, y: 100), timestamp: 10.08),
            TapClassifier.Release(wasEngaged: true, isTap: true))
    }

    func testImmediateLongOrMovingTouchIsNotATap() {
        var classifier = TapClassifier(strategy: .immediate)
        _ = classifier.down(at: origin, timestamp: 10)
        XCTAssertEqual(classifier.up(at: origin, timestamp: 10.2), TapClassifier.Release(wasEngaged: true, isTap: false))
        _ = classifier.down(at: origin, timestamp: 11)
        _ = classifier.moved(to: DiscPoint(x: 112, y: 100), timestamp: 11.03)
        XCTAssertEqual(
            classifier.up(at: origin, timestamp: 11.06),
            TapClassifier.Release(wasEngaged: true, isTap: false))
    }

    func testCancelReportsWhetherTheHandWasOn() {
        var classifier = TapClassifier(strategy: .deferred)
        _ = classifier.down(at: origin, timestamp: 10)
        XCTAssertFalse(classifier.cancel())
        _ = classifier.down(at: origin, timestamp: 11)
        _ = classifier.tick(now: 11.2)
        XCTAssertTrue(classifier.cancel())
        XCTAssertEqual(classifier.phase, .idle)
    }
}
