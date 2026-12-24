import Foundation
import SQLite3

public struct DatabaseError: LocalizedError {
    public let message: String
    public var errorDescription: String? { message }
}

enum SQLValue {
    case text(String), int(Int), real(Double), null
    static func optional(_ text: String?) -> SQLValue { text.map { .text($0) } ?? .null }
    static func date(_ date: Date) -> SQLValue { .real(date.timeIntervalSince1970) }

    var string: String { if case .text(let v) = self { v } else { "" } }
    var optionalString: String? { if case .text(let v) = self { v } else { nil } }
    var integer: Int { if case .int(let v) = self { v } else { 0 } }
    /// Whole milliseconds, as `Store` creates them, so a record read back equals the one that was saved.
    var date: Date { if case .real(let v) = self { Date(timeIntervalSince1970: (v * 1000).rounded() / 1000) } else { Date(timeIntervalSince1970: 0) } }
}

/// Minimal wrapper over the SQLite that ships with macOS.
final class Database {
    private var handle: OpaquePointer?
    private var depth = 0
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        guard sqlite3_open(path, &handle) == SQLITE_OK else {
            let error = lastError
            sqlite3_close(handle)
            throw error
        }
        sqlite3_busy_timeout(handle, 3000)
    }

    deinit { sqlite3_close(handle) }

    private var lastError: DatabaseError {
        DatabaseError(message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Cannot open database")
    }

    @discardableResult
    func run(_ sql: String, _ values: [SQLValue] = []) throws -> [[String: SQLValue]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { throw lastError }
        defer { sqlite3_finalize(stmt) }
        for (i, value) in values.enumerated() {
            let n = Int32(i + 1)
            let rc: Int32
            switch value {
            case .text(let v):
                // Explicit byte length, so text containing NUL is not cut short.
                rc = sqlite3_bind_text(stmt, n, v, Int32(v.utf8.count), Self.transient)
            case .int(let v): rc = sqlite3_bind_int64(stmt, n, Int64(v))
            case .real(let v): rc = sqlite3_bind_double(stmt, n, v)
            case .null: rc = sqlite3_bind_null(stmt, n)
            }
            guard rc == SQLITE_OK else { throw lastError }
        }
        var rows: [[String: SQLValue]] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return rows }
            guard rc == SQLITE_ROW else { throw lastError }
            var row: [String: SQLValue] = [:]
            for c in 0..<sqlite3_column_count(stmt) {
                let name = String(cString: sqlite3_column_name(stmt, c))
                switch sqlite3_column_type(stmt, c) {
                case SQLITE_INTEGER: row[name] = .int(Int(sqlite3_column_int64(stmt, c)))
                case SQLITE_FLOAT: row[name] = .real(sqlite3_column_double(stmt, c))
                case SQLITE_TEXT:
                    let bytes = UnsafeBufferPointer(start: sqlite3_column_text(stmt, c),
                                                    count: Int(sqlite3_column_bytes(stmt, c)))
                    row[name] = .text(String(decoding: bytes, as: UTF8.self))
                default: row[name] = .null
                }
            }
            rows.append(row)
        }
    }

    /// Can be nested; everything is saved when the outermost transaction ends.
    func transaction(_ work: () throws -> Void) throws {
        let outermost = depth == 0
        try run(outermost ? "BEGIN IMMEDIATE" : "SAVEPOINT s\(depth)")
        depth += 1
        defer { depth -= 1 }
        do {
            try work()
            try run(outermost ? "COMMIT" : "RELEASE s\(depth - 1)")
        } catch {
            _ = try? run(outermost ? "ROLLBACK" : "ROLLBACK TO s\(depth - 1)")
            throw error
        }
    }
}
