/// One schema step (ADR 0029). Migrations are keyed by `PRAGMA user_version`: migration N moves the schema from
/// version N-1 to N. Once a migration has shipped it is never edited; later changes are new migrations.
///
/// A migration is either plain SQL (`sql:`, run with `sqlite3_exec`, so it may hold several statements) or a Swift
/// body (`body:`) for data transforms that need code. Both run inside the migrator's transaction, so they must not
/// issue `BEGIN`/`COMMIT`/`ROLLBACK` themselves, and `PRAGMA foreign_keys` has no effect inside them.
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
    /// (`databaseIsNewer` when the file is from a newer app) or, from the connection, `SQLiteError` when reading the
    /// version fails.
    @discardableResult
    public func migrate(_ connection: SQLiteConnection) throws -> MigrationResult {
        let start: Int = try connection.readUserVersion()
        if start < 0 {
            throw MigrationError.invalidUserVersion(start)
        }
        if start > latestVersion {
            throw MigrationError.databaseIsNewer(found: start, supported: latestVersion)
        }
        var current: Int = start
        for migration in migrations where migration.version > start {
            do {
                try connection.transaction { () throws -> Void in
                    try migration.run(on: connection)
                    try connection.setUserVersion(migration.version)
                }
            } catch let error as SQLiteError {
                throw MigrationError.failed(version: migration.version, name: migration.name, message: error.message)
            } catch {
                throw MigrationError.failed(
                    version: migration.version,
                    name: migration.name,
                    message: "migration body failed"
                )
            }
            current = migration.version
        }
        return MigrationResult(from: start, to: current)
    }
}
