import Foundation
import SQLite3

// MARK: - 错误

public enum DatabaseError: Error, LocalizedError {
    case open(String)
    case prepare(String)
    case execution(String)
    case corrupt(String)

    public var errorDescription: String? {
        switch self {
        case .open(let m): return "打开数据库失败：\(m)"
        case .prepare(let m): return "SQL 预处理失败：\(m)"
        case .execution(let m): return "SQL 执行失败：\(m)"
        case .corrupt(let m): return "数据库损坏：\(m)"
        }
    }
}

// MARK: - 值

public enum SQLValue: Equatable {
    case null
    case int(Int)
    case double(Double)
    case text(String)

    public static func opt(_ value: String?) -> SQLValue {
        guard let value = value else { return .null }
        return .text(value)
    }

    public static func opt(_ value: Int?) -> SQLValue {
        guard let value = value else { return .null }
        return .int(value)
    }

    public static func opt(_ value: Double?) -> SQLValue {
        guard let value = value else { return .null }
        return .double(value)
    }

    public static func opt(_ value: Date?) -> SQLValue {
        guard let value = value else { return .null }
        return .text(ISODate.string(from: value))
    }

    public static func bool(_ value: Bool) -> SQLValue {
        .int(value ? 1 : 0)
    }
}

/// 一行结果（列名 → 值）。列数少、查询简单，字典足够。
public struct Row {
    private let columns: [String: SQLValue]

    public init(_ columns: [String: SQLValue]) {
        self.columns = columns
    }

    public func int(_ key: String) -> Int? {
        switch columns[key] {
        case .int(let v)?: return v
        case .double(let v)?: return Int(v)
        default: return nil
        }
    }

    public func double(_ key: String) -> Double? {
        switch columns[key] {
        case .double(let v)?: return v
        case .int(let v)?: return Double(v)
        default: return nil
        }
    }

    public func string(_ key: String) -> String? {
        if case .text(let v)? = columns[key] { return v }
        return nil
    }

    public func bool(_ key: String) -> Bool {
        (int(key) ?? 0) != 0
    }

    public func date(_ key: String) -> Date? {
        guard let s = string(key) else { return nil }
        return ISODate.date(from: s)
    }
}

// MARK: - Database

private let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// sqlite3 的薄封装：prepare / bind / step / 事务。
/// 单进程、单写者，用递归锁保证嵌套调用安全。
public final class Database: @unchecked Sendable {

    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()
    private var transactionDepth = 0

    /// 打开（或创建）磁盘数据库。
    public init(path: String) throws {
        var h: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(path, &h, flags, nil)
        guard rc == SQLITE_OK, let opened = h else {
            let message = h.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 rc=\(rc)"
            if let h = h { sqlite3_close(h) }
            throw DatabaseError.open(message)
        }
        self.handle = opened
        try configure()
        try restrictFilePermissions(path: path)
    }

    /// 内存数据库（测试用）。
    public init(inMemory: Bool) throws {
        var h: OpaquePointer?
        let rc = sqlite3_open_v2(":memory:", &h, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil)
        guard rc == SQLITE_OK, let opened = h else {
            let message = h.map { String(cString: sqlite3_errmsg($0)) } ?? "sqlite3_open_v2 rc=\(rc)"
            if let h = h { sqlite3_close(h) }
            throw DatabaseError.open(message)
        }
        self.handle = opened
        try configure()
    }

    deinit {
        if let handle = handle {
            sqlite3_close_v2(handle)
        }
    }

    private func configure() throws {
        // journal_mode 不能在事务里改，先执行
        try execute("PRAGMA journal_mode = WAL;")
        try execute("PRAGMA synchronous = NORMAL;")
        try execute("PRAGMA foreign_keys = ON;")
    }

    /// 文件权限 0600（P0-12 / 6.1）
    private func restrictFilePermissions(path: String) throws {
        guard !path.isEmpty, path != ":memory:" else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
    }

    // MARK: 基础执行

    public func execute(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard let handle = handle else { throw DatabaseError.open("数据库已关闭") }
        var errorPointer: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(handle, sql, nil, nil, &errorPointer)
        if rc != SQLITE_OK {
            let message = errorPointer.map { String(cString: $0) } ?? "sqlite3_exec rc=\(rc)"
            if let pointer = errorPointer { sqlite3_free(pointer) }
            throw DatabaseError.execution(message)
        }
    }

