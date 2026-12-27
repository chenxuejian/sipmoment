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

    /// 一次性配置迁移版本：2 = 默认饮水间隔 30 分钟；3 = 快捷容量 [30, 50, 100]。
    private static let currentMigrationVersion = 3

    public init(database: Database) {
        self.db = database
        self.cached = SettingsStore.load(from: database)
        migrateLegacyWaterDefaultsIfNeeded()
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
        // 快捷容量收敛为三档 30/50/100 ml：旧持久化配置（如 [250]）读时即归一。
        settings.goal.quickAddMl = ReminderConstants.quickAddAmounts
        return settings
    }

    // MARK: 一次性配置迁移

    /// v<2 → 2：将旧默认的 60 分钟饮水间隔迁移到 30 分钟；
    /// 任意旧版本 → 3：将快捷容量归一为 [30, 50, 100] 并打版本标记。
    /// 间隔迁移严格限定在 `settingsVersion < 2`，避免把 v2 之后用户主动选择的 60 分钟再次改掉；
    /// 版本标记落库后迁移不再重复执行（幂等）。
    private func migrateLegacyWaterDefaultsIfNeeded() {
        let hasPersistedRows = (try? db.query(
            "SELECT 1 AS hit FROM settings WHERE key IN ('schedule', 'goal', 'reminder') LIMIT 1;"
        ))?.isEmpty == false
        let hasGeneralRow = (try? db.query(
            "SELECT 1 AS hit FROM settings WHERE key = ?;", [.text(Key.general.rawValue)]
        ))?.isEmpty == false
        // 全新空库无需迁移（内存默认即 v3），避免初始化时向 settings 表写入多余行
        guard hasPersistedRows || hasGeneralRow else { return }
        // 旧库有分组行但缺 general 行时按版本 0 处理，不可使用新默认 3
        let storedVersion = hasGeneralRow ? cached.general.settingsVersion : 0
        // 旧库若只有部分分组行而缺 general，同样视为需要迁移
        let needsMigration = storedVersion < Self.currentMigrationVersion
            || (hasPersistedRows && !hasGeneralRow)
        guard needsMigration else { return }

        var migrated = cached
        if hasPersistedRows, storedVersion < 2 {
            if migrated.schedule.intervalMinutes == 60 {
                migrated.schedule.intervalMinutes = 30
            }
            if var water = migrated.reminder.taskConfigs[TaskIDs.water], water.intervalMinutes == 60 {
                water.intervalMinutes = 30
                migrated.reminder.taskConfigs[TaskIDs.water] = water
            }
        }
        migrated.goal.quickAddMl = ReminderConstants.quickAddAmounts
        migrated.general.settingsVersion = Self.currentMigrationVersion

        let now = ISODate.string(from: Date())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            try db.transaction {
                func write<T: Encodable>(_ key: Key, _ value: T) throws {
                    let json = String(decoding: try encoder.encode(value), as: UTF8.self)
                    try db.run("""
                    INSERT INTO settings (key, value_json, updated_at_utc) VALUES (?, ?, ?)
                    ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json,
                                                   updated_at_utc = excluded.updated_at_utc;
                    """, [.text(key.rawValue), .text(json), .text(now)])
                }
                if hasPersistedRows {
                    try write(.schedule, migrated.schedule)
                    try write(.goal, migrated.goal)
                    try write(.reminder, migrated.reminder)
                }
                try write(.general, migrated.general)
            }
            cached = migrated
        } catch {
            cached = migrated
        }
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
