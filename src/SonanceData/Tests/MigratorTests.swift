import Foundation
import XCTest
import SonanceData

final class MigratorTests: XCTestCase {
    private func tableCount(_ db: SQLiteConnection, named name: String) throws -> Int64 {
        let statement: SQLiteStatement = try db.prepare(
            "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = ?"
        )
        try statement.bindText(name, at: 1)
        XCTAssertTrue(try statement.step())
        return statement.columnInt64(at: 0)
    }

    private func threeSteps() -> [Migration] {
        return [
            Migration(version: 1, name: "create a", sql: "CREATE TABLE a(id INTEGER PRIMARY KEY, x TEXT)"),
            Migration(version: 2, name: "create b", sql: "CREATE TABLE b(id INTEGER PRIMARY KEY); CREATE INDEX b_id ON b(id)"),
            Migration(version: 3, name: "extend a", sql: "ALTER TABLE a ADD COLUMN y INTEGER"),
        ]
    }

    func testMigratesFromZeroToLatest() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        let migrator: Migrator = try Migrator(threeSteps())
        XCTAssertEqual(migrator.latestVersion, 3)
        let result: MigrationResult = try migrator.migrate(db)
        XCTAssertEqual(result, MigrationResult(from: 0, to: 3))
        XCTAssertTrue(result.didMigrate)
        XCTAssertEqual(try db.readUserVersion(), 3)
        XCTAssertEqual(try tableCount(db, named: "a"), 1)
        XCTAssertEqual(try tableCount(db, named: "b"), 1)
        try db.execute("INSERT INTO a(x, y) VALUES ('ok', 1)") // column added by step 3
    }

    func testRerunIsANoOp() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        let migrator: Migrator = try Migrator(threeSteps())
        try migrator.migrate(db)
        try db.execute("INSERT INTO a(x, y) VALUES ('keep', 1)")
        let again: MigrationResult = try migrator.migrate(db)
        XCTAssertEqual(again, MigrationResult(from: 3, to: 3))
        XCTAssertFalse(again.didMigrate)
        XCTAssertEqual(try db.readUserVersion(), 3)
        let count: SQLiteStatement = try db.prepare("SELECT count(*) FROM a")
        XCTAssertTrue(try count.step())
        XCTAssertEqual(count.columnInt64(at: 0), 1)
    }

    func testOnlyPendingMigrationsRun() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try Migrator(Array(threeSteps().prefix(1))).migrate(db)
        XCTAssertEqual(try db.readUserVersion(), 1)
        let result: MigrationResult = try Migrator(threeSteps()).migrate(db)
        XCTAssertEqual(result, MigrationResult(from: 1, to: 3))
    }

    func testFailingMiddleMigrationLeavesThePreviousStep() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        let broken: [Migration] = [
            Migration(version: 1, name: "create a", sql: "CREATE TABLE a(id INTEGER PRIMARY KEY)"),
            // The first statement succeeds, the second fails: the whole step must roll back.
            Migration(version: 2, name: "half done", sql: "CREATE TABLE b(id INTEGER); INSERT INTO nowhere VALUES (1)"),
            Migration(version: 3, name: "never runs", sql: "CREATE TABLE c(id INTEGER)"),
        ]
        let migrator: Migrator = try Migrator(broken)
        XCTAssertThrowsError(try migrator.migrate(db)) { (error: Error) in
            guard let failure = error as? MigrationError else {
                XCTFail("expected MigrationError, got \(error)")
                return
            }
            guard case .failed(let version, let name, let message) = failure else {
                XCTFail("expected .failed, got \(failure)")
                return
            }
            XCTAssertEqual(version, 2)
            XCTAssertEqual(name, "half done")
            XCTAssertFalse(message.isEmpty)
        }
        XCTAssertEqual(try db.readUserVersion(), 1)
        XCTAssertEqual(try tableCount(db, named: "a"), 1)
        XCTAssertEqual(try tableCount(db, named: "b"), 0)
        XCTAssertEqual(try tableCount(db, named: "c"), 0)
        XCTAssertFalse(db.isInTransaction)

        // A corrected list (same step 1, fixed step 2) resumes from version 1.
        var fixed: [Migration] = threeSteps()
        fixed[0] = broken[0]
        let result: MigrationResult = try Migrator(fixed).migrate(db)
        XCTAssertEqual(result, MigrationResult(from: 1, to: 3))
    }

    func testBodyMigrationRunsAndAFailingBodyRollsBack() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        let good: Migration = Migration(version: 1, name: "seed", body: { (connection: SQLiteConnection) throws -> Void in
            try connection.execute("CREATE TABLE s(x INTEGER)")
            let insert: SQLiteStatement = try connection.prepare("INSERT INTO s VALUES (?)")
            try insert.bindInt64(11, at: 1)
            _ = try insert.step()
        })
        let bad: Migration = Migration(version: 2, name: "throws", body: { (connection: SQLiteConnection) throws -> Void in
            try connection.execute("CREATE TABLE t(x INTEGER)")
            throw TestFailure()
        })
        XCTAssertThrowsError(try Migrator([good, bad]).migrate(db)) { (error: Error) in
            XCTAssertEqual(
                error as? MigrationError,
                MigrationError.failed(version: 2, name: "throws", message: "migration body failed")
            )
        }
        XCTAssertEqual(try db.readUserVersion(), 1)
        XCTAssertEqual(try tableCount(db, named: "s"), 1)
        XCTAssertEqual(try tableCount(db, named: "t"), 0)
        XCTAssertEqual(try scalarInt(db, "SELECT x FROM s"), 11)
    }

    func testNonContiguousOrInvalidListsAreRejected() {
        func make(_ versions: [Int]) -> [Migration] {
            return versions.map { (v: Int) -> Migration in Migration(version: v, name: "m\(v)", sql: "SELECT 1") }
        }
        let invalid: [[Int]] = [[1, 3], [2], [0, 1], [1, 1], [2, 1], [1, 2, 4], [-1]]
        for versions in invalid {
            XCTAssertThrowsError(try Migrator(make(versions)), "versions \(versions)") { (error: Error) in
                guard let failure = error as? MigrationError, case .invalidMigrationList = failure else {
                    XCTFail("expected invalidMigrationList for \(versions), got \(error)")
                    return
                }
            }
        }
        XCTAssertNoThrow(try Migrator(make([])))
        XCTAssertNoThrow(try Migrator(make([1, 2, 3])))
    }

    func testEmptyMigratorLeavesAFreshDatabaseAtZero() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        let result: MigrationResult = try Migrator([]).migrate(db)
        XCTAssertEqual(result, MigrationResult(from: 0, to: 0))
    }

    func testNewerDatabaseIsRefusedAndLeftUntouched() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.execute("CREATE TABLE precious(x INTEGER); INSERT INTO precious VALUES (1)")
        try db.setUserVersion(5)
        let migrator: Migrator = try Migrator(threeSteps())
        XCTAssertThrowsError(try migrator.migrate(db)) { (error: Error) in
            XCTAssertEqual(error as? MigrationError, MigrationError.databaseIsNewer(found: 5, supported: 3))
        }
        XCTAssertEqual(try db.readUserVersion(), 5)
        XCTAssertEqual(try tableCount(db, named: "precious"), 1)
        XCTAssertEqual(try tableCount(db, named: "a"), 0)
    }

    func testNegativeUserVersionIsRejected() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.execute("PRAGMA user_version = -2")
        XCTAssertThrowsError(try Migrator(threeSteps()).migrate(db)) { (error: Error) in
            XCTAssertEqual(error as? MigrationError, MigrationError.invalidUserVersion(-2))
        }
    }

    func testMigrationsPersistOnAFileDatabase() throws {
        let directory: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonancedata-mig-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path: String = directory.appendingPathComponent("lib.db").path
        do {
            let db: SQLiteConnection = try SQLiteConnection(path: path)
            try db.configureForLibrary()
            try Migrator(threeSteps()).migrate(db)
        }
        let reopened: SQLiteConnection = try SQLiteConnection(path: path)
        try reopened.configureForLibrary()
        XCTAssertEqual(try reopened.readUserVersion(), 3)
        XCTAssertEqual(try Migrator(threeSteps()).migrate(reopened), MigrationResult(from: 3, to: 3))
    }
}

final class DatabaseEngineInfoTests: XCTestCase {
    func testProbeReportsVersionAndFTS5() {
        let info: DatabaseEngineInfo = DatabaseEngineInfo.probe()
        XCTAssertTrue(info.sqliteVersion.hasPrefix("3."), info.sqliteVersion)
        XCTAssertTrue(info.fts5Available)
        XCTAssertEqual(info.summary, "SQLite \(info.sqliteVersion) \u{00B7} FTS5 s\u{00EC}")
        XCTAssertEqual(info, DatabaseEngineInfo.probe())
    }

    func testSummaryWhenFTS5IsMissing() {
        let info: DatabaseEngineInfo = DatabaseEngineInfo(sqliteVersion: "3.45.1", fts5Available: false)
        XCTAssertEqual(info.summary, "SQLite 3.45.1 \u{00B7} FTS5 NO")
    }
}
