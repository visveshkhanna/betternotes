import Foundation
import SQLite3

public struct DatabaseError: LocalizedError {
    let code: Int32
    let message: String
    /// The file itself is bad, as opposed to being busy or out of reach.
    var isDamage: Bool { code == SQLITE_CORRUPT || code == SQLITE_NOTADB }
    public var errorDescription: String? { message }
}

/// A thin layer over SQLite. Each instance must stay inside one actor.
final class Database {
    enum Value {
        case int(Int64), real(Double), text(String)
    }

    struct Row {
        fileprivate let statement: OpaquePointer
        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
        func real(_ column: Int32) -> Double { sqlite3_column_double(statement, column) }
        func text(_ column: Int32) -> String {
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }
    }

    private var handle: OpaquePointer?
    private var statements: [String: OpaquePointer] = [:]

    init(file: URL, createIfMissing: Bool) throws {
        var flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX
        if createIfMissing {
            flags |= SQLITE_OPEN_CREATE
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        guard sqlite3_open_v2(file.path, &handle, flags, nil) == SQLITE_OK else {
            defer { sqlite3_close(handle) }
            throw error()
        }
        sqlite3_busy_timeout(handle, 2000)
        // The index can be rebuilt, so losing its last moments in a power cut is fine.
        try run("PRAGMA journal_mode = WAL")
        try run("PRAGMA synchronous = NORMAL")
    }

    deinit {
        statements.values.forEach { sqlite3_finalize($0) }
        sqlite3_close(handle)
    }

    func run(_ sql: String, _ values: [Value] = [], row: (Row) throws -> Void = { _ in }) throws {
        let statement = try prepare(sql)
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case .int(let number): sqlite3_bind_int64(statement, position, number)
            case .real(let number): sqlite3_bind_double(statement, position, number)
            case .text(let text):
                let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
                sqlite3_bind_text(statement, position, text, Int32(text.utf8.count), copy)
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw error()
            }
        }
    }

    func transaction(_ work: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do {
            try work()
            try run("COMMIT")
        } catch {
            try? run("ROLLBACK")
            throw error
        }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        if let known = statements[sql] { return known }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { throw error() }
        statements[sql] = statement
        return statement
    }

    private func error() -> DatabaseError {
        DatabaseError(
            code: handle.map { sqlite3_errcode($0) } ?? SQLITE_NOMEM,
            message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "Out of memory")
    }
}
