import Foundation
import SonanceCore
import XCTest

// Properties proved here are listed in docs/design/platter-dsp.md, section "Properties proved by tests".
// XCTest (not swift-testing): it ships with the Swift 6 toolchains on Linux, Windows and macOS and
// needs no macro plugin.

final class PlatterModelTests: XCTestCase {
    private let fs = testSampleRate
    private let speeds: [Double] = [PlatterMath.rpm33, PlatterMath.rpm45, PlatterMath.rpm78]

    private func makeModel(
        frame: Double = 480_000, motorOn: Bool = true, _ edit: (inout PlatterConfig) -> Void = { _ in }
    ) -> PlatterModel {
        var config = PlatterConfig()
        edit(&config)
        return PlatterModel(config: config, playheadFrame: frame, motorOn: motorOn)
    }

    // MARK: Rotation <-> audio mapping (SPEC 19 #1, #2)

    func testConstants() {
        XCTAssertEqual(PlatterMath.secondsPerTurn(rpm: PlatterMath.rpm33), 1.8, accuracy: 1e-12)
        XCTAssertEqual(PlatterMath.degreesPerSecond(rpm: PlatterMath.rpm33), 200, accuracy: 1e-9)
        XCTAssertEqual(PlatterMath.secondsPerTurn(rpm: PlatterMath.rpm45), 60.0 / 45.0, accuracy: 1e-12)
        XCTAssertEqual(PlatterMath.secondsPerTurn(rpm: PlatterMath.rpm78), 60.0 / 78.0, accuracy: 1e-12)
    }

    func testFreePlayOneTurnIsSixtyOverRpmSeconds() {
        for rpm in speeds {
            var model = makeModel(frame: 0) { $0.rpm = rpm }
            let frames = Int((60.0 / rpm * fs).rounded())
            model.advance(frames: frames)
            // One turn of the disc = 60 / rpm seconds of audio (+-2% allowed, exact in practice).
            XCTAssertEqual(model.angleTurns, 1.0, accuracy: 1e-4, "rpm \(rpm)")
            XCTAssertEqual(model.playheadSeconds, 60.0 / rpm, accuracy: 0.02 * 60.0 / rpm)
        }
    }

    func testHandRotationOfOneTurnMovesSixtyOverRpmSecondsOfAudio() {
        for rpm in speeds {
            for motorOn in [false, true] {
                var model = makeModel(motorOn: motorOn) { $0.rpm = rpm }
                let start = model.playhead
                model.handBegin(timestamp: 1_000)
                let duration = 0.9
                // One full clockwise turn with an ease-in / ease-out profile (peak speed = 2x mean).
                driveHand(&model, touchSeconds: duration, totalSeconds: duration + 0.2) { t in
                    t / duration - sin(2 * Double.pi * t / duration) / (2 * Double.pi)
                }
                let seconds = (model.playhead - start) / fs
                let expected = 60.0 / rpm
                // Paused: the mapping is exact. Playing: the record first coasts to a stop
                // (rate / omega seconds of audio), still far inside the +-2% of SPEC 19 #1.
                let tolerance = motorOn ? 0.02 : 1e-4
                XCTAssertEqual(seconds / expected, 1.0, accuracy: tolerance, "rpm \(rpm) motor \(motorOn)")
                XCTAssertEqual(model.rate, 0, accuracy: 1e-6, "finger still = record still")
            }
        }
    }

    func testAngleIsAFunctionOfThePlayheadAtAnyPitch() {
        for rpm in speeds {
            for pitch in [1.08, 0.92, 1.0] {
                var model = makeModel(frame: 0) {
                    $0.rpm = rpm
                    $0.pitch = pitch
                }
                let frames = 480_000  // 10 s of wall clock
                model.advance(frames: frames)
                // Independent expectation: the playhead advanced `pitch` seconds per second, and
                // the angle is playhead * rpm * 6 deg/s with no other speed factor.
                let playheadSeconds = Double(frames) * pitch / fs
                let expected = PlatterMath.angleDegrees(playheadSeconds: playheadSeconds, rpm: rpm)
                let error = PlatterMath.angularDistanceDegrees(model.angleDegrees, expected)
                XCTAssertLessThan(abs(error), 1.0, "rpm \(rpm) pitch \(pitch)")
                XCTAssertLessThan(abs(error), 1e-3)
            }
        }
    }

