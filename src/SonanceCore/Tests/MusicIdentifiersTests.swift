import SonanceCore
import XCTest

final class MusicIdentifiersTests: XCTestCase {
    func testMBIDIsAUUIDInLowerCase() {
        XCTAssertEqual(MusicIdentifiers.mbid("0F1E2D3C-4B5A-4968-8776-A5B4C3D2E1F0"), "0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1f0")
        XCTAssertEqual(MusicIdentifiers.mbid("  0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1f0 "), "0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1f0")
        XCTAssertEqual(
            MusicIdentifiers.mbid("not-an-id; 0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1f0"),
            "0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1f0", "the first valid value of a multi-value tag")
    }

    func testMBIDRejectsAnythingElse() {
        XCTAssertNil(MusicIdentifiers.mbid(nil))
        XCTAssertNil(MusicIdentifiers.mbid(""))
        XCTAssertNil(MusicIdentifiers.mbid("0f1e2d3c4b5a49688776a5b4c3d2e1f0"), "no dashes")
        XCTAssertNil(MusicIdentifiers.mbid("0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1fg"), "not hex")
        XCTAssertNil(MusicIdentifiers.mbid("0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1f"), "too short")
        XCTAssertNil(MusicIdentifiers.mbid("0f1e2d3c_4b5a-4968-8776-a5b4c3d2e1f0"), "wrong separator")
    }

    func testISRCWithoutSeparatorsInUpperCase() {
        XCTAssertEqual(MusicIdentifiers.isrc("zz-x0k-26-00001"), "ZZX0K2600001")
        XCTAssertEqual(MusicIdentifiers.isrc("ZZ X0K 26 00001"), "ZZX0K2600001")
        XCTAssertEqual(MusicIdentifiers.isrc("bad; ZZX0K2600002"), "ZZX0K2600002")
    }

    func testISRCRejectsAnythingElse() {
        XCTAssertNil(MusicIdentifiers.isrc(nil))
        XCTAssertNil(MusicIdentifiers.isrc("ZZX0K260001"), "11 characters")
        XCTAssertNil(MusicIdentifiers.isrc("1ZX0K2600001"), "country code must be letters")
        XCTAssertNil(MusicIdentifiers.isrc("ZZX0K26A0001"), "designation must be digits")
        XCTAssertNil(MusicIdentifiers.isrc("ZZ\u{00C9}0K2600001"), "registrant must be ASCII letters or digits")
    }
}
