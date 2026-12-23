import Foundation

// MARK: - 日汇总（物化表行）

public struct DaySummary: Codable, Equatable, Sendable {
    public var localDate: LocalDate
    /// 该日结束时生效的目标（快照口径，历史日不随目标修改重算 —— D5/Q9）
    public var goalMl: Int
    public var totalMl: Int
    public var entryCount: Int
    public var achievementRate: Double
    public var metGoal: Bool
    public var firstEntryAtUTC: Date?
    public var lastEntryAtUTC: Date?
    public var checkpointsTotal: Int
    public var checkpointsCompleted: Int
    public var checkpointsSkipped: Int
    public var checkpointsMissed: Int
    public var strictTriggered: Int
    public var computedAtUTC: Date

    public init(localDate: LocalDate,
         goalMl: Int,
         totalMl: Int = 0,
         entryCount: Int = 0,
         achievementRate: Double = 0,
         metGoal: Bool = false,
         firstEntryAtUTC: Date? = nil,
         lastEntryAtUTC: Date? = nil,
         checkpointsTotal: Int = 0,
         checkpointsCompleted: Int = 0,
         checkpointsSkipped: Int = 0,
         checkpointsMissed: Int = 0,
         strictTriggered: Int = 0,
         computedAtUTC: Date = Date()) {
        self.localDate = localDate
        self.goalMl = goalMl
        self.totalMl = totalMl
        self.entryCount = entryCount
        self.achievementRate = achievementRate
        self.metGoal = metGoal
        self.firstEntryAtUTC = firstEntryAtUTC
        self.lastEntryAtUTC = lastEntryAtUTC
        self.checkpointsTotal = checkpointsTotal
        self.checkpointsCompleted = checkpointsCompleted
        self.checkpointsSkipped = checkpointsSkipped
        self.checkpointsMissed = checkpointsMissed
        self.strictTriggered = strictTriggered
        self.computedAtUTC = computedAtUTC
    }
}

/// 检查点统计（用于日汇总）。
public struct CheckpointStats: Equatable, Sendable {
    public var total: Int = 0
    public var completed: Int = 0
    public var skipped: Int = 0
    public var missed: Int = 0
    public var strictTriggered: Int = 0

    public init(total: Int = 0, completed: Int = 0, skipped: Int = 0, missed: Int = 0, strictTriggered: Int = 0) {
        self.total = total
        self.completed = completed
        self.skipped = skipped
        self.missed = missed
        self.strictTriggered = strictTriggered
    }
}

/// 纯函数：由当日记录 + 目标 + 检查点统计构造日汇总。
public enum DaySummaryBuilder {
    public static func build(date: LocalDate,
                      goalMl: Int,
                      entries: [IntakeEntry],
                      stats: CheckpointStats,
                      now: Date) -> DaySummary {
        let active = entries.filter { !$0.isDeleted }
        let total = active.reduce(0) { $0 + $1.amountMl }
        let rate = goalMl > 0 ? Double(total) / Double(goalMl) : 0
        let sorted = active.sorted { $0.occurredAtUTC < $1.occurredAtUTC }
        return DaySummary(
            localDate: date,
            goalMl: goalMl,
            totalMl: total,
            entryCount: active.count,
            achievementRate: rate,
            metGoal: goalMl > 0 && total >= goalMl,
            firstEntryAtUTC: sorted.first?.occurredAtUTC,
            lastEntryAtUTC: sorted.last?.occurredAtUTC,
            checkpointsTotal: stats.total,
            checkpointsCompleted: stats.completed,
            checkpointsSkipped: stats.skipped,
            checkpointsMissed: stats.missed,
            strictTriggered: stats.strictTriggered,
            computedAtUTC: now
        )
    }
}

// MARK: - Repository

public protocol DaySummaryRepository: AnyObject {
    func upsert(_ summary: DaySummary) throws
    func summary(on date: LocalDate) throws -> DaySummary?
    func summaries(from: LocalDate, to: LocalDate) throws -> [DaySummary]
    func delete(on date: LocalDate) throws
    func deleteAll() throws
    func count() throws -> Int
}

