import SonanceCore
import XCTest

final class UnitTextTests: XCTestCase {
    func testASpaceThatTouchesADigitDoesNotBreak() {
        XCTAssertEqual(UnitText.glued("34 brani diversi"), "34\u{00A0}brani diversi")
        XCTAssertEqual(UnitText.glued("1 h 36 min"), "1\u{00A0}h\u{00A0}36\u{00A0}min")
        XCTAssertEqual(UnitText.glued("Disco dell'anno 2026"), "Disco dell'anno\u{00A0}2026")
    }

    func testTheRestIsUntouched() {
        XCTAssertEqual(UnitText.glued(""), "")
        XCTAssertEqual(UnitText.glued(" "), " ")
        XCTAssertEqual(UnitText.glued("Nessun ascolto · mai"), "Nessun ascolto · mai")
        XCTAssertEqual(UnitText.glued(UnitText.glued("12 ore")), UnitText.glued("12 ore"))
    }
}
