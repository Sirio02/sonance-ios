import SonanceCore
import XCTest

final class InterruptionResumeTests: XCTestCase {
    private func begun(_ output: InterruptionResume.Output, wasPlaying: Bool = true) -> InterruptionResume {
        var interruption = InterruptionResume()
        interruption.began(wasPlaying: wasPlaying, output: output)
        return interruption
    }

    /// Headphones before the call, the phone's own output at its end.
    private func rechecking() -> InterruptionResume {
        var interruption: InterruptionResume = begun(.external)
        XCTAssertEqual(interruption.ended(shouldResume: true, output: .builtIn), .recheck)
        XCTAssertTrue(interruption.isPending)
        XCTAssertTrue(interruption.isRechecking)
        return interruption
    }

    // MARK: At the end

    func testACallOnTheSpeakerResumes() {
        var interruption: InterruptionResume = begun(.builtIn)
        XCTAssertTrue(interruption.isPending)
        XCTAssertEqual(interruption.ended(shouldResume: true, output: .builtIn), .resume)
        XCTAssertFalse(interruption.isPending)
    }

    func testACallWithHeadphonesThatStayResumes() {
        var interruption: InterruptionResume = begun(.external)
        XCTAssertEqual(interruption.ended(shouldResume: true, output: .external), .resume)
    }

    func testHeadphonesPutOnDuringTheCallResume() {
        var interruption: InterruptionResume = begun(.builtIn)
        XCTAssertEqual(interruption.ended(shouldResume: true, output: .external), .resume)
    }

    func testAnUnknownOutputIsNoReasonToStaySilent() {
        let routes: [(InterruptionResume.Output, InterruptionResume.Output)] = [
            (.unknown, .builtIn), (.external, .unknown), (.unknown, .unknown),
        ]
        for (before, now) in routes {
            var interruption: InterruptionResume = begun(before)
            XCTAssertEqual(interruption.ended(shouldResume: true, output: now), .resume, "\(before) \(now)")
        }
    }

    func testAPauseOrAPlayOfTheUserMeanwhileWins() {
        var interruption: InterruptionResume = begun(.builtIn)
        interruption.userDecided()
        XCTAssertFalse(interruption.isPending)
        XCTAssertEqual(interruption.ended(shouldResume: true, output: .builtIn), .stay)
    }

    func testWithoutTheSystemsConsentItNeverResumes() {
        for output: InterruptionResume.Output in [.builtIn, .external, .unknown] {
            var interruption: InterruptionResume = begun(output)
            XCTAssertEqual(interruption.ended(shouldResume: false, output: output), .stay)
            XCTAssertEqual(interruption.ended(shouldResume: true, output: output), .stay, "one end for one beginning")
        }
        var left: InterruptionResume = begun(.external)
        XCTAssertEqual(left.ended(shouldResume: false, output: .builtIn), .stay)
        XCTAssertFalse(left.isRechecking)
    }

    func testAPausedRecordStaysPaused() {
        var interruption: InterruptionResume = begun(.external, wasPlaying: false)
        XCTAssertEqual(interruption.ended(shouldResume: true, output: .builtIn), .stay)
    }

    func testAnEndWithoutABeginningDoesNothing() {
        var interruption = InterruptionResume()
        XCTAssertEqual(interruption.ended(shouldResume: true, output: .builtIn), .stay)
        XCTAssertEqual(interruption.recheck(output: .external, elapsed: .zero), .stay)
    }

    // MARK: The recheck

    func testHeadphonesThatComeBackAtTheThirdLookResume() {
        var interruption: InterruptionResume = rechecking()
        XCTAssertEqual(interruption.recheck(output: .builtIn, elapsed: .milliseconds(250)), .recheck)
        XCTAssertEqual(interruption.recheck(output: .unknown, elapsed: .milliseconds(500)), .recheck, "unknown: not yet")
        XCTAssertEqual(interruption.recheck(output: .external, elapsed: .milliseconds(750)), .resume)
        XCTAssertFalse(interruption.isPending)
        XCTAssertEqual(interruption.recheck(output: .external, elapsed: .milliseconds(1_000)), .stay, "only once")
    }

    func testHeadphonesThatCameOffDuringTheCallStaySilent() {
        for output: InterruptionResume.Output in [.builtIn, .unknown] {
            var interruption: InterruptionResume = rechecking()
            var looks: Int = 0
            var answer: InterruptionResume.Answer = .recheck
            while answer == .recheck && looks < 100 {
                looks += 1
                answer = interruption.recheck(output: output, elapsed: InterruptionResume.recheckInterval * looks)
            }
            XCTAssertEqual(answer, .stay)
            XCTAssertEqual(looks, 8)
            XCTAssertFalse(interruption.isPending)
            XCTAssertEqual(interruption.recheck(output: .external, elapsed: .seconds(2)), .stay, "put on again: too late")
        }
    }

    /// A timer is never on time; an app that was suspended wakes up much later.
    func testTheLastLookMayBeABitLateButNotMinutes() {
        var late: InterruptionResume = rechecking()
        XCTAssertEqual(late.recheck(output: .external, elapsed: .milliseconds(2_300)), .resume)
        var suspended: InterruptionResume = rechecking()
        XCTAssertEqual(suspended.recheck(output: .external, elapsed: .seconds(600)), .stay)
        XCTAssertFalse(suspended.isPending)
    }

    func testTheUserDuringTheRecheckWins() {
        var interruption: InterruptionResume = rechecking()
        interruption.userDecided()
        XCTAssertFalse(interruption.isRechecking)
        XCTAssertEqual(interruption.recheck(output: .external, elapsed: .milliseconds(250)), .stay)
    }

    /// Siri or an alarm right after the call, while the output is still being looked at: the music was playing before the
    /// call, in the headphones, and that is what the second end is judged by.
    func testANewInterruptionDuringTheRecheckKeepsWhatTheFirstOneRemembered() {
        var interruption: InterruptionResume = rechecking()
        interruption.began(wasPlaying: false, output: .builtIn)  // paused by the first one, the phone's route by now
        XCTAssertFalse(interruption.isRechecking)
        XCTAssertTrue(interruption.isPending, "the music was playing before the first interruption")
        XCTAssertEqual(interruption.recheck(output: .external, elapsed: .milliseconds(250)), .stay, "the old look is over")
        XCTAssertEqual(interruption.ended(shouldResume: true, output: .external), .resume, "the headphones are back")

        interruption = rechecking()
        interruption.began(wasPlaying: false, output: .builtIn)
        XCTAssertEqual(interruption.ended(shouldResume: true, output: .builtIn), .recheck, "headphones before: looked at again")
        XCTAssertEqual(interruption.recheck(output: .builtIn, elapsed: .seconds(2)), .stay, "never aloud on the phone")

        interruption = rechecking()
        interruption.began(wasPlaying: false, output: .builtIn)
        XCTAssertEqual(interruption.ended(shouldResume: false, output: .external), .stay, "without the system's consent")

        interruption = rechecking()
        interruption.began(wasPlaying: false, output: .builtIn)
        interruption.userDecided()
        XCTAssertEqual(interruption.ended(shouldResume: true, output: .external), .stay, "the user paused meanwhile")
    }
}
