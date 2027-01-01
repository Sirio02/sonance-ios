import CSQLite
import Foundation

/// `SQLITE_TRANSIENT`: tells SQLite to copy the bound bytes immediately. The C macro is a cast of -1 and is not
/// imported into Swift, so it is rebuilt here. A function (not a global stored `let`) keeps Swift 6 strict
/// concurrency happy: a C function pointer type is not `Sendable`.
private func sqliteTransient() -> sqlite3_destructor_type {
    return unsafeBitCast(OpaquePointer(bitPattern: -1), to: sqlite3_destructor_type.self)
}

/// A prepared statement (ADR 0029). Parameters are 1-based, columns are 0-based, as in SQLite.
///
/// Not `Sendable`. The statement holds its connection strongly, so the connection cannot be closed under it.
/// Usage: bind, `step()` until it returns `false`, then `reset()` (and `clearBindings()`) to reuse.
public final class SQLiteStatement {
    private let connection: SQLiteConnection
    private let statement: OpaquePointer

    init(connection: SQLiteConnection, statement: OpaquePointer) {
        self.connection = connection
        self.statement = statement
    }

    deinit {
        _ = sqlite3_finalize(statement)
    }

    // MARK: - Binding

    private func parameterIndex(_ index: Int) throws -> Int32 {
        guard let i: Int32 = Int32(exactly: index) else {
            throw SQLiteError.local(code: SQLITE_RANGE, "bind index out of range")
        }
        return i
    }

    private func check(_ rc: Int32) throws {
        if rc != SQLITE_OK {
            throw SQLiteError.from(handle: connection.handle, fallbackCode: rc)
        }
    }

    public func bindInt64(_ value: Int64, at index: Int) throws {
        let i: Int32 = try parameterIndex(index)
        try check(sqlite3_bind_int64(statement, i, value))
    }

    public func bindDouble(_ value: Double, at index: Int) throws {
        let i: Int32 = try parameterIndex(index)
        try check(sqlite3_bind_double(statement, i, value))
    }

    public func bindNull(at index: Int) throws {
        let i: Int32 = try parameterIndex(index)
        try check(sqlite3_bind_null(statement, i))
    }

    /// Binds UTF-8 text with an explicit byte count, so embedded NUL characters survive. Empty strings stay empty
    /// text (not NULL).
    public func bindText(_ value: String, at index: Int) throws {
        let i: Int32 = try parameterIndex(index)
        let byteCount: Int = value.utf8.count
        guard let length: Int32 = Int32(exactly: byteCount) else {
            throw SQLiteError.local(code: SQLITE_TOOBIG, "text too large")
        }
        let target: OpaquePointer = statement
        let rc: Int32 = value.withCString { (pointer: UnsafePointer<CChar>) -> Int32 in
            return sqlite3_bind_text(target, i, pointer, length, sqliteTransient())
        }
        try check(rc)
    }

    /// Binds a BLOB. An empty `Data` stays a zero-length BLOB (not NULL).
    public func bindBlob(_ value: Data, at index: Int) throws {
        let i: Int32 = try parameterIndex(index)
        guard let length: Int32 = Int32(exactly: value.count) else {
            throw SQLiteError.local(code: SQLITE_TOOBIG, "blob too large")
        }
        let target: OpaquePointer = statement
        let rc: Int32 = value.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int32 in
            if let base: UnsafeRawPointer = raw.baseAddress, length > 0 {
                return sqlite3_bind_blob(target, i, base, length, sqliteTransient())
            }
            return sqlite3_bind_zeroblob(target, i, 0)
        }
        try check(rc)
    }

    /// Number of parameters in the statement.
    public var parameterCount: Int {
        return Int(sqlite3_bind_parameter_count(statement))
    }

    // MARK: - Running

    /// Advances to the next row. Returns `true` when a row is available, `false` when the statement is done.
    /// Throws `SQLiteError` on any other result (constraint violation, busy, I/O, ...).
    public func step() throws -> Bool {
        let rc: Int32 = sqlite3_step(statement)
        if rc == SQLITE_ROW { return true }
        if rc == SQLITE_DONE { return false }
        throw SQLiteError.from(handle: connection.handle, fallbackCode: rc)
    }

    /// Rewinds the statement so it can run again. Bindings are kept; call `clearBindings()` to drop them.
    /// The error of the previous `step()` (if any) was already thrown there, so it is not reported twice.
    public func reset() {
        _ = sqlite3_reset(statement)
    }

    public func clearBindings() {
        _ = sqlite3_clear_bindings(statement)
    }

    // MARK: - Columns

    /// Number of result columns (0 for statements that return no rows).
    public var columnCount: Int {
        return Int(sqlite3_column_count(statement))
    }

    private func columnIndex(_ index: Int) -> Int32? {
        guard index >= 0, index < columnCount else { return nil }
        return Int32(exactly: index)
    }

    public func columnName(at index: Int) -> String? {
        guard let i: Int32 = columnIndex(index) else { return nil }
        guard let raw: UnsafePointer<CChar> = sqlite3_column_name(statement, i) else { return nil }
        return String(cString: raw)
    }

    /// True when the current row's column is NULL (also for an out-of-range index).
    public func isNull(at index: Int) -> Bool {
        guard let i: Int32 = columnIndex(index) else { return true }
        return sqlite3_column_type(statement, i) == SQLITE_NULL
    }

    /// Integer value (0 for NULL or an out-of-range index; SQLite converts other types).
    public func columnInt64(at index: Int) -> Int64 {
        guard let i: Int32 = columnIndex(index) else { return 0 }
        return sqlite3_column_int64(statement, i)
    }

    public func columnDouble(at index: Int) -> Double {
        guard let i: Int32 = columnIndex(index) else { return 0 }
        return sqlite3_column_double(statement, i)
    }

    /// Text value decoded as UTF-8 using the exact byte length (embedded NULs are kept); nil for NULL.
    public func columnText(at index: Int) -> String? {
        guard let i: Int32 = columnIndex(index) else { return nil }
        if sqlite3_column_type(statement, i) == SQLITE_NULL { return nil }
        guard let raw: UnsafePointer<UInt8> = sqlite3_column_text(statement, i) else { return "" }
        let count: Int = Int(sqlite3_column_bytes(statement, i))
        if count <= 0 { return "" }
        return String(decoding: UnsafeBufferPointer(start: raw, count: count), as: UTF8.self)
    }

    /// BLOB value; nil for NULL, empty `Data` for a zero-length BLOB.
    public func columnBlob(at index: Int) -> Data? {
        guard let i: Int32 = columnIndex(index) else { return nil }
        if sqlite3_column_type(statement, i) == SQLITE_NULL { return nil }
        guard let raw: UnsafeRawPointer = sqlite3_column_blob(statement, i) else { return Data() }
        let count: Int = Int(sqlite3_column_bytes(statement, i))
        if count <= 0 { return Data() }
        return Data(bytes: raw, count: count)
    }
}
