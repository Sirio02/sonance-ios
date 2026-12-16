import SonanceCore
import XCTest

final class TrackSwipeClassifierTests: XCTestCase {
    func testDirection() {
        XCTAssertEqual(TrackSwipeClassifier.classify(translationX: -80, translationY: 5), .next)
        XCTAssertEqual(TrackSwipeClassifier.classify(translationX: 80, translationY: -5), .previous)
    }

    func testShortOrDiagonalDragsAreNotSwipes() {
        XCTAssertNil(TrackSwipeClassifier.classify(translationX: -50, translationY: 0))
        XCTAssertNil(TrackSwipeClassifier.classify(translationX: -80, translationY: 60))
        XCTAssertNil(TrackSwipeClassifier.classify(translationX: 0, translationY: 0))
    }

    func testFlickMayBeShorterButMustAgreeInDirection() {
        XCTAssertEqual(TrackSwipeClassifier.classify(translationX: -40, translationY: 3, velocityX: -900), .next)
        XCTAssertNil(TrackSwipeClassifier.classify(translationX: -40, translationY: 3, velocityX: 900))
        XCTAssertNil(TrackSwipeClassifier.classify(translationX: -40, translationY: 3, velocityX: -300))
        XCTAssertNil(TrackSwipeClassifier.classify(translationX: -20, translationY: 0, velocityX: -2_000))
    }

    func testNeverDuringOrRightAfterAScratch() {
        XCTAssertNil(TrackSwipeClassifier.classify(translationX: -200, translationY: 0, handOnDisc: true))
        XCTAssertNil(TrackSwipeClassifier.classify(
            translationX: -200, translationY: 0, secondsSinceHandLifted: 0.1))
        XCTAssertEqual(
            TrackSwipeClassifier.classify(translationX: -200, translationY: 0, secondsSinceHandLifted: 0.5), .next)
    }

    func testNonFiniteInputIsNotASwipe() {
        XCTAssertNil(TrackSwipeClassifier.classify(translationX: .nan, translationY: 0))
        XCTAssertNil(TrackSwipeClassifier.classify(translationX: -.infinity, translationY: 0))
        XCTAssertEqual(TrackSwipeClassifier.classify(translationX: -80, translationY: 0, velocityX: .nan), .next)
    }
}
