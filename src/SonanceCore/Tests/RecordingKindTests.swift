import XCTest
import SonanceCore

/// Every title is invented.
final class RecordingKindTests: XCTestCase {
    func testOnlyTheVersionBracketsGo() {
        for (title, expected): (String, String) in [
            ("Faro (Parte 2) (Live)", "Faro (Parte 2)"), ("(Non spegnere) Il faro [Orsa Remix]", "(Non spegnere) Il faro"),
            ("Faro (Remastered 2011)", "Faro"), ("Faro (dal vivo) bis", "Faro bis"), ("Faro (Parte 1)", "Faro (Parte 1)"),
            ("(Live)", "(Live)"), ("Faro (Live", "Faro (Live"), ("Faro", "Faro"), ("", ""),
        ] {
            XCTAssertEqual(RecordingKind.withoutVersions(title), expected)
        }
    }

    func testTheTitleProperIsNotAVersion() {
        XCTAssertEqual(RecordingKind.kinds("Live Faro (Live)", beside: ["live", "faro"]), ["live"])
        XCTAssertEqual(RecordingKind.kinds("Live Faro", beside: ["live", "faro"]), [])
        XCTAssertEqual(RecordingKind.kinds("Faro (dal vivo)", beside: ["faro"]), ["live"])
        XCTAssertEqual(RecordingKind.kinds("Faro Unplugged", beside: ["faro"]), ["live"])
    }
}
