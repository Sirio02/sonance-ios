import XCTest
@testable import SonanceCore

final class GrooveShapeTests: XCTestCase {
    /// A minute at one level, then a minute much louder.
    private func quietThenLoud() throws -> GrooveShape {
        let rms: [Float] = [Float](repeating: 0.02, count: 600) + [Float](repeating: 0.4, count: 600)
        return try XCTUnwrap(GrooveShape(rms: rms, seconds: 120))
    }

    func testTheOutsideIsTheStartAndTheInsideTheEnd() throws {
        let shape: GrooveShape = try quietThenLoud()
        for angle: Double in stride(from: -3.1, through: 3.1, by: 0.31) {
            XCTAssertLessThan(try XCTUnwrap(shape.level(radius: 0.90, angle: angle)), 0.1)
            XCTAssertGreaterThan(try XCTUnwrap(shape.level(radius: 0.45, angle: angle)), 0.9)
        }
        XCTAssertNil(shape.level(radius: 0.97, angle: 0), "the rim")
        XCTAssertNil(shape.level(radius: 0.35, angle: 0), "the label")
    }

    func testTheNeedleGoesFromTheRimToTheLabel() {
        XCTAssertEqual(GrooveShape.radius(at: 0), GrooveShape.outerRadius)
        XCTAssertEqual(GrooveShape.radius(at: 1), GrooveShape.innerRadius, accuracy: 1e-12)
        XCTAssertEqual(GrooveShape.radius(at: 7), GrooveShape.innerRadius, accuracy: 1e-12)
        XCTAssertEqual(GrooveShape.radius(at: .nan), GrooveShape.outerRadius)
        XCTAssertLessThan(GrooveShape.radius(at: 0.6), GrooveShape.radius(at: 0.5))
    }

    /// One turn further in is one turn later; the same turn a little counterclockwise is a little later.
    func testTheSpiralWindsAgainstTheRotation() throws {
        let ramp: [UInt8] = (0..<256).map { (value: Int) -> UInt8 in UInt8(value) }
        let shape: GrooveShape = try XCTUnwrap(GrooveShape(levels: ramp, seconds: 180))
        XCTAssertEqual(shape.turns, 100)
        let pitch: Double = (GrooveShape.outerRadius - GrooveShape.innerRadius) / shape.turns
        // Turn 50, a quarter of a turn on: at that point of the spiral exactly.
        func onGroove(_ along: Double) throws -> Double {
            try XCTUnwrap(shape.level(
                radius: GrooveShape.outerRadius - pitch * along, angle: -2 * Double.pi * (along - along.rounded(.down))))
        }
        XCTAssertEqual(try onGroove(50), 0.5, accuracy: 0.003)
        XCTAssertGreaterThan(try onGroove(50.25), try onGroove(50))
        XCTAssertEqual(try onGroove(51.25) - (try onGroove(50.25)), 0.01, accuracy: 0.001)
    }

    func testAFlatTrackIsNotBlownUpAndSilenceHasNoGroove() throws {
        let flat: [Float] = (0..<900).map { (index: Int) -> Float in index % 2 == 0 ? 0.30 : 0.33 }
        let shape: GrooveShape = try XCTUnwrap(GrooveShape(rms: flat, seconds: 90))
        XCTAssertGreaterThan(try XCTUnwrap(shape.levels.min()), 200)
        XCTAssertNil(GrooveShape(rms: [Float](repeating: 0, count: 900), seconds: 90))
        XCTAssertNil(GrooveShape(rms: [], seconds: 90))
        XCTAssertNil(GrooveShape(levels: [1], seconds: 0))
        XCTAssertNotNil(GrooveShape(rms: [.nan, 0.2], seconds: 1))
    }

    func testTheTurnsStayDrawable() throws {
        XCTAssertEqual(try XCTUnwrap(GrooveShape(levels: [9], seconds: 5)).turns, 40)
        XCTAssertEqual(try XCTUnwrap(GrooveShape(levels: [9], seconds: 7_200)).turns, 140)
        XCTAssertEqual(try XCTUnwrap(GrooveShape(levels: [9], seconds: 7_200).flatMap { $0.level(radius: 0.6, angle: 1) }), 9.0 / 255)
    }

    /// A hand's circle: not quite round, under 2 % off, and open by 1 % of its length.
    func testTheCircleOnNowIsNearlyRound() {
        let circle: [HandPoint] = GrooveShape.nowCircle(radius: 100)
        let radii: [Double] = circle.map { (p: HandPoint) -> Double in (p.x * p.x + p.y * p.y).squareRoot() }
        XCTAssertGreaterThan(radii.min() ?? 0, 98)
        XCTAssertLessThan(radii.max() ?? 200, 102)
        XCTAssertGreaterThan((radii.max() ?? 0) - (radii.min() ?? 0), 0.5)
        XCTAssertEqual(GrooveShape.nowLength, 0.99)
    }

    /// ADR 0064: the disc of a cut track shows what is left of it.
    func testThePartOfACutTrack() throws {
        let whole: GrooveShape = try XCTUnwrap(GrooveShape(levels: (0..<200).map { (i: Int) -> UInt8 in UInt8(i) }, seconds: 200))
        let part: GrooveShape = whole.part(TrackTrim(startMs: 50_000, endMs: 150_000), fileMs: 200_000)
        XCTAssertEqual(part.levels, Array(50..<150))
        XCTAssertEqual(part.turns, 100 / 1.8, accuracy: 1e-9)
        XCTAssertEqual(whole.part(TrackTrim(startMs: 199_990, endMs: nil), fileMs: 200_000).levels, [199])
        XCTAssertEqual(whole.part(.whole, fileMs: 200_000), whole)
        XCTAssertEqual(whole.part(TrackTrim(startMs: 300_000, endMs: nil), fileMs: 200_000), whole)
        XCTAssertEqual(whole.part(TrackTrim(startMs: 5, endMs: nil), fileMs: 0), whole)
    }
}
