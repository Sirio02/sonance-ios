import Foundation
import SonanceData
import XCTest

/// The iOS system SQLite must give what ADR 0029 relies on: FTS5 and WAL in Application Support.
/// The Simulator links the same SQLite as iOS; the device value comes from the Diagnostics report.
final class DatabaseEngineTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        let support: URL = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        directory = support.appending(path: "db-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    func testProbeReportsFTS5() {
        let info: DatabaseEngineInfo = DatabaseEngineInfo.probe()
        XCTAssertTrue(info.fts5Available, "iOS SQLite without FTS5: ADR 0029 search needs a fallback")
        XCTAssertNotEqual(info.sqliteVersion, "?")
        XCTAssertTrue(info.summary.hasPrefix("SQLite "))
    }

    func testFileDatabaseInApplicationSupportRunsInWAL() throws {
        let path: String = directory.appending(path: "probe.sqlite").path(percentEncoded: false)
        let connection: SQLiteConnection = try SQLiteConnection(path: path)
        try connection.configureForLibrary()
        let statement: SQLiteStatement = try connection.prepare("PRAGMA journal_mode")
        XCTAssertTrue(try statement.step())
        XCTAssertEqual(statement.columnText(at: 0)?.lowercased(), "wal")
    }
}