    func testQuarterTurnOfTheHandTurnsTheDiscNinetyDegrees() {
        for rpm in speeds {
            var model = makeModel(frame: 12_345, motorOn: false) { $0.rpm = rpm }
            let before = model.angleDegrees
            model.handBegin(timestamp: 1_000)
            driveHand(&model, touchSeconds: 0.3, totalSeconds: 0.5) { t in 0.25 * min(t / 0.3, 1) }
            let turned = PlatterMath.angularDistanceDegrees(model.angleDegrees, before)
            XCTAssertEqual(turned, 90, accuracy: 1.0, "rpm \(rpm)")

            // And back, anticlockwise = reverse.
            model.handEnd(velocityTurnsPerSecond: 0, timestamp: 1_001)
            model.handBegin(timestamp: 1_002)
            let middle = model.angleDegrees
            driveHand(&model, touchSeconds: 0.3, totalSeconds: 0.5, baseTime: 1_002) { t in
                -0.25 * min(t / 0.3, 1)
            }
            let back = PlatterMath.angularDistanceDegrees(model.angleDegrees, middle)
            XCTAssertEqual(back, -90, accuracy: 1.0, "rpm \(rpm)")
        }
    }

    // MARK: Motor (SPEC 7.3: brake / start 0-3 s)

    func testMotorStartAndBrakeTakeTheConfiguredTime() {
        let cases: [(start: Double, brake: Double)] = [(0.6, 0.8), (0, 0), (3, 3), (0.25, 1.5)]
        for item in cases {
            var model = makeModel(frame: 0, motorOn: false) {
                $0.startTime = item.start
                $0.brakeTime = item.brake
            }
            XCTAssertEqual(model.rate, 0)
            model.setMotor(on: true)
            var previous = model.rate
            var monotonic = true
            var startFrames = 0
            while model.rate != 1 && startFrames < 200_000 {
                model.stepFrame()
                if model.rate < previous { monotonic = false }
                previous = model.rate
                startFrames += 1
            }
            // "0 s" still ramps over minimumRampTime (5 ms): the rate never steps.
            let expectedStart = max(item.start, model.config.minimumRampTime) * fs
            XCTAssertEqual(Double(startFrames), expectedStart, accuracy: 2, "start \(item.start)")
            XCTAssertTrue(monotonic)
            XCTAssertEqual(model.rate, 1, "the motor lands exactly on the target")

            model.setMotor(on: false)
            let brakeFrames = stepUntil(&model, limit: 200_000) { $0.rate == 0 }
            let expectedBrake = max(item.brake, model.config.minimumRampTime) * fs
            XCTAssertEqual(Double(brakeFrames), expectedBrake, accuracy: 2, "brake \(item.brake)")
        }
    }

    func testPitchChangeRampsAndLands() {
        var model = makeModel(frame: 0)
        model.setPitch(1.08)
        var largestStep = 0.0
        var previous = model.rate
        for _ in 0..<48_000 {
            model.stepFrame()
            largestStep = max(largestStep, abs(model.rate - previous))
            previous = model.rate
        }
        XCTAssertEqual(model.rate, 1.08)
        XCTAssertLessThan(largestStep, 1e-3)
    }

    // MARK: Release, flick, backspin (SPEC 7.3, 19 #1)

    func testReleaseReturnsToSpeedWithinTheConfiguredTime() {
        let releases: [(name: String, speed: Double)] = [("hold", 0), ("backward", -1.5), ("forward", 2)]
        for releaseTime in [0.2, 0.1, 0.3] {
            for item in releases {
                var model = makeModel { $0.releaseTime = releaseTime }
                model.handBegin(timestamp: 1_000)
                driveHand(&model, touchSeconds: 0.5, totalSeconds: 0.5) { t in item.speed * t / 1.8 }
                XCTAssertEqual(model.rate, item.speed, accuracy: 0.05, item.name)
                model.handEnd(velocityTurnsPerSecond: item.speed / 1.8, timestamp: 1_000.5)
                XCTAssertEqual(model.mode, .releasing)

                var previousDistance = abs(1 - model.rate)
                var monotonic = true
                var frames = 0
                while model.mode != .coupled && frames < 96_000 {
                    model.stepFrame()
                    let distance = abs(1 - model.rate)
                    if distance > previousDistance { monotonic = false }
                    previousDistance = distance
                    frames += 1
                }
                XCTAssertLessThanOrEqual(Double(frames), releaseTime * fs + 2, "\(item.name) \(releaseTime)")
                XCTAssertLessThanOrEqual(releaseTime, 0.3)
                XCTAssertTrue(monotonic, "the return never overshoots")
                XCTAssertEqual(model.rate, 1, "back at exactly 1x")
            }
        }
    }