    /// 执行一条带参数的语句（不关心结果集）。
    public func run(_ sql: String, _ binds: [SQLValue] = []) throws {
        _ = try query(sql, binds)
    }

    /// 查询并返回全部行。
    public func query(_ sql: String, _ binds: [SQLValue] = []) throws -> [Row] {
        lock.lock()
        defer { lock.unlock() }
        guard let handle = handle else { throw DatabaseError.open("数据库已关闭") }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK,
              let stmt = statement else {
            let message = String(cString: sqlite3_errmsg(handle))
            if let statement = statement { sqlite3_finalize(statement) }
            throw DatabaseError.prepare(message)
        }
        defer { sqlite3_finalize(stmt) }

        try bind(stmt, binds, handle: handle)

        var rows: [Row] = []
        let columnCount = sqlite3_column_count(stmt)

        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                var dict: [String: SQLValue] = [:]
                for index in 0..<columnCount {
                    let name = String(cString: sqlite3_column_name(stmt, index))
                    switch sqlite3_column_type(stmt, index) {
                    case SQLITE_INTEGER:
                        dict[name] = .int(Int(sqlite3_column_int64(stmt, index)))
                    case SQLITE_FLOAT:
                        dict[name] = .double(sqlite3_column_double(stmt, index))
                    case SQLITE_TEXT:
                        if let text = sqlite3_column_text(stmt, index) {
                            dict[name] = .text(String(cString: text))
                        } else {
                            dict[name] = .null
                        }
                    default:
                        dict[name] = .null
                    }
                }
                rows.append(Row(dict))
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw DatabaseError.execution(String(cString: sqlite3_errmsg(handle)))
            }
        }
        return rows
    }

    private func bind(_ stmt: OpaquePointer, _ binds: [SQLValue], handle: OpaquePointer) throws {
        for (index, value) in binds.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case .null:
                sqlite3_bind_null(stmt, position)
            case .int(let v):
                sqlite3_bind_int64(stmt, position, Int64(v))
            case .double(let v):
                sqlite3_bind_double(stmt, position, v)
            case .text(let v):
                sqlite3_bind_text(stmt, position, v, -1, sqliteTransient)
            }
        }
    }

    // MARK: 事务

    /// 支持嵌套（内层用 SAVEPOINT）。整体失败回滚。
    @discardableResult
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }

        if transactionDepth > 0 {
            let savepoint = "sp_\(transactionDepth)"
            try execute("SAVEPOINT \(savepoint)")
            transactionDepth += 1
            do {
                let result = try body()
                transactionDepth -= 1
                try execute("RELEASE SAVEPOINT \(savepoint)")
                return result
            } catch {
                transactionDepth -= 1
                try? execute("ROLLBACK TO SAVEPOINT \(savepoint)")
                try? execute("RELEASE SAVEPOINT \(savepoint)")
                throw error
            }
        }

        try execute("BEGIN IMMEDIATE")
        transactionDepth = 1
        do {
            let result = try body()
            transactionDepth = 0
            try execute("COMMIT")
            return result
        } catch {
            transactionDepth = 0
            try? execute("ROLLBACK")
            throw error
        }
    }

    // MARK: 诊断

    public var userVersion: Int {
        (try? query("PRAGMA user_version;").first?.int("user_version")) ?? 0
    }

    public func setUserVersion(_ version: Int) {
        try? execute("PRAGMA user_version = \(version);")
    }

    /// `page_count × page_size`
    public func sizeInBytes() -> Int {
        let pageCount = (try? query("PRAGMA page_count;").first?.int("page_count")) ?? 0
        let pageSize = (try? query("PRAGMA page_size;").first?.int("page_size")) ?? 0
        return pageCount * pageSize
    }

    public func freelistCount() -> Int {
        (try? query("PRAGMA freelist_count;").first?.int("freelist_count")) ?? 0
    }

    public func quickCheck() -> Bool {
        guard let rows = try? query("PRAGMA quick_check;") else { return false }
        guard let first = rows.first else { return false }
        return first.string("quick_check") == "ok"
    }

    public func incrementalVacuum() {
        try? execute("PRAGMA incremental_vacuum;")
    }

    /// `VACUUM INTO`（SQLite 3.27+）。目标文件必须不存在。
    public func vacuumInto(path: String) throws {
        try execute("VACUUM INTO '\(path.replacingOccurrences(of: "'", with: "''"))';")
    }
}
