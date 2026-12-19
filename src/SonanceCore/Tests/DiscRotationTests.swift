import SonanceCore
import XCTest

final class DiscRotationTests: XCTestCase {
    private func sample(
        _ timeline: UInt64, _ seconds: Double, rate: Double = 1, at host: Double
    ) -> DiscRotation.Sample {
        DiscRotation.Sample(timeline: timeline, seconds: seconds, rate: rate, hostTime: host)
    }

    func testInTheFirstTrackTheAngleIsThePlayheads() {
        var rotation = DiscRotation()
        XCTAssertEqual(rotation.degrees(sample(1, 0.9, at: 10), at: 10), 180, accuracy: 1e-9)
        XCTAssertEqual(rotation.degrees(sample(1, 0.9, at: 10), at: 10.09), 198, accuracy: 1e-9)
        // A seek in the same track moves the disc to the angle of the new place.
        let turned: Double = rotation.degrees(sample(1, 1.8 * 7, at: 11), at: 11)
        XCTAssertEqual(PlatterMath.angularDistanceDegrees(turned, 0), 0, accuracy: 1e-6)
        XCTAssertEqual(rotation.offset, 0)
    }

    /// The middle of a 12 s fade: from 194 s of one track to 6 s of the next.
    func testTheAngleGoesOnOverATrackChange() {
        var rotation = DiscRotation()
        var previous: Double?
        for frame in 0..<240 {
            let host = 100 + Double(frame) / 60
            let seconds = 192 + Double(frame) / 60
            let changed: Bool = seconds >= 194
            let state = changed ? sample(2, seconds - 188, at: host) : sample(1, seconds, at: host)
            let angle: Double = rotation.degrees(state, at: host + 0.01)
            if let previous {
                let step: Double = PlatterMath.angularDistanceDegrees(angle, previous)
                XCTAssertEqual(step, 200.0 / 60, accuracy: 1e-6, "frame \(frame)")
            }
            previous = angle
        }
        let expected: Double = PlatterMath.angleDegrees(playheadSeconds: 188, rpm: PlatterMath.rpm33)
        XCTAssertEqual(rotation.offset, expected, accuracy: 1e-6)
    }

    /// A hand going back and forth over the change: no jump, and the same place has the same angle afterwards.
    func testBackAndForthOverTheChangeReturnsToTheSameAngle() {
        var rotation = DiscRotation()
        var first: Double?
        var last = 0.0
        for pass in 0..<6 {
            let forward: Bool = pass % 2 == 0
            for step in 0..<60 {
                let host = Double(pass * 60 + step) / 60
                let way = Double(step) / 60
                let seconds = forward ? 193.5 + way : 194.5 - way
                let rate: Double = forward ? 1 : -1
                let state = seconds >= 194
                    ? sample(2, seconds - 188, rate: rate, at: host) : sample(1, seconds, rate: rate, at: host)
                let angle: Double = rotation.degrees(state, at: host)
                if pass == 0 && step == 0 { first = angle }
                last = angle
                if pass == 5 && step == 59 { break }
            }
        }
        let expected: Double = (first ?? 0) + 200.0 / 60
        XCTAssertEqual(PlatterMath.angularDistanceDegrees(last, expected), 0, accuracy: 1e-6)
    }

    func testNonFiniteInputGivesAnAngle() {
        var rotation = DiscRotation()
        _ = rotation.degrees(sample(1, .nan, at: 0), at: 0)
        XCTAssertTrue(rotation.degrees(sample(2, .infinity, at: 0), at: 1).isFinite)
        XCTAssertTrue(rotation.degrees(sample(3, 5, at: 0), at: .nan).isFinite)
    }
}