public final class SQLiteDaySummaryRepository: DaySummaryRepository {

    private let db: Database

    public init(database: Database) {
        self.db = database
    }

    public func upsert(_ summary: DaySummary) throws {
        try db.run("""
        INSERT INTO day_summaries (
          local_date, goal_ml, total_ml, entry_count, achievement_rate, met_goal,
          first_entry_at_utc, last_entry_at_utc, checkpoints_total, checkpoints_completed,
          checkpoints_skipped, checkpoints_missed, strict_triggered, computed_at_utc
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(local_date) DO UPDATE SET
          goal_ml = excluded.goal_ml,
          total_ml = excluded.total_ml,
          entry_count = excluded.entry_count,
          achievement_rate = excluded.achievement_rate,
          met_goal = excluded.met_goal,
          first_entry_at_utc = excluded.first_entry_at_utc,
          last_entry_at_utc = excluded.last_entry_at_utc,
          checkpoints_total = excluded.checkpoints_total,
          checkpoints_completed = excluded.checkpoints_completed,
          checkpoints_skipped = excluded.checkpoints_skipped,
          checkpoints_missed = excluded.checkpoints_missed,
          strict_triggered = excluded.strict_triggered,
          computed_at_utc = excluded.computed_at_utc;
        """, [
            .text(summary.localDate.iso),
            .int(summary.goalMl),
            .int(summary.totalMl),
            .int(summary.entryCount),
            .double(summary.achievementRate),
            .bool(summary.metGoal),
            .opt(summary.firstEntryAtUTC),
            .opt(summary.lastEntryAtUTC),
            .int(summary.checkpointsTotal),
            .int(summary.checkpointsCompleted),
            .int(summary.checkpointsSkipped),
            .int(summary.checkpointsMissed),
            .int(summary.strictTriggered),
            .text(ISODate.string(from: summary.computedAtUTC))
        ])
    }

    public func summary(on date: LocalDate) throws -> DaySummary? {
        try db.query("SELECT * FROM day_summaries WHERE local_date = ?;", [.text(date.iso)])
            .compactMap(Self.mapRow).first
    }

    public func summaries(from: LocalDate, to: LocalDate) throws -> [DaySummary] {
        try db.query("""
        SELECT * FROM day_summaries WHERE local_date >= ? AND local_date <= ?
        ORDER BY local_date ASC;
        """, [.text(from.iso), .text(to.iso)]).compactMap(Self.mapRow)
    }

    public func delete(on date: LocalDate) throws {
        try db.run("DELETE FROM day_summaries WHERE local_date = ?;", [.text(date.iso)])
    }

    public func deleteAll() throws {
        try db.run("DELETE FROM day_summaries;")
    }

    public func count() throws -> Int {
        try db.query("SELECT COUNT(*) AS c FROM day_summaries;").first?.int("c") ?? 0
    }

    static func mapRow(_ row: Row) -> DaySummary? {
        guard let dateString = row.string("local_date"),
              let localDate = LocalDate(iso: dateString) else { return nil }
        return DaySummary(
            localDate: localDate,
            goalMl: row.int("goal_ml") ?? 0,
            totalMl: row.int("total_ml") ?? 0,
            entryCount: row.int("entry_count") ?? 0,
            achievementRate: row.double("achievement_rate") ?? 0,
            metGoal: row.bool("met_goal"),
            firstEntryAtUTC: row.date("first_entry_at_utc"),
            lastEntryAtUTC: row.date("last_entry_at_utc"),
            checkpointsTotal: row.int("checkpoints_total") ?? 0,
            checkpointsCompleted: row.int("checkpoints_completed") ?? 0,
            checkpointsSkipped: row.int("checkpoints_skipped") ?? 0,
            checkpointsMissed: row.int("checkpoints_missed") ?? 0,
            strictTriggered: row.int("strict_triggered") ?? 0,
            computedAtUTC: row.date("computed_at_utc") ?? Date(timeIntervalSince1970: 0)
        )
    }
}
