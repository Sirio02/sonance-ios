import SonanceCore
import XCTest

final class RecognitionStateTests: XCTestCase {
    private func allStates() -> [RecognitionState] {
        var states: [RecognitionState] = [
            .pending,
            .tagged,
            .autoAccepted(score: 0.93, source: "musicbrainz"),
            .toVerify(score: 0.61, source: "itunes"),
            .userConfirmed,
        ]
        for reason: InboxReason in InboxReason.allCases {
            states.append(.inbox(reason: reason))
        }
        return states
    }

    func testEveryCaseRoundTripsThroughTheRow() {
        for state: RecognitionState in allStates() {
            let row: RecognitionRow = state.row
            XCTAssertEqual(RecognitionState(row: row), state, "row \(row)")
            XCTAssertEqual(
                RecognitionState(state: row.state, score: row.score, source: row.source, reason: row.reason),
                state
            )
            XCTAssertEqual(row.state, state.kind.rawValue)
        }
    }

    func testRowShape() {
        XCTAssertEqual(RecognitionState.pending.row, RecognitionRow(state: "pending"))
        XCTAssertEqual(
            RecognitionState.autoAccepted(score: 0.9, source: "mb").row,
            RecognitionRow(state: "auto_accepted", score: 0.9, source: "mb")
        )
        XCTAssertEqual(
            RecognitionState.inbox(reason: .noMatch).row,
            RecognitionRow(state: "inbox", reason: "noMatch")
        )
    }

    func testScoreAndSourceSurviveExactly() {
        let state: RecognitionState = .toVerify(score: 0.5000000001, source: "a b;c")
        XCTAssertEqual(RecognitionState(row: state.row), state)
    }

    func testJunkDecodesToNil() {
        XCTAssertNil(RecognitionState(state: "", score: nil, source: nil, reason: nil))
        XCTAssertNil(RecognitionState(state: "PENDING", score: nil, source: nil, reason: nil))
        XCTAssertNil(RecognitionState(state: "future_state", score: 0.9, source: "x", reason: nil))
        XCTAssertNil(RecognitionState(state: "auto_accepted", score: nil, source: "x", reason: nil))
        XCTAssertNil(RecognitionState(state: "auto_accepted", score: 0.9, source: nil, reason: nil))
        XCTAssertNil(RecognitionState(state: "to_verify", score: Double.nan, source: "x", reason: nil))
        XCTAssertNil(RecognitionState(state: "to_verify", score: Double.infinity, source: "x", reason: nil))
        XCTAssertNil(RecognitionState(state: "inbox", score: nil, source: nil, reason: nil))
        XCTAssertNil(RecognitionState(state: "inbox", score: nil, source: nil, reason: "future_reason"))
    }

    func testNonFiniteScoreIsStoredAsZero() {
        let state: RecognitionState = .autoAccepted(score: Double.nan, source: "x")
        XCTAssertEqual(state.row.score, 0)
        XCTAssertEqual(RecognitionState(row: state.row), .autoAccepted(score: 0, source: "x"))
    }

    func testKindRawValuesAreUnique() {
        let raws: Set<String> = Set(RecognitionKind.allCases.map { $0.rawValue })
        XCTAssertEqual(raws.count, RecognitionKind.allCases.count)
    }
}
