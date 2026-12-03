import Foundation
import SonanceCore
import XCTest

private func sample(_ angle: Double, _ t: Double, radius: Double = 60) -> TouchSample {
    TouchSample(x: radius * cos(angle), y: radius * sin(angle), timestamp: t)
}

private func moveDeltas(_ outputs: [DiscGestureOutput]) -> [Double] {
    outputs.compactMap { output in
        if case let .move(delta, _) = output { return delta }
        return nil
    }
}

private func moveTimestamps(_ outputs: [DiscGestureOutput]) -> [Double] {
    outputs.compactMap { output in
        if case let .move(_, timestamp) = output { return timestamp }
        return nil
    }
}

final class ScratchGestureInterpreterTests: XCTestCase {
    private func makeInterpreter(_ strategy: TapClassifier.Strategy, prediction: Bool = false) -> ScratchGestureInterpreter {
        ScratchGestureInterpreter(
            tracker: DiscTouchTracker(center: DiscPoint(x: 0, y: 0), radius: 100),
            classifier: TapClassifier(strategy: strategy),
            predictionEnabled: prediction)
    }

    func testDeferredTapOnlyToggles() {
        var gesture = makeInterpreter(.deferred)
        XCTAssertEqual(gesture.touchDown(sample(0, 1.0)), [])
        XCTAssertEqual(gesture.touchMoved([sample(0.02, 1.04)], predicted: nil), [])
        XCTAssertEqual(gesture.touchUp(sample(0.02, 1.08)), [.tap])
        XCTAssertFalse(gesture.isActive)
    }

    func testDeferredDragStartsFromTheFirstContactAngle() {
        var gesture = makeInterpreter(.deferred)
        XCTAssertEqual(gesture.touchDown(sample(0, 1.0)), [])
        // 0.1 rad at 60 pt = 6 pt: below the tap threshold, nothing is sent.
        XCTAssertEqual(gesture.touchMoved([sample(0.1, 1.008)], predicted: nil), [])
        // 0.2 rad = 12 pt from the first contact: engages at this sample.
        let crossing = gesture.touchMoved([sample(0.2, 1.016), sample(0.25, 1.024)], predicted: nil)
        XCTAssertEqual(crossing.count, 3)
        guard case let .begin(angle, beginTime) = crossing[0],
              case let .move(carried, carriedTime) = crossing[1],
              case let .move(next, nextTime) = crossing[2]
        else { return XCTFail("unexpected outputs \(crossing)") }
        XCTAssertEqual(angle, 0, accuracy: 1e-12)
        XCTAssertEqual(beginTime, 1.016)
        XCTAssertEqual(carried, 0.2, accuracy: 1e-9)  // the whole rotation since the first contact
        XCTAssertEqual(carriedTime, 1.016)
        XCTAssertEqual(next, 0.05, accuracy: 1e-9)
        XCTAssertEqual(nextTime, 1.024)
        XCTAssertTrue(gesture.isEngaged)
        let lift = gesture.touchUp(sample(0.25, 1.03))
        guard case .end? = lift.last else { return XCTFail("no end in \(lift)") }
        XCTAssertFalse(lift.contains(.tap))
    }

    func testDeferredHoldEngagesOnTickWithoutRotation() {
        var gesture = makeInterpreter(.deferred)
        _ = gesture.touchDown(sample(1, 2.0))
        XCTAssertEqual(gesture.tick(now: 2.1), [])
        XCTAssertEqual(gesture.tick(now: 2.16), [.begin(angle: gesture.tracker.startAngle, timestamp: 2.16)])
        XCTAssertEqual(gesture.touchUp(sample(1, 2.5)), [.end(angularVelocity: 0, timestamp: 2.5)])
    }

    func testImmediateTapSendsBeginEndThenTap() {
        var gesture = makeInterpreter(.immediate)
        XCTAssertEqual(gesture.touchDown(sample(0, 1.0)), [.begin(angle: 0, timestamp: 1.0)])
        XCTAssertEqual(gesture.touchUp(sample(0, 1.05)), [.end(angularVelocity: 0, timestamp: 1.05), .tap])
    }

    func testImmediateFastOutAndBackScratchIsNotATap() {
        var gesture = makeInterpreter(.immediate)
        _ = gesture.touchDown(sample(0, 1.0))
        // Out ~21 pt (0.36 rad at 60 pt) and back to the start within 100 ms, in two batches.
        let out = gesture.touchMoved([sample(0.12, 1.016), sample(0.24, 1.024), sample(0.36, 1.032)], predicted: nil)
        let back = gesture.touchMoved([sample(0.24, 1.048), sample(0.12, 1.064), sample(0.0, 1.080)], predicted: nil)
        XCTAssertEqual(moveDeltas(out).reduce(0, +) + moveDeltas(back).reduce(0, +), 0, accuracy: 1e-9)
        let lift = gesture.touchUp(sample(0, 1.1))  // 100 ms, lifted at the first contact point
        XCTAssertFalse(lift.contains(.tap))
        guard case .end? = lift.last else { return XCTFail("no end in \(lift)") }
    }

