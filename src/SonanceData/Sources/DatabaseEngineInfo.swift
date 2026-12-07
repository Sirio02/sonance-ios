import CSQLite

/// What the linked SQLite can do, for the Diagnostics report (ADR 0029).
public struct DatabaseEngineInfo: Sendable, Equatable {
    /// `sqlite3_libversion()`, for example "3.45.1".
    public let sqliteVersion: String
    /// True when an FTS5 virtual table can really be created (not inferred from compile options).
    public let fts5Available: Bool

    public init(sqliteVersion: String, fts5Available: Bool) {
        self.sqliteVersion = sqliteVersion
        self.fts5Available = fts5Available
    }

    /// Short Italian line for the report, for example "SQLite 3.45.1 · FTS5 sì" or "SQLite 3.45.1 · FTS5 NO".
    public var summary: String {
        let fts: String = fts5Available ? "FTS5 sì" : "FTS5 NO"
        return "SQLite \(sqliteVersion) · \(fts)"
    }

    /// Cheap and synchronous: touches only a private in-memory database.
    public static func probe() -> DatabaseEngineInfo {
        var version: String = "?"
        if let raw: UnsafePointer<CChar> = sqlite3_libversion() {
            version = String(cString: raw)
        }
        var fts5: Bool = false
        if let connection: SQLiteConnection = try? SQLiteConnection.openInMemory() {
            do {
                try connection.execute("CREATE VIRTUAL TABLE temp.probe USING fts5(x)")
                fts5 = true
            } catch {
                fts5 = false
            }
        }
        return DatabaseEngineInfo(sqliteVersion: version, fts5Available: fts5)
    }
}