    func testAfterReleaseThePlayheadAlignsToAWholeFrame() {
        var model = makeModel()
        model.handBegin(timestamp: 1_000)
        driveHand(&model, touchSeconds: 0.3, totalSeconds: 0.4) { t in 0.031 * sin(9 * t) }
        model.handEnd(velocityTurnsPerSecond: 0, timestamp: 1_000.4)
        _ = stepUntil(&model, limit: 96_000) { $0.mode == .coupled }
        let frames = stepUntil(&model, limit: 96_000) { $0.isAligned }
        // At most half a frame to cover at alignmentStep (0.001) frames per frame.
        XCTAssertLessThanOrEqual(frames, 502)
        XCTAssertEqual(model.playhead, model.playhead.rounded())
        let aligned = model.playhead
        model.advance(frames: 1_000)
        XCTAssertEqual(model.playhead, aligned + 1_000, "exactly one source frame per output frame")
    }

    func testFlickCoastsAndDecays() {
        var model = makeModel()
        model.handBegin(timestamp: 1_000)
        driveHand(&model, touchSeconds: 0.5, totalSeconds: 0.5) { t in 4 * t / 1.8 }
        let startRate = model.rate
        let startPlayhead = model.playhead
        XCTAssertEqual(startRate, 4, accuracy: 0.1)
        model.handEnd(velocityTurnsPerSecond: 4 / 1.8, timestamp: 1_000.5)

        var previous = model.rate
        var monotonic = true
        var frames = 0
        while model.mode != .coupled && frames < 480_000 {
            model.stepFrame()
            if model.rate > previous { monotonic = false }
            previous = model.rate
            frames += 1
        }
        let seconds = Double(frames) / fs
        let expected = (startRate - 1) / model.config.flickDeceleration
        XCTAssertEqual(seconds, expected, accuracy: 0.01)
        XCTAssertGreaterThan(seconds, model.config.releaseTime, "a flick keeps spinning longer than a release")
        XCTAssertTrue(monotonic, "the record only slows down")
        XCTAssertEqual(model.rate, 1)
        XCTAssertGreaterThan(model.playhead, startPlayhead + fs, "the record kept running forward")
    }

    func testBackspinRunsBackwardsThenRecovers() {
        var model = makeModel()
        model.handBegin(timestamp: 1_000)
        driveHand(&model, touchSeconds: 0.5, totalSeconds: 0.5) { t in -4 * t / 1.8 }
        let startRate = model.rate
        let startPlayhead = model.playhead
        XCTAssertEqual(startRate, -4, accuracy: 0.1)
        model.handEnd(velocityTurnsPerSecond: -4 / 1.8, timestamp: 1_000.5)

        var previous = model.rate
        var monotonic = true
        var lowest = model.playhead
        var frames = 0
        while model.mode != .coupled && frames < 480_000 {
            model.stepFrame()
            if model.rate < previous { monotonic = false }
            previous = model.rate
            lowest = min(lowest, model.playhead)
            frames += 1
        }
        let seconds = Double(frames) / fs
        XCTAssertEqual(seconds, (1 - startRate) / model.config.flickDeceleration, accuracy: 0.01)
        XCTAssertTrue(monotonic, "the rate climbs from reverse back to forward")
        XCTAssertLessThan(lowest, startPlayhead - fs, "the audio ran in reverse for more than a second")
        XCTAssertEqual(model.rate, 1)
    }

