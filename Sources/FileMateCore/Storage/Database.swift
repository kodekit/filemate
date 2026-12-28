import Foundation
#if canImport(SQLite3)
import SQLite3
#else
import CLinux
#endif

enum SQLValue {
    case text(String), integer(Int64), real(Double), blob(Data), null

    static func optional(_ text: String?) -> SQLValue { text.map(SQLValue.text) ?? .null }
    static func bool(_ value: Bool) -> SQLValue { .integer(value ? 1 : 0) }
    static func date(_ value: Date) -> SQLValue { .real(value.timeIntervalSince1970) }
}

/// A small wrapper around SQLite. Values are always bound, never written into the statement.
/// Not thread-safe on its own: `Store` guards it with a lock.
final class Database {
    struct Row {
        fileprivate let statement: OpaquePointer
        func text(_ i: Int32) -> String? { sqlite3_column_text(statement, i).map { String(cString: $0) } }
        func integer(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
        func bool(_ i: Int32) -> Bool { integer(i) != 0 }
        func date(_ i: Int32) -> Date { Date(timeIntervalSince1970: sqlite3_column_double(statement, i)) }
        func uuid(_ i: Int32) -> UUID? { text(i).flatMap(UUID.init(uuidString:)) }
        func data(_ i: Int32) -> Data? {
            guard let bytes = sqlite3_column_blob(statement, i) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, i)))
        }
    }

    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            let error = failure()
            sqlite3_close_v2(handle)
            throw error
        }
        sqlite3_busy_timeout(handle, 3000)
        try script("PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;")
    }

    deinit {
        for statement in statements.values { sqlite3_finalize(statement) }
        sqlite3_close_v2(handle)
    }

    func script(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw failure() }
    }

    func run(_ sql: String, _ values: [SQLValue] = []) throws {
        _ = try query(sql, values) { _ in }
    }

    func query<T>(_ sql: String, _ values: [SQLValue] = [], _ transform: (Row) throws -> T) throws -> [T] {
        let statement = try prepare(sql)
        defer { sqlite3_reset(statement); sqlite3_clear_bindings(statement) }
        for (index, value) in values.enumerated() {
            let i = Int32(index + 1)
            let status = switch value {
            case .text(let text): sqlite3_bind_text(statement, i, text, -1, Self.transient)
            case .integer(let number): sqlite3_bind_int64(statement, i, number)
            case .real(let number): sqlite3_bind_double(statement, i, number)
            case .blob(let data): data.withUnsafeBytes { sqlite3_bind_blob(statement, i, $0.baseAddress, Int32($0.count), Self.transient) }
            case .null: sqlite3_bind_null(statement, i)
            }
            guard status == SQLITE_OK else { throw failure() }
        }
        var rows: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: rows.append(try transform(Row(statement: statement)))
            case SQLITE_DONE: return rows
            default: throw failure()
            }
        }
    }

    func transaction<T>(_ body: () throws -> T) throws -> T {
        try script("BEGIN IMMEDIATE")
        do {
            let result = try body()
            try script("COMMIT")
            return result
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        if let cached = statements[sql] { return cached }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw failure() }
        statements[sql] = statement
        return statement
    }

    private func failure() -> FileMateError {
        FileMateError(.system, "FileMate's database reported a problem: \(String(cString: sqlite3_errmsg(handle))).")
    }
}
