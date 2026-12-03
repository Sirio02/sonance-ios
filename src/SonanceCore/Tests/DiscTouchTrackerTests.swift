import Foundation
import SonanceCore
import XCTest

/// Point at `angle` (radians, clockwise in y-down screen coordinates) and `radius` around `center`.
private func discPoint(_ angle: Double, radius: Double = 60, center: DiscPoint = DiscPoint(x: 0, y: 0)) -> DiscPoint {
    DiscPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
}

final class DiscTouchTrackerTests: XCTestCase {
    private func makeTracker() -> DiscTouchTracker {
        DiscTouchTracker(center: DiscPoint(x: 0, y: 0), radius: 100)
    }

    func testClockwiseOnScreenIsPositive() {
        var tracker = makeTracker()
        XCTAssertEqual(tracker.begin(TouchSample(x: 50, y: 0, timestamp: 0)), 0, accuracy: 1e-12)
        // From the right edge to the bottom: clockwise on a y-down screen.
        let delta = tracker.add(TouchSample(x: 0, y: 50, timestamp: 0.01))
        XCTAssertEqual(delta, Double.pi / 2, accuracy: 1e-12)
        XCTAssertEqual(tracker.rotation, Double.pi / 2, accuracy: 1e-12)
        // Back: anticlockwise is negative.
        XCTAssertEqual(tracker.add(TouchSample(x: 50, y: 0, timestamp: 0.02)), -Double.pi / 2, accuracy: 1e-12)
    }

    func testUnwrapAcrossPiAccumulatesFullTurns() {
        var tracker = makeTracker()
        tracker.begin(TouchSample(point: discPoint(0), timestamp: 0))
        let steps = 32
        for k in 1...steps {
            let delta = tracker.add(TouchSample(point: discPoint(Double(k) * Double.pi / 8), timestamp: Double(k) * 0.008))
            XCTAssertEqual(delta, Double.pi / 8, accuracy: 1e-9)
            XCTAssertLessThanOrEqual(abs(delta), Double.pi)
        }
        XCTAssertEqual(tracker.rotation, 4 * Double.pi, accuracy: 1e-9)  // two full turns
    }

    func testDeadZoneHoldsTheAngleAndRestartsFromTheExit() {
        var tracker = makeTracker()
        tracker.begin(TouchSample(x: 50, y: 0, timestamp: 0))
        XCTAssertNil(tracker.angle(of: DiscPoint(x: 5, y: 5)))  // 7 pt < 15% of 100
        XCTAssertEqual(tracker.add(TouchSample(x: 5, y: 5, timestamp: 0.01)), 0)
        // Leaves the zone at 90 degrees: no rotation for the jump through the center.
        XCTAssertEqual(tracker.add(TouchSample(x: 0, y: 50, timestamp: 0.02)), 0)
        XCTAssertEqual(tracker.add(TouchSample(x: -50, y: 0, timestamp: 0.03)), Double.pi / 2, accuracy: 1e-12)
        XCTAssertEqual(tracker.rotation, Double.pi / 2, accuracy: 1e-12)
    }

    func testFirstContactInsideTheDeadZone() {
        var tracker = makeTracker()
        XCTAssertEqual(tracker.begin(TouchSample(x: 1, y: 1, timestamp: 0)), 0)
        XCTAssertEqual(tracker.add(TouchSample(x: 0, y: 50, timestamp: 0.01)), 0)
        XCTAssertEqual(tracker.add(TouchSample(x: -50, y: 0, timestamp: 0.02)), Double.pi / 2, accuracy: 1e-12)
    }

    func testReleaseVelocityFromTheLastSamples() {
        var tracker = makeTracker()
        let omega = 3.0  // rad/s
        let interval = 1.0 / 120
        tracker.begin(TouchSample(point: discPoint(0), timestamp: 0))
        var t = 0.0
        for _ in 0..<12 {
            t += interval
            _ = tracker.add(TouchSample(point: discPoint(omega * t), timestamp: t))
        }
        XCTAssertEqual(tracker.releaseVelocity(at: t + 0.004), omega, accuracy: 0.01)
    }

    func testReleaseVelocityUsesOnlyTheRecentWindow() {
        var tracker = makeTracker()
        let interval = 1.0 / 120
        tracker.begin(TouchSample(point: discPoint(0), timestamp: 0))
        var t = 0.0
        var angle = 0.0
        // Fast for 100 ms, then slow for 60 ms: the release velocity is the slow one.
        for _ in 0..<12 {
            t += interval
            angle += 8 * interval
            _ = tracker.add(TouchSample(point: discPoint(angle), timestamp: t))
        }
        for _ in 0..<7 {
            t += interval
            angle += 1 * interval
            _ = tracker.add(TouchSample(point: discPoint(angle), timestamp: t))
        }
        XCTAssertEqual(tracker.releaseVelocity(at: t), 1, accuracy: 0.05)
    }

    func testStillFingerBeforeLiftGivesZeroVelocity() {
        var tracker = makeTracker()
        let interval = 1.0 / 120
        tracker.begin(TouchSample(point: discPoint(0), timestamp: 0))
        var t = 0.0
        for _ in 0..<12 {
            t += interval
            _ = tracker.add(TouchSample(point: discPoint(3 * t), timestamp: t))
        }
        XCTAssertGreaterThan(tracker.releaseVelocity(at: t + 0.004), 2.9)
        XCTAssertEqual(tracker.releaseVelocity(at: t + 0.1), 0)
    }

    func testStillSamplesBeforeLiftGiveZeroVelocity() {
        var tracker = makeTracker()
        let interval = 1.0 / 120
        tracker.begin(TouchSample(point: discPoint(0), timestamp: 0))
        var t = 0.0
        for _ in 0..<12 {
            t += interval
            _ = tracker.add(TouchSample(point: discPoint(3 * t), timestamp: t))
        }
        let resting = discPoint(3 * t)
        for _ in 0..<8 {
            t += interval
            _ = tracker.add(TouchSample(point: resting, timestamp: t))
        }
        XCTAssertEqual(tracker.releaseVelocity(at: t), 0)
    }

    func testPredictionNeverEntersTheRealRotation() {
        var tracker = makeTracker()
        tracker.begin(TouchSample(point: discPoint(0), timestamp: 0))
        _ = tracker.add(TouchSample(point: discPoint(0.1), timestamp: 0.008))
        let extra = tracker.foldPrediction(TouchSample(point: discPoint(0.15), timestamp: 0.016))
        XCTAssertEqual(extra, 0.05, accuracy: 1e-12)
        XCTAssertEqual(tracker.rotation, 0.1, accuracy: 1e-12)
        XCTAssertEqual(tracker.predictedRotation, 0.05, accuracy: 1e-12)
        XCTAssertEqual(tracker.takePrediction(), 0.05, accuracy: 1e-12)
        XCTAssertEqual(tracker.predictedRotation, 0)
    }

    func testPredictionIsClamped() {
        var tracker = makeTracker()
        tracker.begin(TouchSample(point: discPoint(0), timestamp: 0))
        XCTAssertEqual(
            tracker.foldPrediction(TouchSample(point: discPoint(1.5), timestamp: 0.01)),
            tracker.maximumPredictedRotation, accuracy: 1e-12)
    }

    func testContains() {
        let tracker = makeTracker()
        XCTAssertTrue(tracker.contains(DiscPoint(x: 0, y: 99)))
        XCTAssertFalse(tracker.contains(DiscPoint(x: 80, y: 80)))
    }
}