    func testFlickCanBeDisabled() {
        var model = makeModel { $0.flickEnabled = false }
        model.handBegin(timestamp: 1_000)
        driveHand(&model, touchSeconds: 0.5, totalSeconds: 0.5) { t in 4 * t / 1.8 }
        model.handEnd(velocityTurnsPerSecond: 4 / 1.8, timestamp: 1_000.5)
        let frames = stepUntil(&model, limit: 96_000) { $0.mode == .coupled }
        XCTAssertLessThanOrEqual(Double(frames), model.config.releaseTime * fs + 2)
    }

    // MARK: Hand coupling (SPEC 7.3, ADR 0007)

    func testGrabStopsTheRecordWithoutOvershoot() {
        var model = makeModel(frame: 0)
        model.handBegin(timestamp: 1_000)
        var lowest = model.rate
        var highest = model.rate
        var previous = model.rate
        var largestStep = 0.0
        for _ in 0..<4_800 {
            model.stepFrame()
            lowest = min(lowest, model.rate)
            highest = max(highest, model.rate)
            largestStep = max(largestStep, abs(model.rate - previous))
            previous = model.rate
        }
        XCTAssertGreaterThanOrEqual(lowest, -1e-9, "no reverse blip when the hand lands")
        XCTAssertLessThanOrEqual(highest, 1)
        XCTAssertEqual(model.rate, 0, accuracy: 1e-6, "hand still = record still = silence")
        // Stopping distance = rate / omega = 4 ms of audio.
        XCTAssertEqual(model.playhead, model.config.handTimeConstant * fs, accuracy: 1)
        XCTAssertLessThan(largestStep, 0.02)
    }

    func testSixtyHertzTouchesGiveASmoothRate() {
        for touchRate in [60.0, 120.0] {
            for delay in [0.004, 0.010, 0.018] {
                var model = makeModel(motorOn: false)
                model.handBegin(timestamp: 1_000)
                var rates: [Double] = []
                rates.reserveCapacity(48_000)
                driveHand(
                    &model, touchSeconds: 1, totalSeconds: 1, touchRate: touchRate, delay: delay,
                    hand: { t in 1.5 * t / 1.8 },
                    observe: { rates.append($0.rate) })
                var largestStep = 0.0
                for i in 1..<rates.count {
                    largestStep = max(largestStep, abs(rates[i] - rates[i - 1]))
                }
                // No zipper: the rate never moves by more than 2% of 1x between two samples...
                XCTAssertLessThan(largestStep, 0.02, "touch \(touchRate) delay \(delay)")
                // ...and a steady hand gives a steady pitch (ripple below 2%).
                for i in 9_600..<45_600 {
                    XCTAssertEqual(rates[i], 1.5, accuracy: 0.03, "touch \(touchRate) delay \(delay) frame \(i)")
                    if abs(rates[i] - 1.5) > 0.03 { break }
                }
            }
        }
    }

    func testBabyScratchReversesSmoothly() {
        var model = makeModel()
        model.handBegin(timestamp: 1_000)
        var rates: [Double] = []
        rates.reserveCapacity(48_000)
        // 4 Hz back-and-forth, +-0.05 turn: ideal peak rate = 0.05 * 2 * pi * 4 * 1.8 = 2.26x.
        driveHand(
            &model, touchSeconds: 1, totalSeconds: 1,
            hand: { t in 0.05 * (1 - cos(2 * Double.pi * 4 * t)) },
            observe: { rates.append($0.rate) })
        var largestStep = 0.0
        var reversals = 0
        for i in 1..<rates.count {
            largestStep = max(largestStep, abs(rates[i] - rates[i - 1]))
            if rates[i] * rates[i - 1] < 0 { reversals += 1 }
        }
        XCTAssertGreaterThanOrEqual(reversals, 6)
        XCTAssertLessThan(largestStep, 0.02)
        let idealPeak = 0.05 * 2 * Double.pi * 4 * 1.8
        XCTAssertEqual(rates.max() ?? 0, idealPeak, accuracy: 0.15 * idealPeak)
        XCTAssertEqual(rates.min() ?? 0, -idealPeak, accuracy: 0.15 * idealPeak)
    }

