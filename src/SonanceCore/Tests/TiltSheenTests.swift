import Foundation
import SonanceCore
import XCTest

final class TiltSheenTests: XCTestCase {
    private func settle(_ filter: inout TiltSheenFilter, x: Double, y: Double, z: Double,
                        seconds: Double) -> SheenPose {
        var pose = SheenPose.rest
        for _ in 0..<Int(seconds * 30) {
            pose = filter.update(gravityX: x, gravityY: y, gravityZ: z, dt: 1.0 / 30)
        }
        return pose
    }

    func testRestBeforeAnySampleAndAfterReset() {
        var filter = TiltSheenFilter()
        XCTAssertEqual(filter.pose, .rest)
        _ = settle(&filter, x: 0.7, y: -0.7, z: 0, seconds: 1)
        filter.reset()
        XCTAssertEqual(filter.pose, .rest)
    }

    /// Held upright at any comfortable angle and still: the highlight rests.
    func testStillPhoneRests() {
        for tilt in [0.0, 0.5, 0.9] {
            var filter = TiltSheenFilter()
            let pose = settle(&filter, x: 0, y: -cos(tilt), z: -sin(tilt), seconds: 2)
            XCTAssertEqual(pose.rotation, 0, accuracy: 1e-9)
            XCTAssertEqual(pose.shiftY, 0, accuracy: 1e-6)
        }
    }

    /// Rolled clockwise by 30 degrees: the highlight counter-rotates by 30 degrees (still in the room).
    func testRollCounterRotates() {
        var filter = TiltSheenFilter()
        _ = filter.update(gravityX: 0, gravityY: -1, gravityZ: 0, dt: 0)
        let roll = Double.pi / 6
        let pose = settle(&filter, x: sin(roll), y: -cos(roll), z: 0, seconds: 3)
        XCTAssertEqual(pose.rotation, -roll, accuracy: 1e-3)
    }

    /// Lying flat the roll is undefined: rotation fades to rest instead of jumping.
    func testFlatPhoneFadesRotationToRest() {
        var filter = TiltSheenFilter()
        let pose = settle(&filter, x: 0.05, y: 0.05, z: -0.99, seconds: 3)
        XCTAssertEqual(pose.rotation, 0, accuracy: 1e-9)
    }

    /// A tilt shifts the highlight, bounded, and the shift fades as the baseline adapts.
    func testPitchShiftsThenAdapts() {
        var filter = TiltSheenFilter()
        _ = settle(&filter, x: 0, y: -cos(0.6), z: -sin(0.6), seconds: 2)
        let tilted = settle(&filter, x: 0, y: -cos(1.2), z: -sin(1.2), seconds: 0.5)
        XCTAssertLessThan(tilted.shiftY, -0.02, "tilting back moves the highlight up")
        XCTAssertGreaterThanOrEqual(tilted.shiftY, -filter.maximumShift - 1e-12)
        let adapted = settle(&filter, x: 0, y: -cos(1.2), z: -sin(1.2), seconds: 20)
        XCTAssertLessThan(abs(adapted.shiftY), abs(tilted.shiftY) / 4)
    }

    /// The filter smooths a jump: one 30 Hz step moves only part of the way.
    func testFilterSmoothsAJump() {
        var filter = TiltSheenFilter()
        _ = filter.update(gravityX: 0, gravityY: -1, gravityZ: 0, dt: 0)
        let pose = filter.update(gravityX: 1, gravityY: 0, gravityZ: 0, dt: 1.0 / 30)
        XCTAssertGreaterThan(pose.rotation, -Double.pi / 2 * 0.5)
        XCTAssertLessThan(pose.rotation, 0)
    }

    /// Per-frame smoothing: moves part of the way each frame, converges, snaps at the end, takes the short way
    /// across +-pi and ignores a bad frame time.
    func testApproachingSmoothsBetweenSamples() {
        let target = SheenPose(rotation: 0.5, shiftY: -0.1)
        var pose = SheenPose.rest
        pose = pose.approaching(target, dt: 1.0 / 60)
        XCTAssertGreaterThan(pose.rotation, 0)
        XCTAssertLessThan(pose.rotation, 0.5 * 0.4, "one 60 Hz frame covers less than 40 %")
        for _ in 0..<120 { pose = pose.approaching(target, dt: 1.0 / 60) }
        XCTAssertEqual(pose, target, "converged and snapped within two seconds")

        let nearPi = SheenPose(rotation: 3.1, shiftY: 0)
        let across = nearPi.approaching(SheenPose(rotation: -3.1, shiftY: 0), dt: 1.0 / 60)
        XCTAssertGreaterThan(abs(across.rotation), 3.1 - 1e-9, "short way round, through pi")

        XCTAssertEqual(pose.approaching(.rest, dt: .nan), pose)
        XCTAssertEqual(pose.approaching(.rest, dt: 0), pose)
    }

    func testNonFiniteSamplesAreIgnored() {
        var filter = TiltSheenFilter()
        let before = settle(&filter, x: 0.3, y: -0.9, z: -0.3, seconds: 1)
        let after = filter.update(gravityX: .nan, gravityY: -1, gravityZ: 0, dt: 1.0 / 30)
        XCTAssertEqual(before, after)
        let afterBadStep = filter.update(gravityX: 0.3, gravityY: -0.9, gravityZ: -0.3, dt: .infinity)
        XCTAssertTrue(afterBadStep.rotation.isFinite && afterBadStep.shiftY.isFinite)
    }
}
