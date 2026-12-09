import SonanceCore
import XCTest

final class DurationSecondsTests: XCTestCase {
    func testTotalSecondsAddsSecondsAndAttoseconds() {
        XCTAssertEqual(Duration.seconds(3).totalSeconds, 3, accuracy: 1e-12)
        XCTAssertEqual(Duration.milliseconds(250).totalSeconds, 0.25, accuracy: 1e-12)
        XCTAssertEqual(Duration.seconds(-2).totalSeconds, -2, accuracy: 1e-12)
        XCTAssertEqual(Duration.zero.totalSeconds, 0, accuracy: 0)
    }
}
