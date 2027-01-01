import Foundation
import SonanceCore

extension LibraryStore {
    // MARK: - Statement plumbing

    enum Argument {
        case integer(Int64)
        case real(Double)
        case text(String)
        case blob(Data)
        case null

        static func optionalInteger(_ value: Int64?) -> Argument {
            if let value: Int64 = value { return .integer(value) }
            return .null
        }

        static func optionalInt(_ value: Int?) -> Argument {
            if let value: Int = value { return .integer(Int64(value)) }
            return .null
        }

        static func optionalReal(_ value: Double?) -> Argument {
            if let value: Double = value, value.isFinite { return .real(value) }
            return .null
        }

        static func optionalBlob(_ value: Data?) -> Argument {
            if let value: Data = value { return .blob(value) }
            return .null
        }

        static func optionalText(_ value: String?) -> Argument {
            if let value: String = value { return .text(value) }
            return .null
        }
    }

    /// Positional reader over the columns of the current row.
    struct RowReader {
        let statement: SQLiteStatement
        var index: Int = 0

        init(statement: SQLiteStatement) {
            self.statement = statement
        }

        mutating func integer() -> Int64 {
            defer { index += 1 }
            return statement.columnInt64(at: index)
        }

        mutating func optionalInteger() -> Int64? {
            defer { index += 1 }
            return statement.isNull(at: index) ? nil : statement.columnInt64(at: index)
        }

        mutating func optionalInt() -> Int? {
            defer { index += 1 }
            return statement.isNull(at: index) ? nil : Int(clamping: statement.columnInt64(at: index))
        }

        mutating func optionalReal() -> Double? {
            defer { index += 1 }
            return statement.isNull(at: index) ? nil : statement.columnDouble(at: index)
        }

        mutating func text() -> String {
            defer { index += 1 }
            return statement.columnText(at: index) ?? ""
        }

        mutating func optionalText() -> String? {
            defer { index += 1 }
            return statement.columnText(at: index)
        }
    }

    /// The prepared statement for `sql` with `arguments` bound (1-based), reset and cleared first.
    private func bound(_ sql: String, _ arguments: [Argument]) throws -> SQLiteStatement {
        let statement: SQLiteStatement
        if let cached: SQLiteStatement = statements[sql] {
            statement = cached
            statement.reset()
            statement.clearBindings()
        } else {
            statement = try connection.prepare(sql)
            statements[sql] = statement
        }
        for (offset, argument) in arguments.enumerated() {
            let position: Int = offset + 1
            switch argument {
            case .integer(let value): try statement.bindInt64(value, at: position)
            case .real(let value): try statement.bindDouble(value, at: position)
            case .text(let value): try statement.bindText(value, at: position)
            case .blob(let value): try statement.bindBlob(value, at: position)
            case .null: try statement.bindNull(at: position)
            }
        }
        return statement
    }

    /// Runs a write to completion and returns the number of rows it changed.
    func run(_ sql: String, _ arguments: [Argument] = []) throws -> Int {
        let statement: SQLiteStatement = try bound(sql, arguments)
        defer { statement.reset() }
        while try statement.step() {}
        return connection.changes
    }

    /// Runs a read and maps every row. `map` must not run another query on the same SQL text.
    func query<T>(
        _ sql: String,
        _ arguments: [Argument] = [],
        _ map: (SQLiteStatement) throws -> T
    ) throws -> [T] {
        let statement: SQLiteStatement = try bound(sql, arguments)
        defer { statement.reset() }
        var result: [T] = []
        while try statement.step() {
            result.append(try map(statement))
        }
        return result
    }

    static func clamp(_ value: Int, _ low: Int, _ high: Int) -> Int {
        return min(max(value, low), high)
    }
}
