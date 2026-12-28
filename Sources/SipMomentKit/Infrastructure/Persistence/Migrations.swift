import Foundation

/// schema 迁移（v1 DDL 严格对齐架构 6.2）。
public enum Migrations {

    public static let currentVersion = 2
    public static let appVersion = "1.0.0"

    /// 版本 → 语句数组，按版本升序执行，整体包在一个事务里。
    public static let all: [(version: Int, statements: [String])] = [
        (1, v1Statements),
        (2, v2Statements)
    ]

    public static func migrate(_ db: Database) throws {
        try db.execute("""
        CREATE TABLE IF NOT EXISTS schema_migrations (
          version      INTEGER PRIMARY KEY,
          applied_at   TEXT NOT NULL,
          app_version  TEXT NOT NULL
        );
        """)

        let applied = Set((try db.query("SELECT version FROM schema_migrations;")).compactMap { $0.int("version") })

        for step in all where !applied.contains(step.version) {
            try db.transaction {
                for statement in step.statements {
                    try db.execute(statement)
                }
                try db.run(
                    "INSERT OR REPLACE INTO schema_migrations (version, applied_at, app_version) VALUES (?, ?, ?);",
                    [.int(step.version), .text(ISODate.string(from: Date())), .text(appVersion)]
                )
            }
        }
        db.setUserVersion(currentVersion)
    }

    // MARK: - v2

    /// v2：为「最近事件」查询补 `occurred_at_utc` 索引。
    /// 之前 `recent(limit:)` 需要全表扫描 + 临时排序；事件表增长后单次查询可达数秒，
    /// 直接卡住主线程（点击记录后的诊断刷新）。该索引让倒序取最近 N 条变为索引反向扫描。
    public static let v2Statements: [String] = [
        "CREATE INDEX IF NOT EXISTS idx_events_occurred ON reminder_events(occurred_at_utc);"
    ]

    // MARK: - v1

    public static let v1Statements: [String] = [
        """
        CREATE TABLE IF NOT EXISTS intake_entries (
          id               TEXT PRIMARY KEY,
          occurred_at_utc  TEXT NOT NULL,
          local_date       TEXT NOT NULL,
          amount_ml        INTEGER NOT NULL CHECK (amount_ml > 0 AND amount_ml <= 2000),
          source           TEXT NOT NULL DEFAULT 'quickAdd',
          created_at_utc   TEXT NOT NULL,
          updated_at_utc   TEXT NOT NULL,
          deleted_at_utc   TEXT,
          beverage_type    TEXT NOT NULL DEFAULT 'water',
          hydration_factor REAL NOT NULL DEFAULT 1.0,
          external_id      TEXT
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_intake_date ON intake_entries(local_date, occurred_at_utc) WHERE deleted_at_utc IS NULL;",
        "CREATE UNIQUE INDEX IF NOT EXISTS idx_intake_external ON intake_entries(external_id) WHERE external_id IS NOT NULL;",
        """
        CREATE TABLE IF NOT EXISTS reminder_events (
          id                TEXT PRIMARY KEY,
          checkpoint_id     TEXT,
          task_id           TEXT NOT NULL,
          kind              TEXT NOT NULL,
          state_before      TEXT,
          state_after       TEXT,
          reason            TEXT,
          local_date        TEXT NOT NULL,
          occurred_at_utc   TEXT NOT NULL,
          expected_ml       INTEGER,
          drank_ml          INTEGER,
          shortfall_ml      INTEGER,
          snooze_count      INTEGER
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_events_date ON reminder_events(local_date, occurred_at_utc);",
        "CREATE INDEX IF NOT EXISTS idx_events_checkpoint ON reminder_events(checkpoint_id, occurred_at_utc);",
        """
        CREATE TABLE IF NOT EXISTS day_summaries (
          local_date            TEXT PRIMARY KEY,
          goal_ml               INTEGER NOT NULL,
          total_ml              INTEGER NOT NULL,
          entry_count           INTEGER NOT NULL,
          achievement_rate      REAL NOT NULL,
          met_goal              INTEGER NOT NULL,
          first_entry_at_utc    TEXT,
          last_entry_at_utc     TEXT,
          checkpoints_total     INTEGER NOT NULL DEFAULT 0,
          checkpoints_completed INTEGER NOT NULL DEFAULT 0,
          checkpoints_skipped   INTEGER NOT NULL DEFAULT 0,
          checkpoints_missed    INTEGER NOT NULL DEFAULT 0,
          strict_triggered      INTEGER NOT NULL DEFAULT 0,
          computed_at_utc       TEXT NOT NULL
        );
        """,
        "CREATE INDEX IF NOT EXISTS idx_summary_met ON day_summaries(local_date, met_goal);",
        """
        CREATE TABLE IF NOT EXISTS settings (
          key             TEXT PRIMARY KEY,
          value_json      TEXT NOT NULL,
          updated_at_utc  TEXT NOT NULL
        );
        """,
        """
        CREATE TABLE IF NOT EXISTS work_schedule_overrides (
          local_date              TEXT PRIMARY KEY,
          start_minute            INTEGER,
          lunch_start_minute      INTEGER,
          afternoon_start_minute  INTEGER,
          end_minute              INTEGER,
          interval_minutes        INTEGER,
          note                    TEXT,
          created_at_utc          TEXT NOT NULL
        );
        """
    ]
}

// MARK: - 路径

/// 非沙盒标准路径：`~/Library/Application Support/SipMoment/`
public struct AppPaths {
    public let baseDirectory: URL

    public init(baseDirectory: URL) {
        self.baseDirectory = baseDirectory
    }

    public var databaseURL: URL { baseDirectory.appendingPathComponent("sipmoment.sqlite") }
    public var backupsDirectory: URL { baseDirectory.appendingPathComponent("Backups", isDirectory: true) }

    public static func standard() -> AppPaths {
        // 允许用环境变量覆盖数据目录：UI 走查/回归脚本用它做数据隔离，不触碰真实记录。
        if let override = ProcessInfo.processInfo.environment["SIPMOMENT_DATA_DIR"],
           !override.isEmpty {
            return AppPaths(baseDirectory: URL(fileURLWithPath: override, isDirectory: true))
        }
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return AppPaths(baseDirectory: support.appendingPathComponent("SipMoment", isDirectory: true))
    }

    /// 建目录并设权限 0700。
    public func prepare() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: baseDirectory.path)
        try fm.createDirectory(at: backupsDirectory, withIntermediateDirectories: true)
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: backupsDirectory.path)
    }
}
