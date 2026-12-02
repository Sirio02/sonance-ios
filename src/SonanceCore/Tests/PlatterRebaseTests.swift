import Foundation
import SonanceCore
import XCTest

// Track boundaries and track changes (docs/design/platter-dsp.md, section 11): `rebase` re-expresses
// the platter in another coordinate system without any audible change, and a jump can land in
// another timeline.

final class PlatterRebaseTests: XCTestCase {
    private func makeModel(
        source: Double, output: Double = 48_000, frame: Double, motorOn: Bool = true
    ) -> PlatterModel {
        var config = PlatterConfig()
        config.sourceSampleRate = source
        config.outputSampleRate = output
        return PlatterModel(config: config, playheadFrame: frame, motorOn: motorOn)
    }

    func testRebaseKeepsTimeRateAndMotor() {
        var model = makeModel(source: 44_100, frame: 40_000)
        model.advance(frames: 1_000)
        let seconds = model.playheadSeconds
        let rate = model.rate
        XCTAssertEqual(model.sourceStep, 44_100.0 / 48_000.0, accuracy: 1e-12)

        model.rebase(origin: 44_100, timeline: 7, sourceSampleRate: 48_000)
        XCTAssertEqual(model.timeline, 7)
        XCTAssertEqual(model.config.sourceSampleRate, 48_000)
        // Same instant of audio, one second earlier on the new track's clock.
        XCTAssertEqual(model.playheadSeconds, seconds - 1, accuracy: 1e-12)
        XCTAssertEqual(model.rate, rate)
        XCTAssertEqual(model.motorRate, 1)
        XCTAssertEqual(model.sourceStep, 1, accuracy: 1e-15)
        XCTAssertEqual(model.snapshot.timeline, 7)
    }

    func testEqualRatesAndAWholeOriginKeepTheRecordAligned() {
        var model = makeModel(source: 48_000, frame: 1_000)
        XCTAssertTrue(model.isAligned)
        model.rebase(origin: 5_000, timeline: 2, sourceSampleRate: 48_000)
        XCTAssertEqual(model.playhead, -4_000)
        XCTAssertTrue(model.isAligned, "a bit-exact copy stays bit-exact across the boundary")
        model.advance(frames: 10)
        XCTAssertEqual(model.playhead, -3_990)
    }

    /// The hand keeps driving the record across a boundary: a model that rebases in the middle of a
    /// scratch follows the same trajectory, in seconds, as one that does not.
    func testAGestureCarriesOnAcrossARebase() {
        let hand: (Double) -> Double = { t in 0.05 * (1 - cos(2 * Double.pi * 4 * t)) }
        var reference: [Double] = []
        var referenceModel = makeModel(source: 48_000, frame: 200_000)
        referenceModel.handBegin(timestamp: 1_000)
        driveHand(&referenceModel, touchSeconds: 0.5, totalSeconds: 0.5, hand: hand) { model in
            reference.append(model.playheadSeconds)
        }

        for newRate in [48_000.0, 44_100.0, 96_000.0] {
            let rebaseAt = 9_000
            let origin = 150_000.0
            var subject = makeModel(source: 48_000, frame: 200_000)
            subject.handBegin(timestamp: 1_000)
            var index = 0
            var rebased = false
            var worst = 0.0
            driveHandWithHook(&subject, touchSeconds: 0.5, totalSeconds: 0.5, hand: hand) { model in
                if index == rebaseAt {
                    model.rebase(origin: origin, timeline: 1, sourceSampleRate: newRate)
                    rebased = true
                }
                let expected = rebased ? reference[index] - origin / 48_000 : reference[index]
                worst = max(worst, abs(model.playheadSeconds - expected))
                index += 1
            }
            XCTAssertTrue(rebased)
            XCTAssertEqual(index, reference.count)
            XCTAssertEqual(subject.config.sourceSampleRate, newRate)
            XCTAssertEqual(subject.mode, .hand)
            XCTAssertEqual(subject.rate, referenceModel.rate, accuracy: 1e-9)
            // Same trajectory in seconds (only rounding differs), for any new sample rate.
            XCTAssertLessThan(worst, 1e-9, "new rate \(newRate)")
        }
    }

    func testAPendingSeekIsCarriedIntoTheNewCoordinates() {
        var model = makeModel(source: 48_000, frame: 10_000)
        model.seek(toFrame: 30_000)
        model.rebase(origin: 20_000, timeline: 3, sourceSampleRate: 48_000)
        model.completeJump()
        XCTAssertEqual(model.playhead, 10_000)
        XCTAssertEqual(model.timeline, 3)
    }

    func testAJumpToAnotherTimelineLandsExactlyAndCoupled() {
        var model = makeModel(source: 48_000, frame: 123_456.25)
        model.handBegin(timestamp: 1)
        model.handEnd(velocityTurnsPerSecond: 0, timestamp: 1.1)
        XCTAssertEqual(model.mode, .releasing)
        model.seek(toFrame: 0, timeline: 9, sourceSampleRate: 44_100)
        XCTAssertTrue(model.pendingJump)
        XCTAssertEqual(model.timeline, 0, "nothing changes before the fade reaches zero")
        model.completeJump()
        XCTAssertFalse(model.pendingJump)
        XCTAssertEqual(model.timeline, 9)
        XCTAssertEqual(model.playhead, 0, "exact landing on the first frame of the new track")
        XCTAssertEqual(model.config.sourceSampleRate, 44_100)
        XCTAssertEqual(model.mode, .coupled)
        XCTAssertEqual(model.rate, model.motorRate)
        XCTAssertEqual(model.sourceStep, 44_100.0 / 48_000.0, accuracy: 1e-12)
    }

    func testAJumpWithinTheSameTimelineIsAPlainSeek() {
        var a = makeModel(source: 48_000, frame: 5_000)
        var b = a
        a.seek(toFrame: 9_000)
        b.seek(toFrame: 9_000, timeline: 0, sourceSampleRate: 48_000)
        a.completeJump()
        b.completeJump()
        XCTAssertEqual(a.snapshot, b.snapshot)
    }
}

/// Like `driveHand`, but lets the hook mutate the model before every step.
func driveHandWithHook(
    _ model: inout PlatterModel,
    touchSeconds: Double,
    totalSeconds: Double,
    touchRate: Double = 60,
    delay: Double = 0.010,
    baseTime: Double = 1_000,
    sampleRate: Double = testSampleRate,
    hand: (Double) -> Double,
    beforeStep: (inout PlatterModel) -> Void
) {
    var arrivals: [Int] = []
    var deltas: [Double] = []
    var stamps: [Double] = []
    var previous = hand(0)
    var k = 1
    while Double(k) / touchRate <= touchSeconds + 1e-9 {
        let t = Double(k) / touchRate
        let current = hand(t)
        arrivals.append(Int((t + delay) * sampleRate))
        deltas.append(current - previous)
        stamps.append(baseTime + t)
        previous = current
        k += 1
    }
    var next = 0
    let frames = Int(totalSeconds * sampleRate)
    for n in 0..<frames {
        while next < arrivals.count && arrivals[next] <= n {
            model.handMove(deltaTurns: deltas[next], timestamp: stamps[next])
            next += 1
        }
        beforeStep(&model)
        model.stepFrame()
    }
}
