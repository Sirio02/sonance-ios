import CSQLite

/// One open SQLite database (ADR 0029).
///
/// Deliberately not `Sendable`: a connection has exactly one owner (the future database actor or a test) and is
/// never shared between threads. Closing happens in `deinit` with `sqlite3_close_v2`, so statements that are still
/// alive keep the handle valid until they are finalized (each statement also holds its connection strongly).
public final class SQLiteConnection {
    let handle: OpaquePointer

    /// True for an in-memory database (no file, no WAL).
    public let isInMemory: Bool

    /// Opens (creating if needed) the database file at `path`. The parent directory must already exist: this
    /// initializer never creates directories. Throws `SQLiteError` (for example `SQLITE_CANTOPEN`) on failure.
    public convenience init(path: String) throws {
        try self.init(filename: path, isInMemory: false)
    }

    /// Opens a private in-memory database.
    public static func openInMemory() throws -> SQLiteConnection {
        return try SQLiteConnection(filename: ":memory:", isInMemory: true)
    }

    private init(filename: String, isInMemory: Bool) throws {
        var db: OpaquePointer? = nil
        let flags: Int32 = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        let rc: Int32 = sqlite3_open_v2(filename, &db, flags, nil)
        if rc != SQLITE_OK {
            // A handle may be returned even on failure; it carries the message and must be closed.
            let failure: SQLiteError = SQLiteError.from(handle: db, fallbackCode: rc)
            if db != nil { _ = sqlite3_close_v2(db) }
            throw failure
        }
        guard let opened: OpaquePointer = db else {
            throw SQLiteError.local(code: SQLITE_NOMEM, "sqlite3_open_v2 returned no handle")
        }
        _ = sqlite3_extended_result_codes(opened, 1)
        self.handle = opened
        self.isInMemory = isInMemory
    }

    deinit {
        _ = sqlite3_close_v2(handle)
    }

    // MARK: - Configuration

    /// Applies the library settings of ADR 0029: `busy_timeout`, `foreign_keys=ON`, `synchronous=NORMAL` and, for
    /// file databases, `journal_mode=WAL`. Throws if WAL cannot be enabled on a file database.
    public func configureForLibrary(busyTimeoutMilliseconds: Int = 5000) throws {
        let timeout: Int32 = Int32(clamping: max(0, busyTimeoutMilliseconds))
        let rc: Int32 = sqlite3_busy_timeout(handle, timeout)
        if rc != SQLITE_OK {
            throw SQLiteError.from(handle: handle, fallbackCode: rc)
        }
        try execute("PRAGMA foreign_keys = ON")
        try execute("PRAGMA synchronous = NORMAL")
        if !isInMemory {
            let statement: SQLiteStatement = try prepare("PRAGMA journal_mode = WAL")
            var mode: String = ""
            if try statement.step() {
                mode = statement.columnText(at: 0) ?? ""
            }
            if mode.lowercased() != "wal" {
                throw SQLiteError.local(code: SQLITE_ERROR, "journal_mode=WAL not applied (got \(mode))")
            }
        }
    }

    // MARK: - Execution

    /// Runs one or more SQL statements separated by `;` without parameters (scripts, PRAGMAs, DDL).
    public func execute(_ sql: String) throws {
        let rc: Int32 = sqlite3_exec(handle, sql, nil, nil, nil)
        if rc != SQLITE_OK {
            throw SQLiteError.from(handle: handle, fallbackCode: rc)
        }
    }

    /// Moves every commit of the write-ahead log into the database file and syncs it (`SQLITE_CHECKPOINT_FULL`). Throws when
    /// it could not finish: `PRAGMA wal_checkpoint` would say "busy" in its row and still answer OK. A database that is not
    /// in WAL mode has nothing to move and answers OK.
    public func checkpointFull() throws {
        let rc: Int32 = sqlite3_wal_checkpoint_v2(handle, nil, SQLITE_CHECKPOINT_FULL, nil, nil)
        if rc != SQLITE_OK {
            throw SQLiteError.from(handle: handle, fallbackCode: rc)
        }
    }

    /// Compiles the first statement of `sql`. Anything after its terminating `;` is ignored, use `execute` for
    /// scripts. Throws on malformed SQL and on empty input.
    public func prepare(_ sql: String) throws -> SQLiteStatement {
        var stmt: OpaquePointer? = nil
        let rc: Int32 = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        if rc != SQLITE_OK {
            if stmt != nil { _ = sqlite3_finalize(stmt) }
            throw SQLiteError.from(handle: handle, fallbackCode: rc)
        }
        guard let compiled: OpaquePointer = stmt else {
            throw SQLiteError.local(code: SQLITE_MISUSE, "empty SQL statement")
        }
        return SQLiteStatement(connection: self, statement: compiled)
    }

    /// Runs `body` inside `BEGIN IMMEDIATE` ... `COMMIT`. If `body` (or the commit) throws, the transaction is rolled
    /// back and the error is rethrown. Not re-entrant: a nested call fails with SQLite's own error.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let result: T = try body()
            try execute("COMMIT")
            return result
        } catch {
            do {
                try execute("ROLLBACK")
            } catch {
                // SQLite may already have rolled back (for example after SQLITE_FULL); the original error wins.
            }
            throw error
        }
    }

    /// True while a transaction is open (autocommit off).
    public var isInTransaction: Bool {
        return sqlite3_get_autocommit(handle) == 0
    }

    // MARK: - Results of the last statement

    /// Row id of the most recent successful INSERT on this connection.
    public var lastInsertRowID: Int64 {
        return sqlite3_last_insert_rowid(handle)
    }

    /// Rows changed by the most recent INSERT, UPDATE or DELETE.
    public var changes: Int {
        return Int(sqlite3_changes(handle))
    }

    // MARK: - user_version

    /// `PRAGMA user_version`: the schema version stored in the database header (transactional).
    public func readUserVersion() throws -> Int {
        let statement: SQLiteStatement = try prepare("PRAGMA user_version")
        guard try statement.step() else { return 0 }
        return Int(statement.columnInt64(at: 0))
    }

    /// Sets `PRAGMA user_version`. The value is a signed 32-bit integer in SQLite.
    public func setUserVersion(_ version: Int) throws {
        guard let value: Int32 = Int32(exactly: version) else {
            throw SQLiteError.local(code: SQLITE_RANGE, "user_version out of range")
        }
        // PRAGMA arguments cannot be bound; the value is an Int32, so interpolation is safe.
        try execute("PRAGMA user_version = \(value)")
    }
}