    func testFingerStillMeansSilence() {
        var model = makeModel()
        model.handBegin(timestamp: 1_000)
        // Touch samples stop coming while the finger rests (no events when nothing moves).
        driveHand(&model, touchSeconds: 0.3, totalSeconds: 0.3 + 0.010 + 0.1) { t in 2 * t / 1.8 }
        XCTAssertEqual(model.rate, 0, accuracy: 1e-4)
        model.advance(frames: 48_000)
        XCTAssertEqual(model.rate, 0, accuracy: 1e-9)
        XCTAssertEqual(model.mode, .hand)
    }

    func testRateClampAndLagShedding() {
        var model = makeModel()
        model.handBegin(timestamp: 1_000)
        var largest = 0.0
        // 20 turns per second = 36x: far beyond the clamp.
        driveHand(
            &model, touchSeconds: 0.5, totalSeconds: 0.5,
            hand: { t in 20 * t },
            observe: { largest = max(largest, abs($0.rate)) })
        XCTAssertLessThanOrEqual(largest, model.config.maximumRate)
        XCTAssertGreaterThan(largest, model.config.maximumRate - 0.01)
        // Once the hand stops, the record stops too instead of replaying the lost rotation.
        let stopped = stepUntil(&model, limit: 48_000) { abs($0.rate) < 1e-3 }
        XCTAssertLessThan(Double(stopped) / fs, 0.2)
    }

    // MARK: Slip mode (SPEC 7.3)

    func testSlipGhostKeepsAdvancingWhileTheHandHolds() {
        var model = makeModel(frame: 96_000) { $0.slipEnabled = true }
        model.handBegin(timestamp: 1_000)
        XCTAssertTrue(model.ghostActive)
        model.advance(frames: 24_000)  // half a second holding the record still
        XCTAssertEqual(model.playhead, 96_000 + model.config.handTimeConstant * fs, accuracy: 1)
        XCTAssertEqual(model.ghostPlayhead, 96_000 + 24_000, accuracy: 1e-6, "the ghost ran at 1x")

        model.handEnd(velocityTurnsPerSecond: 0, timestamp: 1_000.5)
        XCTAssertTrue(model.pendingJump)
        model.advance(frames: 144)  // the audio side fades out meanwhile; the ghost keeps running
        let ghost = model.ghostPlayhead
        XCTAssertEqual(ghost, 96_000 + 24_144, accuracy: 1e-6)
        model.completeJump()
        XCTAssertEqual(model.playhead, ghost, "playback resumes from the virtual position")
        XCTAssertEqual(model.mode, .coupled)
        XCTAssertEqual(model.rate, 1)
        XCTAssertFalse(model.ghostActive)
        XCTAssertFalse(model.pendingJump)
    }

    func testSlipGhostFollowsTheMotorNotTheHand() {
        var model = makeModel(frame: 96_000, motorOn: false) { $0.slipEnabled = true }
        model.handBegin(timestamp: 1_000)
        driveHand(&model, touchSeconds: 0.3, totalSeconds: 0.3) { t in t }
        XCTAssertEqual(model.ghostPlayhead, 96_000, "paused: the ghost does not move")
        XCTAssertGreaterThan(model.playhead, 96_000 + 10_000)
    }

    func testWithoutSlipThereIsNoGhostAndNoJump() {
        var model = makeModel()
        model.handBegin(timestamp: 1_000)
        model.advance(frames: 4_800)
        XCTAssertFalse(model.ghostActive)
        model.handEnd(velocityTurnsPerSecond: 0, timestamp: 1_000.1)
        XCTAssertFalse(model.pendingJump)
    }

    // MARK: Seek and limits

    func testSeekWaitsForCompleteJump() {
        var model = makeModel(frame: 1_000)
        model.seek(toFrame: 50_000)
        XCTAssertTrue(model.pendingJump)
        model.advance(frames: 10)
        XCTAssertEqual(model.playhead, 1_010)
        model.completeJump()
        XCTAssertEqual(model.playhead, 50_000)
        XCTAssertFalse(model.pendingJump)
    }

