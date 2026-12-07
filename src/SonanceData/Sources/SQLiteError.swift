import CSQLite

/// An error reported by SQLite (ADR 0029).
///
/// The message comes from `sqlite3_errmsg`. It names schema objects ("UNIQUE constraint failed: table.column") but
/// never carries bound values, and this type never adds any: the repo and Diagnostics are public and values may be
/// real music file names.
public struct SQLiteError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Primary result code (`SQLITE_ERROR` = 1, `SQLITE_CONSTRAINT` = 19, ...).
    public let code: Int32
    /// Extended result code (`SQLITE_CONSTRAINT_FOREIGNKEY` = 787, ...). Equals `code` when there is no extension.
    public let extendedCode: Int32
    /// SQLite's English message.
    public let message: String

    public init(code: Int32, extendedCode: Int32, message: String) {
        self.code = code
        self.extendedCode = extendedCode
        self.message = message
    }

    public var description: String {
        return "SQLite error \(code)/\(extendedCode): \(message)"
    }

    /// Builds an error from the last failure on `handle`. `fallbackCode` is used when SQLite reports no error.
    static func from(handle: OpaquePointer?, fallbackCode: Int32) -> SQLiteError {
        guard let h: OpaquePointer = handle else {
            return SQLiteError(code: fallbackCode & 0xFF, extendedCode: fallbackCode, message: "no database handle")
        }
        let extended: Int32 = sqlite3_extended_errcode(h)
        var primary: Int32 = extended & 0xFF
        var ext: Int32 = extended
        if primary == 0 {
            primary = fallbackCode & 0xFF
            ext = fallbackCode
        }
        var text: String = "unknown error"
        if let raw: UnsafePointer<CChar> = sqlite3_errmsg(h) {
            text = String(cString: raw)
        }
        return SQLiteError(code: primary, extendedCode: ext, message: text)
    }

    /// An error raised by this layer (misuse, value too large), not by SQLite itself.
    static func local(code: Int32, _ message: String) -> SQLiteError {
        return SQLiteError(code: code, extendedCode: code, message: message)
    }
}
