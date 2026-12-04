// 对应 Dart：无（Flutter 用 sqflite 自带的封装）。
//
// 系统 SQLite3 的薄封装，只给 StoreSQLite.swift 用：打开、预编译、绑定、取列、事务、`PRAGMA user_version`。
// 零第三方依赖。不开 WAL（Flutter 的 sqflite 默认也没开）。
//
// 线程：本类不加锁、不是 Sendable，只能被一个 actor（SqliteImStore）持有和使用。
import Foundation
import SQLite3

/// SQLite 调用失败。`code` 是 SQLite 的结果码（如 `SQLITE_CONSTRAINT` = 19）。
struct SQLiteError: Error, CustomStringConvertible {
    let code: Int32
    let message: String
    var description: String { "SQLiteError(\(code)): \(message)" }
}

/// 绑定参数与列值。整数一律按 64 位存取。
enum SQLValue: Equatable {
    case null
    case int(Int64)
    case double(Double)
    case text(String)

    init(_ v: Int?) { self = v.map { .int(Int64($0)) } ?? .null }
    init(_ v: String?) { self = v.map { .text($0) } ?? .null }
}

/// 查询结果的一行，按列名取值。取值方法对应 Dart 的 `r['x'] as int` / `as int?`：类型不符就抛。
struct SQLRow {
    let values: [String: SQLValue]

    subscript(_ name: String) -> SQLValue { values[name] ?? .null }

    func int(_ name: String) throws -> Int {
        guard case .int(let v) = self[name] else { throw SQLiteError(code: SQLITE_MISMATCH, message: "列 \(name) 应为整数") }
        return Int(v)
    }

    func intOpt(_ name: String) throws -> Int? {
        switch self[name] {
        case .null: return nil
        case .int(let v): return Int(v)
        default: throw SQLiteError(code: SQLITE_MISMATCH, message: "列 \(name) 应为整数")
        }
    }

    func string(_ name: String) throws -> String {
        guard case .text(let v) = self[name] else { throw SQLiteError(code: SQLITE_MISMATCH, message: "列 \(name) 应为文本") }
        return v
    }

    func stringOpt(_ name: String) throws -> String? {
        switch self[name] {
        case .null: return nil
        case .text(let v): return v
        default: throw SQLiteError(code: SQLITE_MISMATCH, message: "列 \(name) 应为文本")
        }
    }
}

final class SQLiteDB {
    private var handle: OpaquePointer?

    /// 打开（不存在则创建）库文件。
    init(path: String) throws {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
            sqlite3_close_v2(db)
            throw SQLiteError(code: rc, message: msg)
        }
        handle = db
    }

    deinit { close() }

    func close() {
        guard let h = handle else { return }
        handle = nil
        sqlite3_close_v2(h)
    }

    private func db() throws -> OpaquePointer {
        guard let h = handle else { throw SQLiteError(code: SQLITE_MISUSE, message: "数据库已关闭") }
        return h
    }

    private func error(_ rc: Int32, _ h: OpaquePointer) -> SQLiteError {
        SQLiteError(code: rc, message: String(cString: sqlite3_errmsg(h)))
    }

    /// 预编译并绑定参数，交给 `body` 逐步执行，结束后释放语句。
    private func withStatement<T>(_ sql: String, _ args: [SQLValue], _ body: (OpaquePointer, OpaquePointer) throws -> T) throws -> T {
        let h = try db()
        var stmt: OpaquePointer?
        let rc = sqlite3_prepare_v2(h, sql, -1, &stmt, nil)
        guard rc == SQLITE_OK, let stmt else { throw error(rc, h) }
        defer { sqlite3_finalize(stmt) }
        // SQLITE_TRANSIENT：让 SQLite 立即拷贝文本，Swift 字符串的临时缓冲随后即释放。
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (i, v) in args.enumerated() {
            let idx = Int32(i + 1)
            let brc: Int32
            switch v {
            case .null: brc = sqlite3_bind_null(stmt, idx)
            case .int(let n): brc = sqlite3_bind_int64(stmt, idx, n)
            case .double(let d): brc = sqlite3_bind_double(stmt, idx, d)
            case .text(let s): brc = sqlite3_bind_text(stmt, idx, s, -1, transient)
            }
            guard brc == SQLITE_OK else { throw error(brc, h) }
        }
        return try body(h, stmt)
    }

    /// 执行不返回行的语句（DDL、INSERT、UPDATE、DELETE），返回受影响行数。
    @discardableResult
    func execute(_ sql: String, _ args: [SQLValue] = []) throws -> Int {
        try withStatement(sql, args) { h, stmt in
            var rc = sqlite3_step(stmt)
            while rc == SQLITE_ROW { rc = sqlite3_step(stmt) }
            guard rc == SQLITE_DONE else { throw error(rc, h) }
            return Int(sqlite3_changes(h))
        }
    }

    /// 执行查询，返回全部行。
    func query(_ sql: String, _ args: [SQLValue] = []) throws -> [SQLRow] {
        try withStatement(sql, args) { h, stmt in
            var rows: [SQLRow] = []
            let n = sqlite3_column_count(stmt)
            let names = (0..<n).map { String(cString: sqlite3_column_name(stmt, $0)) }
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { break }
                guard rc == SQLITE_ROW else { throw error(rc, h) }
                var values: [String: SQLValue] = [:]
                for i in 0..<n {
                    let v: SQLValue
                    switch sqlite3_column_type(stmt, i) {
                    case SQLITE_INTEGER: v = .int(sqlite3_column_int64(stmt, i))
                    case SQLITE_FLOAT: v = .double(sqlite3_column_double(stmt, i))
                    case SQLITE_TEXT: v = .text(sqlite3_column_text(stmt, i).map { String(cString: $0) } ?? "")
                    case SQLITE_NULL: v = .null
                    default: v = .null // BLOB：本 SDK 不存
                    }
                    values[names[Int(i)]] = v
                }
                rows.append(SQLRow(values: values))
            }
            return rows
        }
    }

    /// 在事务里执行 `body`，抛错时回滚。与 sqflite 一样用 `BEGIN IMMEDIATE`。
    func transaction<T>(_ body: () throws -> T) throws -> T {
        try execute("BEGIN IMMEDIATE")
        do {
            let r = try body()
            try execute("COMMIT")
            return r
        } catch {
            _ = try? execute("ROLLBACK")
            throw error
        }
    }

    /// `PRAGMA user_version`：库结构版本号，新库为 0。
    func userVersion() throws -> Int {
        try query("PRAGMA user_version").first?.int("user_version") ?? 0
    }

    func setUserVersion(_ v: Int) throws {
        // PRAGMA 不支持参数绑定；v 是本 SDK 的常量整数。
        try execute("PRAGMA user_version = \(v)")
    }
}