    func testPlayheadLimits() {
        var model = makeModel(frame: 4_800, motorOn: false) {
            $0.lowerLimit = 0
            $0.upperLimit = 480_000
        }
        model.handBegin(timestamp: 1_000)
        var lowest = model.playhead
        // Half a turn backwards = 0.9 s of audio, but only 0.1 s is available before the start.
        driveHand(
            &model, touchSeconds: 0.5, totalSeconds: 0.7,
            hand: { t in -0.5 * min(t / 0.4, 1) },
            observe: { lowest = min(lowest, $0.playhead) })
        XCTAssertEqual(lowest, 0)
        XCTAssertEqual(model.playhead, 0, accuracy: 1)
        // Moving forward again responds at once: the rotation lost against the stop is not owed.
        driveHand(&model, touchSeconds: 0.3, totalSeconds: 0.5, baseTime: 1_001) { t in
            0.1 * min(t / 0.2, 1)
        }
        XCTAssertEqual(model.playhead, 0.1 * 1.8 * fs, accuracy: 2)

        var playing = makeModel(frame: 479_000) {
            $0.lowerLimit = 0
            $0.upperLimit = 480_000
        }
        playing.advance(frames: 2_000)
        XCTAssertEqual(playing.playhead, 480_000)
        XCTAssertTrue(playing.isAtLimit)
    }

    // MARK: Robustness

    func testExtremeInputsNeverProduceNaNOrRunaway() {
        let values: [Double] = [
            .nan, .infinity, -.infinity, 1e308, -1e308, 0, Double.leastNonzeroMagnitude, -1, 1, 1e-9,
        ]
        var model = makeModel(frame: 0)
        model.handBegin(timestamp: .nan)
        for a in values {
            for b in values {
                model.handMove(deltaTurns: a, timestamp: b)
                model.handBegin(timestamp: b)
                model.handMove(deltaTurns: a, timestamp: 1_000)
                model.handMove(deltaTurns: 1, timestamp: 999)  // timestamps going backwards
                model.handMove(deltaTurns: 1, timestamp: 999)  // zero dt
                model.setPitch(a)
                model.setRPM(b)
                model.setMotorTimes(start: a, brake: b)
                model.setReleaseTime(a)
                model.seek(toFrame: a)
                model.completeJump()
                model.advance(frames: 50)
                model.handEnd(velocityTurnsPerSecond: a, timestamp: b)
                model.advance(frames: 50)
                model.handBegin(timestamp: 1_000)
                XCTAssertTrue(model.playhead.isFinite, "\(a) \(b)")
                XCTAssertTrue(model.rate.isFinite, "\(a) \(b)")
                XCTAssertTrue(model.motorRate.isFinite, "\(a) \(b)")
                XCTAssertTrue(model.angleDegrees.isFinite, "\(a) \(b)")
                XCTAssertLessThanOrEqual(abs(model.rate), model.config.maximumRate, "\(a) \(b)")
            }
        }
    }

    func testGarbageConfigurationIsSanitized() {
        var config = PlatterConfig()
        config.outputSampleRate = 0
        config.sourceSampleRate = .nan
        config.rpm = -.infinity
        config.pitch = 1e9
        config.startTime = -5
        config.brakeTime = .nan
        config.releaseTime = 0
        config.handTimeConstant = 0
        config.maximumRate = .infinity
        config.maximumLag = -1
        config.lowerLimit = .nan
        config.upperLimit = -.infinity
        config.alignmentStep = .nan
        var model = PlatterModel(config: config, playheadFrame: .nan, motorOn: true)
        model.handBegin(timestamp: 0)
        model.handMove(deltaTurns: 3, timestamp: 0.016)
        model.advance(frames: 1_000)
        model.handEnd(velocityTurnsPerSecond: 99, timestamp: 0.05)
        model.advance(frames: 1_000)
        XCTAssertTrue(model.playhead.isFinite)
        XCTAssertTrue(model.rate.isFinite)
        XCTAssertLessThanOrEqual(abs(model.rate), 6)
        XCTAssertEqual(model.config, model.config.sanitized(), "the stored config is already legal")
    }

    func testSourceStepFollowsTheSampleRateRatio() {
        var model = makeModel(frame: 0) {
            $0.sourceSampleRate = 44_100
            $0.outputSampleRate = 48_000
        }
        XCTAssertEqual(model.sourceStep, 44_100.0 / 48_000.0, accuracy: 1e-12)
        model.advance(frames: 48_000)
        XCTAssertEqual(model.playheadSeconds, 1, accuracy: 1e-6, "one second of audio per second")
    }
}
