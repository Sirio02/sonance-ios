import XCTest
@testable import SonanceCore

/// The locked groove (I-04): one turn every 1.8 s, no jump of the disc at either end, and when it may turn.
final class RunOutGrooveTests: XCTestCase {
    private typealias Situation = LockedGrooveRules.Situation

    /// Shortest distance between two angles.
    private func gap(_ a: Double, _ b: Double) -> Double { abs(CoreMath.wrapPi(a - b)) }

    func testOneTurnEveryTurnSeconds() throws {
        XCTAssertEqual(LockedGrooveRules.turnSeconds(rate: 1), 1.8, accuracy: 1e-9)
        XCTAssertEqual(LockedGrooveRules.turnSeconds(rate: 0.5), 3.6, accuracy: 1e-9)
        for rate: Double in [0.5, 1, 2] {
            var spin = RunOutSpin()
            spin.begin(angle: 0.7, at: 100, rate: rate)
            let turn: Double = LockedGrooveRules.turnSeconds(rate: rate)
            XCTAssertEqual(gap(try XCTUnwrap(spin.angle(at: 100)), 0.7), 0, accuracy: 1e-9)
            XCTAssertEqual(gap(try XCTUnwrap(spin.angle(at: 100 + turn)), 0.7), 0, accuracy: 1e-6)
            XCTAssertEqual(gap(try XCTUnwrap(spin.angle(at: 100 + turn / 4)), 0.7 + Double.pi / 2), 0, accuracy: 1e-6)
        }
    }

    func testTheHandOverHasNoJumpAndKeepsTheOffset() throws {
        var spin = RunOutSpin()
        XCTAssertEqual(spin.offset(at: 5), 0)
        spin.begin(angle: 1, at: 10, rate: 1)
        let shown: Double = try XCTUnwrap(spin.angle(at: 17.3))
        spin.end(at: 17.3, audio: 2.5, coast: 0)
        XCTAssertFalse(spin.isTurning)
        XCTAssertNil(spin.angle(at: 17.3))
        XCTAssertEqual(gap(2.5 + spin.offset(at: 17.3), shown), 0, accuracy: 1e-9)
        XCTAssertEqual(spin.offset(at: 40), spin.offset(at: 17.3), "the hand stops it dead")
    }

    /// A run down starts at the speed the disc had, only slows down, and comes to rest.
    func testCoastingIsSmoothAndEnds() throws {
        var spin = RunOutSpin()
        spin.begin(angle: 0, at: 0, rate: 1)
        let shown: Double = try XCTUnwrap(spin.angle(at: 3))
        spin.end(at: 3, audio: 0, coast: 0.35)
        XCTAssertEqual(gap(spin.offset(at: 3), shown), 0, accuracy: 1e-9)
        let speed: Double = 200 * Double.pi / 180
        var previous: Double = shown
        var lastStep: Double = speed / 60 + 1e-9
        for frame: Int in 1...240 {
            let angle: Double = spin.offset(at: 3 + Double(frame) / 60)
            let step: Double = CoreMath.wrapPi(angle - previous)
            XCTAssertGreaterThanOrEqual(step, -1e-9)
            XCTAssertLessThanOrEqual(step, lastStep + 1e-9)
            previous = angle
            lastStep = step
        }
        XCTAssertEqual(lastStep, 0, accuracy: 1e-4)
    }

    func testAHandHaltsTheCoasting() {
        var spin = RunOutSpin()
        spin.begin(angle: 0, at: 0, rate: 1)
        spin.end(at: 1, audio: 0, coast: 1)
        let held: Double = spin.offset(at: 1.2)
        spin.halt(at: 1.2)
        XCTAssertEqual(spin.offset(at: 1.2), held, accuracy: 1e-9)
        XCTAssertEqual(spin.offset(at: 9), held, accuracy: 1e-9)
    }

    func testEndingWithoutTurningChangesNothing() {
        var spin = RunOutSpin()
        spin.end(at: 1, audio: 2, coast: 1)
        XCTAssertEqual(spin, RunOutSpin())
    }

    func testWhenItMayTurn() {
        XCTAssertEqual(LockedGrooveRules.mode(Situation()), .sounding)
        XCTAssertEqual(LockedGrooveRules.mode(Situation(voiceOver: true)), .silent)
        let never: [Situation] = [
            Situation(isOn: false), Situation(inFront: false), Situation(isPlaying: true),
            Situation(isSelfTesting: true), Situation(reduceMotion: true), Situation(otherAudio: true),
            Situation(handOnDisc: true), Situation(reduceMotion: true, voiceOver: true),
        ]
        for situation: Situation in never { XCTAssertNil(LockedGrooveRules.mode(situation), "\(situation)") }
    }

    func testItEndsAfterAMinute() {
        XCTAssertFalse(LockedGrooveRules.isTimeUp(started: 100, now: 159.9))
        XCTAssertTrue(LockedGrooveRules.isTimeUp(started: 100, now: 160))
        XCTAssertEqual(LockedGrooveRules.Ending.hand.coast, 0)
        XCTAssertEqual(LockedGrooveRules.Ending.cutOff.fade, 0)
        for ending: LockedGrooveRules.Ending in [.hand, .player] { XCTAssertLessThan(ending.fade, 0.05) }
    }

    func testTheSpeedOfTheRecordIsKeptWhenItMakesSense() {
        XCTAssertEqual(LockedGrooveRules.rate(platter: 1.25), 1.25)
        for odd: Double in [0, -1, 7, .nan, .infinity] { XCTAssertEqual(LockedGrooveRules.rate(platter: odd), 1) }
    }
}
