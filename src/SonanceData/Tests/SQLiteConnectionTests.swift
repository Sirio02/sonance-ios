import Foundation
import XCTest
import SonanceData

struct TestFailure: Error {}

/// Reads the first column of the first row as Int64 (test helper).
func scalarInt(_ db: SQLiteConnection, _ sql: String) throws -> Int64 {
    let statement: SQLiteStatement = try db.prepare(sql)
    XCTAssertTrue(try statement.step())
    return statement.columnInt64(at: 0)
}

/// Reads the first column of the first row as text (test helper).
func scalarText(_ db: SQLiteConnection, _ sql: String) throws -> String? {
    let statement: SQLiteStatement = try db.prepare(sql)
    XCTAssertTrue(try statement.step())
    return statement.columnText(at: 0)
}

final class SQLiteConnectionTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sonancedata-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func filePath(_ name: String) -> String {
        return directory.appendingPathComponent(name).path
    }

    // MARK: - Open / close

    func testInMemoryOpens() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        XCTAssertTrue(db.isInMemory)
        try db.execute("CREATE TABLE t(x INTEGER)")
        try db.execute("INSERT INTO t VALUES (1), (2)")
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM t"), 2)
    }

    func testFileDatabasePersistsAcrossReopen() throws {
        let path: String = filePath("a.db")
        do {
            let db: SQLiteConnection = try SQLiteConnection(path: path)
            XCTAssertFalse(db.isInMemory)
            try db.execute("CREATE TABLE t(x TEXT)")
            try db.execute("INSERT INTO t VALUES ('uno')")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        let again: SQLiteConnection = try SQLiteConnection(path: path)
        XCTAssertEqual(try scalarText(again, "SELECT x FROM t"), "uno")
    }

    func testOpeningInAMissingDirectoryThrowsSQLiteError() {
        let path: String = directory.appendingPathComponent("missing/none.db").path
        XCTAssertThrowsError(try SQLiteConnection(path: path)) { (error: Error) in
            guard let sqlite = error as? SQLiteError else {
                XCTFail("expected SQLiteError, got \(error)")
                return
            }
            XCTAssertEqual(sqlite.code, 14) // SQLITE_CANTOPEN
        }
    }

    func testStatementKeepsConnectionAlive() throws {
        var statement: SQLiteStatement? = nil
        do {
            let db: SQLiteConnection = try SQLiteConnection.openInMemory()
            try db.execute("CREATE TABLE t(x INTEGER)")
            statement = try db.prepare("SELECT count(*) FROM t")
        }
        XCTAssertNotNil(statement)
        XCTAssertTrue(try statement?.step() ?? false)
        XCTAssertEqual(statement?.columnInt64(at: 0), 0)
    }

    // MARK: - Round trips

    private func makeValuesTable(_ db: SQLiteConnection) throws {
        try db.execute("CREATE TABLE v(id INTEGER PRIMARY KEY, i INTEGER, d REAL, s TEXT, b BLOB)")
    }

    func testIntegerAndDoubleRoundTrip() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try makeValuesTable(db)
        let insert: SQLiteStatement = try db.prepare("INSERT INTO v(i, d) VALUES (?, ?)")
        XCTAssertEqual(insert.parameterCount, 2)
        try insert.bindInt64(Int64.min, at: 1)
        try insert.bindDouble(-2.5e-8, at: 2)
        XCTAssertFalse(try insert.step())
        insert.reset()
        insert.clearBindings()
        try insert.bindInt64(Int64.max, at: 1)
        try insert.bindDouble(Double.pi, at: 2)
        XCTAssertFalse(try insert.step())

        let select: SQLiteStatement = try db.prepare("SELECT i, d FROM v ORDER BY id")
        XCTAssertEqual(select.columnCount, 2)
        XCTAssertEqual(select.columnName(at: 0), "i")
        XCTAssertEqual(select.columnName(at: 1), "d")
        XCTAssertNil(select.columnName(at: 2))
        XCTAssertTrue(try select.step())
        XCTAssertEqual(select.columnInt64(at: 0), Int64.min)
        XCTAssertEqual(select.columnDouble(at: 1), -2.5e-8)
        XCTAssertTrue(try select.step())
        XCTAssertEqual(select.columnInt64(at: 0), Int64.max)
        XCTAssertEqual(select.columnDouble(at: 1), Double.pi)
        XCTAssertFalse(try select.step())
    }

    private func roundTripText(_ value: String) throws -> String? {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try makeValuesTable(db)
        let insert: SQLiteStatement = try db.prepare("INSERT INTO v(s) VALUES (?)")
        try insert.bindText(value, at: 1)
        XCTAssertFalse(try insert.step())
        let select: SQLiteStatement = try db.prepare("SELECT s FROM v")
        XCTAssertTrue(try select.step())
        XCTAssertFalse(select.isNull(at: 0))
        return select.columnText(at: 0)
    }

    private func assertSameBytes(_ actual: String?, _ expected: String, file: StaticString = #filePath, line: UInt = #line) {
        // Swift String equality is canonical equivalence (NFC == NFD): compare the UTF-8 bytes instead.
        XCTAssertEqual(actual.map { Array($0.utf8) }, Array(expected.utf8), file: file, line: line)
    }

    func testItalianAccentsKeepTheirNormalizationForm() throws {
        let nfc: String = "perch\u{00E9} citt\u{00E0} \u{00F2}"
        let nfd: String = "perche\u{0301} citta\u{0300} o\u{0300}"
        XCTAssertNotEqual(Array(nfc.utf8), Array(nfd.utf8))
        assertSameBytes(try roundTripText(nfc), nfc)
        assertSameBytes(try roundTripText(nfd), nfd)
    }

    func testEmojiAndEmptyAndEmbeddedNulText() throws {
        let emoji: String = "\u{1F3B8} \u{1F1EE}\u{1F1F9} \u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        assertSameBytes(try roundTripText(emoji), emoji)
        assertSameBytes(try roundTripText(""), "")
        let withNul: String = "ab\u{0}cd"
        let back: String? = try roundTripText(withNul)
        assertSameBytes(back, withNul)
        XCTAssertEqual(back?.utf8.count, 5)
    }

    func testBlobRoundTripEmptyAndLarge() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try makeValuesTable(db)
        let large: Data = Data((0..<1_048_576).map { (n: Int) -> UInt8 in UInt8(truncatingIfNeeded: n &* 31 &+ 7) })
        let small: Data = Data([0x00, 0xFF, 0x00, 0x7F])
        let insert: SQLiteStatement = try db.prepare("INSERT INTO v(b) VALUES (?)")
        for blob in [Data(), small, large] {
            insert.reset()
            insert.clearBindings()
            try insert.bindBlob(blob, at: 1)
            XCTAssertFalse(try insert.step())
        }
        XCTAssertEqual(try scalarText(db, "SELECT typeof(b) FROM v WHERE id = 1"), "blob")
        XCTAssertEqual(try scalarInt(db, "SELECT length(b) FROM v WHERE id = 3"), 1_048_576)

        let select: SQLiteStatement = try db.prepare("SELECT b FROM v ORDER BY id")
        XCTAssertTrue(try select.step())
        XCTAssertFalse(select.isNull(at: 0))
        XCTAssertEqual(select.columnBlob(at: 0), Data())
        XCTAssertTrue(try select.step())
        XCTAssertEqual(select.columnBlob(at: 0), small)
        XCTAssertTrue(try select.step())
        XCTAssertEqual(select.columnBlob(at: 0), large)
        XCTAssertFalse(try select.step())
    }

    func testNullRoundTrip() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try makeValuesTable(db)
        let insert: SQLiteStatement = try db.prepare("INSERT INTO v(i, d, s, b) VALUES (?, ?, ?, ?)")
        for position in 1...4 { try insert.bindNull(at: position) }
        XCTAssertFalse(try insert.step())
        let select: SQLiteStatement = try db.prepare("SELECT i, d, s, b FROM v")
        XCTAssertTrue(try select.step())
        for position in 0..<4 { XCTAssertTrue(select.isNull(at: position)) }
        XCTAssertNil(select.columnText(at: 2))
        XCTAssertNil(select.columnBlob(at: 3))
        // Out-of-range columns read as NULL / defaults, never trap.
        XCTAssertTrue(select.isNull(at: 99))
        XCTAssertTrue(select.isNull(at: -1))
        XCTAssertEqual(select.columnInt64(at: 99), 0)
        XCTAssertNil(select.columnText(at: 99))
    }

    // MARK: - Statement semantics

    func testStepSemanticsAndReuseAfterReset() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.execute("CREATE TABLE t(x INTEGER)")
        let select: SQLiteStatement = try db.prepare("SELECT x FROM t ORDER BY x")
        XCTAssertFalse(try select.step()) // empty table: done at once

        let insert: SQLiteStatement = try db.prepare("INSERT INTO t VALUES (?)")
        for n in 1...3 {
            try insert.bindInt64(Int64(n), at: 1)
            XCTAssertFalse(try insert.step())
            insert.reset()
            XCTAssertEqual(db.changes, 1)
            XCTAssertEqual(db.lastInsertRowID, Int64(n))
        }
        select.reset()
        var seen: [Int64] = []
        while try select.step() { seen.append(select.columnInt64(at: 0)) }
        XCTAssertEqual(seen, [1, 2, 3])
        select.reset()
        XCTAssertTrue(try select.step())
        XCTAssertEqual(select.columnInt64(at: 0), 1)
    }

    func testBindIndexOutOfRangeThrows() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        let statement: SQLiteStatement = try db.prepare("SELECT ?")
        XCTAssertThrowsError(try statement.bindInt64(1, at: 0))
        XCTAssertThrowsError(try statement.bindInt64(1, at: 2))
        XCTAssertThrowsError(try statement.bindText("x", at: -1))
        XCTAssertNoThrow(try statement.bindInt64(1, at: 1))
    }

    // MARK: - Transactions

    func testTransactionCommitsAndReturnsTheBodyValue() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.execute("CREATE TABLE t(x INTEGER)")
        let value: Int = try db.transaction { () throws -> Int in
            XCTAssertTrue(db.isInTransaction)
            try db.execute("INSERT INTO t VALUES (1)")
            return 42
        }
        XCTAssertEqual(value, 42)
        XCTAssertFalse(db.isInTransaction)
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM t"), 1)
    }

    func testTransactionRollsBackWhenTheBodyThrows() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.execute("CREATE TABLE t(x INTEGER)")
        XCTAssertThrowsError(
            try db.transaction { () throws -> Void in
                try db.execute("INSERT INTO t VALUES (1)")
                throw TestFailure()
            }
        ) { (error: Error) in
            XCTAssertTrue(error is TestFailure)
        }
        XCTAssertFalse(db.isInTransaction)
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM t"), 0)
        // The connection is still usable.
        try db.execute("INSERT INTO t VALUES (2)")
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM t"), 1)
    }

    func testTransactionRollsBackOnASQLError() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.execute("CREATE TABLE t(x INTEGER)")
        XCTAssertThrowsError(
            try db.transaction { () throws -> Void in
                try db.execute("INSERT INTO t VALUES (1)")
                try db.execute("INSERT INTO missing VALUES (1)")
            }
        )
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM t"), 0)
    }

    // MARK: - Errors

    func testMalformedSQLThrowsSQLiteError() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        XCTAssertThrowsError(try db.execute("SELEC nonsense")) { (error: Error) in
            guard let sqlite = error as? SQLiteError else {
                XCTFail("expected SQLiteError")
                return
            }
            XCTAssertEqual(sqlite.code, 1) // SQLITE_ERROR
            XCTAssertFalse(sqlite.message.isEmpty)
        }
        XCTAssertThrowsError(try db.prepare("SELECT * FROM no_such_table"))
        XCTAssertThrowsError(try db.prepare("")) // empty input compiles to nothing
        XCTAssertThrowsError(try db.prepare("SELECT (")) { (error: Error) in
            XCTAssertTrue(error is SQLiteError)
        }
    }

    func testErrorsNeverCarryBoundValues() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.execute("CREATE TABLE t(name TEXT UNIQUE)")
        let secret: String = "SECRET-VALUE-4242"
        let insert: SQLiteStatement = try db.prepare("INSERT INTO t VALUES (?)")
        try insert.bindText(secret, at: 1)
        XCTAssertFalse(try insert.step())
        insert.reset()
        XCTAssertThrowsError(try insert.step()) { (error: Error) in
            guard let sqlite = error as? SQLiteError else {
                XCTFail("expected SQLiteError")
                return
            }
            XCTAssertEqual(sqlite.code, 19) // SQLITE_CONSTRAINT
            XCTAssertFalse(sqlite.message.contains(secret))
            XCTAssertFalse(sqlite.description.contains(secret))
        }
    }

    // MARK: - Configuration

    func testWALIsEnabledOnAFileDatabase() throws {
        let db: SQLiteConnection = try SQLiteConnection(path: filePath("wal.db"))
        try db.configureForLibrary()
        XCTAssertEqual(try scalarText(db, "PRAGMA journal_mode"), "wal")
        XCTAssertEqual(try scalarInt(db, "PRAGMA foreign_keys"), 1)
        XCTAssertEqual(try scalarInt(db, "PRAGMA synchronous"), 1) // NORMAL
        XCTAssertEqual(try scalarInt(db, "PRAGMA busy_timeout"), 5000)
    }

    func testBusyTimeoutIsConfigurable() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.configureForLibrary(busyTimeoutMilliseconds: 1234)
        XCTAssertEqual(try scalarInt(db, "PRAGMA busy_timeout"), 1234)
    }

    func testConfigureOnInMemoryDoesNotRequireWAL() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        XCTAssertNoThrow(try db.configureForLibrary())
        XCTAssertEqual(try scalarText(db, "PRAGMA journal_mode"), "memory")
    }

    func testForeignKeysAreEnforced() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.configureForLibrary()
        try db.execute("""
        CREATE TABLE parent(id INTEGER PRIMARY KEY);
        CREATE TABLE child(id INTEGER PRIMARY KEY, parent_id INTEGER NOT NULL REFERENCES parent(id) ON DELETE CASCADE);
        INSERT INTO parent VALUES (1);
        INSERT INTO child VALUES (1, 1);
        """)
        XCTAssertThrowsError(try db.execute("INSERT INTO child VALUES (2, 99)")) { (error: Error) in
            guard let sqlite = error as? SQLiteError else {
                XCTFail("expected SQLiteError")
                return
            }
            XCTAssertEqual(sqlite.code, 19) // SQLITE_CONSTRAINT
        }
        try db.execute("DELETE FROM parent WHERE id = 1")
        XCTAssertEqual(try scalarInt(db, "SELECT count(*) FROM child"), 0) // cascade ran
    }

    func testUserVersionRoundTripAndRange() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        XCTAssertEqual(try db.readUserVersion(), 0)
        try db.setUserVersion(7)
        XCTAssertEqual(try db.readUserVersion(), 7)
        XCTAssertThrowsError(try db.setUserVersion(Int(Int32.max) + 1))
        XCTAssertEqual(try db.readUserVersion(), 7)
    }

    func testUserVersionIsTransactional() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        XCTAssertThrowsError(
            try db.transaction { () throws -> Void in
                try db.setUserVersion(3)
                throw TestFailure()
            }
        )
        XCTAssertEqual(try db.readUserVersion(), 0)
    }

    // MARK: - FTS5

    func testFTS5IndexFindsRowsWithAndWithoutAccents() throws {
        let db: SQLiteConnection = try SQLiteConnection.openInMemory()
        try db.execute("CREATE VIRTUAL TABLE fts USING fts5(title, artist)")
        let insert: SQLiteStatement = try db.prepare("INSERT INTO fts(title, artist) VALUES (?, ?)")
        let rows: [(String, String)] = [
            ("Notte stellata", "Gruppo Alfa"),
            ("Alba rossa", "Gruppo Beta"),
            ("Caff\u{00E8} lungo", "Gruppo Gamma"),
        ]
        for row in rows {
            insert.reset()
            insert.clearBindings()
            try insert.bindText(row.0, at: 1)
            try insert.bindText(row.1, at: 2)
            XCTAssertFalse(try insert.step())
        }
        let match: SQLiteStatement = try db.prepare("SELECT title FROM fts WHERE fts MATCH ? ORDER BY rowid")
        try match.bindText("stell*", at: 1)
        XCTAssertTrue(try match.step())
        XCTAssertEqual(match.columnText(at: 0), "Notte stellata")
        XCTAssertFalse(try match.step())

        // unicode61 folds diacritics by default: "caffe" finds "Caffè".
        match.reset()
        try match.bindText("caffe", at: 1)
        XCTAssertTrue(try match.step())
        XCTAssertEqual(match.columnText(at: 0), "Caff\u{00E8} lungo")

        match.reset()
        try match.bindText("gruppo", at: 1)
        var count: Int = 0
        while try match.step() { count += 1 }
        XCTAssertEqual(count, 3)
    }
}
