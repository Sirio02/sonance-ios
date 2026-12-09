/// One schema step (ADR 0029). Migrations are keyed by `PRAGMA user_version`: migration N moves the schema from
/// version N-1 to N. Once a migration has shipped it is never edited; later changes are new migrations.
///
/// A migration is either plain SQL (`sql:`, run with `sqlite3_exec`, so it may hold several statements) or a Swift
/// body (`body:`) for data transforms that need code. Both run inside the migrator's transaction, so they must not
/// issue `BEGIN`/`COMMIT`/`ROLLBACK` themselves. The migrator turns foreign keys off around the transaction (SQLite's
/// 12-step table rebuild: `DROP TABLE` of a parent must not cascade) and runs `PRAGMA foreign_key_check` before the
/// commit, so a step that leaves a dangling reference fails and rolls back.
public struct Migration: Sendable {
    private enum Action: Sendable {
        case sql(String)
        case body(@Sendable (SQLiteConnection) throws -> Void)
    }

    public let version: Int
    public let name: String
    private let action: Action

    public init(version: Int, name: String, sql: String) {
        self.version = version
        self.name = name
        self.action = Action.sql(sql)
    }

    public init(version: Int, name: String, body: @escaping @Sendable (SQLiteConnection) throws -> Void) {
        self.version = version
        self.name = name
        self.action = Action.body(body)
    }

    func run(on connection: SQLiteConnection) throws {
        switch action {
        case .sql(let text):
            try connection.execute(text)
        case .body(let function):
            try function(connection)
        }
    }
}

/// Why a migration run did not happen or did not finish.
public enum MigrationError: Error, Equatable, Sendable {
    /// The migration list is not versions 1...N, contiguous and ascending.
    case invalidMigrationList(String)
    /// The database header holds a negative `user_version`.
    case invalidUserVersion(Int)
    /// The database was written by a newer app. It is left untouched: never downgrade, never wipe.
    case databaseIsNewer(found: Int, supported: Int)
    /// Migration `version` failed. Its transaction was rolled back; earlier migrations stay applied.
    case failed(version: Int, name: String, message: String)
    /// `migrate` was called inside an open transaction, where foreign keys cannot be turned off.
    case calledInsideTransaction
}

/// Outcome of `Migrator.migrate`: the `user_version` before and after.
public struct MigrationResult: Equatable, Sendable {
    public let from: Int
    public let to: Int

    public init(from: Int, to: Int) {
        self.from = from
        self.to = to
    }

    /// True when at least one migration was applied.
    /// Test support.
    public var didMigrate: Bool { return to != from }
}

/// Applies pending migrations in order, each in its own transaction together with the `user_version` bump.
public struct Migrator: Sendable {
    public let migrations: [Migration]

    /// Validates that versions are exactly 1, 2, ..., N in order. An empty list is valid (latest version 0).
    public init(_ migrations: [Migration]) throws {
        var expected: Int = 1
        for migration in migrations {
            if migration.version != expected {
                throw MigrationError.invalidMigrationList(
                    "expected version \(expected), found \(migration.version) (\(migration.name))"
                )
            }
            expected += 1
        }
        self.migrations = migrations
    }

    /// The version a fully migrated database reports.
    public var latestVersion: Int { return migrations.count }

    /// Brings `connection` to `latestVersion`. A no-op when it is already there. Throws `MigrationError`
    /// (`databaseIsNewer` when the file is from a newer app, `failed` when a step fails) or, unwrapped, the
    /// `SQLiteError` of reading the version or of `BEGIN` (for example `SQLITE_BUSY`: no migration ran, retry later).
    @discardableResult
    public func migrate(_ connection: SQLiteConnection) throws -> MigrationResult {
        if connection.isInTransaction {
            throw MigrationError.calledInsideTransaction
        }
        let start: Int = try connection.readUserVersion()
        if start < 0 {
            throw MigrationError.invalidUserVersion(start)
        }
        if start > latestVersion {
            throw MigrationError.databaseIsNewer(found: start, supported: latestVersion)
        }
        if start == latestVersion {
            return MigrationResult(from: start, to: start)
        }
        // PRAGMA foreign_keys is a no-op inside a transaction: switch it off before BEGIN, restore it afterwards.
        let foreignKeysWereOn: Bool = try Migrator.readInt(connection, "PRAGMA foreign_keys") != 0
        if foreignKeysWereOn {
            try connection.execute("PRAGMA foreign_keys = OFF")
        }
        defer {
            if foreignKeysWereOn {
                try? connection.execute("PRAGMA foreign_keys = ON")
            }
        }
        var current: Int = start
        for migration in migrations where migration.version > start {
            try connection.execute("BEGIN IMMEDIATE")  // a busy database is not a failed migration: rethrown as is
            do {
                try migration.run(on: connection)
                if try Migrator.hasForeignKeyViolations(connection) {
                    throw MigrationError.failed(
                        version: migration.version,
                        name: migration.name,
                        message: "foreign key violations after the migration"
                    )
                }
                try connection.setUserVersion(migration.version)
                try connection.execute("COMMIT")
            } catch {
                if connection.isInTransaction {
                    try? connection.execute("ROLLBACK")
                }
                throw Migrator.wrap(error, migration)
            }
            current = migration.version
        }
        return MigrationResult(from: start, to: current)
    }

    private static func wrap(_ error: Error, _ migration: Migration) -> MigrationError {
        if let failure = error as? MigrationError {
            return failure
        }
        if let sqlite = error as? SQLiteError {
            return MigrationError.failed(version: migration.version, name: migration.name, message: sqlite.message)
        }
        // Only the type name: a body's own error could carry values (file names) into logs.
        return MigrationError.failed(
            version: migration.version,
            name: migration.name,
            message: "migration body failed (\(String(describing: type(of: error))))"
        )
    }

    private static func readInt(_ connection: SQLiteConnection, _ sql: String) throws -> Int64 {
        let statement: SQLiteStatement = try connection.prepare(sql)
        guard try statement.step() else { return 0 }
        return statement.columnInt64(at: 0)
    }

    private static func hasForeignKeyViolations(_ connection: SQLiteConnection) throws -> Bool {
        let statement: SQLiteStatement = try connection.prepare("PRAGMA foreign_key_check")
        return try statement.step()
    }
}