    func testPredictionIsFoldedWithRealTimestampsAndRetracted() {
        var gesture = makeInterpreter(.immediate, prediction: true)
        _ = gesture.touchDown(sample(0, 1.0))
        let first = gesture.touchMoved([sample(0.05, 1.008), sample(0.10, 1.016)], predicted: sample(0.15, 1.024))
        XCTAssertEqual(moveTimestamps(first), [1.008, 1.016])  // never the predicted (future) timestamp
        XCTAssertEqual(moveDeltas(first)[0], 0.05, accuracy: 1e-9)
        XCTAssertEqual(moveDeltas(first)[1], 0.10, accuracy: 1e-9)  // 0.05 real + 0.05 predicted
        XCTAssertEqual(gesture.visualRotation, 0.15, accuracy: 1e-9)

        let second = gesture.touchMoved([sample(0.15, 1.024), sample(0.20, 1.032)], predicted: sample(0.25, 1.040))
        XCTAssertEqual(moveTimestamps(second), [1.024, 1.032])
        XCTAssertEqual(moveDeltas(second)[0], 0, accuracy: 1e-9)  // the prediction came true: retracted
        XCTAssertEqual(moveDeltas(second)[1], 0.10, accuracy: 1e-9)

        let lift = gesture.touchUp(sample(0.20, 1.036))
        let sent = moveDeltas(first) + moveDeltas(second) + moveDeltas(lift)
        XCTAssertEqual(sent.reduce(0, +), 0.20, accuracy: 1e-9)  // sum of deltas = real rotation
        XCTAssertEqual(moveTimestamps(lift), [1.036])
        guard case .end? = lift.last else { return XCTFail("no end in \(lift)") }
    }

    func testPredictionOffSendsOnlyRealRotation() {
        var gesture = makeInterpreter(.immediate, prediction: false)
        _ = gesture.touchDown(sample(0, 1.0))
        let moves = gesture.touchMoved([sample(0.05, 1.008)], predicted: sample(0.5, 1.016))
        XCTAssertEqual(moveDeltas(moves)[0], 0.05, accuracy: 1e-9)
    }

    func testCancelRetractsThePredictionAndEndsWithZeroVelocity() {
        var gesture = makeInterpreter(.immediate, prediction: true)
        _ = gesture.touchDown(sample(0, 1.0))
        _ = gesture.touchMoved([sample(0.05, 1.008)], predicted: sample(0.08, 1.016))
        let cancelled = gesture.touchCancelled(timestamp: 1.02)
        XCTAssertEqual(cancelled.count, 2)
        XCTAssertEqual(moveDeltas(cancelled)[0], -0.03, accuracy: 1e-9)
        XCTAssertEqual(cancelled.last, .end(angularVelocity: 0, timestamp: 1.02))
        XCTAssertFalse(gesture.isActive)
    }

    func testCancelBeforeEngagingSendsNothing() {
        var gesture = makeInterpreter(.deferred)
        _ = gesture.touchDown(sample(0, 1.0))
        XCTAssertEqual(gesture.touchCancelled(timestamp: 1.05), [])
    }

    func testFlickReleaseCarriesTheVelocity() {
        var gesture = makeInterpreter(.deferred)
        _ = gesture.touchDown(sample(0, 1.0))
        var t = 1.0
        var angle = 0.0
        for _ in 0..<10 {
            t += 1.0 / 120
            angle += 12.0 / 120  // 12 rad/s
            _ = gesture.touchMoved([sample(angle, t)], predicted: nil)
        }
        let lift = gesture.touchUp(sample(angle, t + 0.002))
        guard case let .end(velocity, _)? = lift.last else { return XCTFail("no end in \(lift)") }
        XCTAssertEqual(velocity, 12, accuracy: 0.6)
    }

    func testOutputsAfterLiftAreIgnored() {
        var gesture = makeInterpreter(.immediate)
        _ = gesture.touchDown(sample(0, 1.0))
        _ = gesture.touchUp(sample(0, 1.2))
        XCTAssertEqual(gesture.touchMoved([sample(0.3, 1.3)], predicted: nil), [])
        XCTAssertEqual(gesture.tick(now: 2), [])
    }
}
