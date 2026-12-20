import SonanceCore
import XCTest

final class IOBufferPolicyTests: XCTestCase {
    func testTheShortBufferIsForTheForegroundOnly() {
        XCTAssertEqual(IOBufferPolicy.preferredSeconds(foreground: 0.0025, inBackground: false), 0.0025)
        XCTAssertNil(IOBufferPolicy.preferredSeconds(foreground: 0.0025, inBackground: true))
    }

    func testTheSystemChoiceStaysTheSystemDefault() {
        XCTAssertNil(IOBufferPolicy.preferredSeconds(foreground: nil, inBackground: false))
        XCTAssertNil(IOBufferPolicy.preferredSeconds(foreground: nil, inBackground: true))
    }
}
