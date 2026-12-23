import Foundation

/// 分组 JSON 持久化（`settings` 表）。写入前必须过 `SettingsValidator`。
public final class SettingsStore {

    private let db: Database
    private var cached: AppSettings
    private var continuations: [UUID: AsyncStream<AppSettings>.Continuation] = [:]

    private enum Key: String, CaseIterable {
        case schedule
        case goal
        case reminder
        case quiet
        case general
        case pause
    }

    public init(database: Database) {
        self.db = database
        self.cached = SettingsStore.load(from: database)
    }

    // MARK: 读

    public var settings: AppSettings { cached }

    public func current() -> AppSettings { cached }

    // MARK: 写

    /// 校验失败时抛错且不落库。
    @discardableResult
    public func update(_ newSettings: AppSettings) throws -> AppSettings {
        let errors = SettingsValidator.validate(newSettings)
        guard errors.isEmpty else {
            throw SettingsError.invalid(errors)
        }
        try persist(newSettings)
        cached = newSettings
        broadcast(newSettings)
        return newSettings
    }

    /// 内部使用：跳过校验（例如只更新暂停时间戳）。
    public func updateUnvalidated(_ transform: (inout AppSettings) -> Void) throws {
        var copy = cached
        transform(&copy)
        try persist(copy)
        cached = copy
        broadcast(copy)
    }

    // MARK: 变更流

    func changes() -> AsyncStream<AppSettings> {
        let id = UUID()
        return AsyncStream { continuation in
            continuations[id] = continuation
            continuation.yield(cached)
            continuation.onTermination = { [weak self] _ in
                self?.continuations.removeValue(forKey: id)
            }
        }
    }

    private func broadcast(_ value: AppSettings) {
        for continuation in continuations.values {
            continuation.yield(value)
        }
    }

    // MARK: 落盘

    private func persist(_ settings: AppSettings) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let now = ISODate.string(from: Date())

        try db.transaction {
            func write<T: Encodable>(_ key: Key, _ value: T) throws {
                let data = try encoder.encode(value)
                let json = String(decoding: data, as: UTF8.self)
                try db.run("""
                INSERT INTO settings (key, value_json, updated_at_utc) VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json,
                                               updated_at_utc = excluded.updated_at_utc;
                """, [.text(key.rawValue), .text(json), .text(now)])
            }
            try write(.schedule, settings.schedule)
            try write(.goal, settings.goal)
            try write(.reminder, settings.reminder)
            try write(.quiet, settings.quiet)
            try write(.general, settings.general)
            try write(.pause, settings.pause)
        }
    }

    // MARK: 载入

    private static func load(from db: Database) -> AppSettings {
        var settings = AppSettings()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        func read<T: Decodable>(_ key: Key, _ type: T.Type) -> T? {
            guard let rows = try? db.query("SELECT value_json FROM settings WHERE key = ?;", [.text(key.rawValue)]),
                  let json = rows.first?.string("value_json"),
                  let data = json.data(using: .utf8) else { return nil }
            return try? decoder.decode(T.self, from: data)
        }

        if let value = read(.schedule, WorkSchedule.self) { settings.schedule = value }
        if let value = read(.goal, GoalSettings.self) { settings.goal = value }
        if let value = read(.reminder, ReminderSettings.self) { settings.reminder = value }
        if let value = read(.quiet, QuietSettings.self) { settings.quiet = value }
        if let value = read(.general, GeneralSettings.self) { settings.general = value }
        if let value = read(.pause, PauseSettings.self) { settings.pause = value }

        // 兜底：白名单为空时给默认值（首次启动）
        if settings.quiet.meetingWhitelist.isEmpty {
            settings.quiet.meetingWhitelist = QuietSettings.fallbackWhitelist
        }
        return settings
    }
}

public enum SettingsError: Error, LocalizedError {
    case invalid([SettingsField: String])

    public var errorDescription: String? {
        switch self {
        case .invalid(let errors):
            let first = errors.sorted { $0.key.rawValue < $1.key.rawValue }.first
            return first.map { "\($0.key.displayName)：\($0.value)" } ?? "设置校验失败"
        }
    }
}
