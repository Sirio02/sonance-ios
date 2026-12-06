import UIKit
import XCTest
@testable import Sonance

/// The Diagnostics report is shared in chats and pasted into the PUBLIC repo's reports: it must carry
/// counts and sanitized values only (SPEC 12, review checklist item 5).
@MainActor
final class DiagnosticsReportTests: XCTestCase {
    private func makeReport() -> String {
        DiagnosticsReport.make(player: SpikePlayer(), vinyl: VinylLab())
    }

    func testReportCarriesNoPathsOrDeviceIdentifiers() {
        let report = makeReport()
        XCTAssertFalse(report.isEmpty)
        var forbidden = [
            "/Users/", "/var/mobile", "/private/var", "CoreSimulator", "file://",
            NSHomeDirectory(), Bundle.main.bundlePath,
        ]
        if let vendor = UIDevice.current.identifierForVendor?.uuidString { forbidden.append(vendor) }
        for needle in forbidden {
            XCTAssertFalse(report.contains(needle), "the report contains a path or identifier (\(needle.count) chars)")
        }
    }

    func testReportCarriesNoEmailAddress() throws {
        let email = try NSRegularExpression(pattern: "[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)*\\.[A-Za-z]{2,}")
        let report = makeReport()
        let range = NSRange(report.startIndex..., in: report)
        XCTAssertEqual(email.numberOfMatches(in: report, range: range), 0)
    }

    func testReportStatesTheBuild() throws {
        let build = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        XCTAssertTrue(makeReport().contains("(\(build))"))
    }
}
