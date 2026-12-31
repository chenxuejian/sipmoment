import Foundation

public protocol ReminderEventRepository: AnyObject {
    func append(_ record: EventRecord) throws
    func events(on date: LocalDate) throws -> [EventRecord]
    func recent(limit: Int) throws -> [EventRecord]
    func count() throws -> Int
    func deleteAll() throws
    func deleteEvents(olderThan date: LocalDate) throws -> Int
    func strictEscalationCount(on date: LocalDate) throws -> Int
    func consecutiveLongPressSkips(on date: LocalDate) throws -> Int
}

public final class SQLiteReminderEventRepository: ReminderEventRepository {

    private let db: Database

    public init(database: Database) {
        self.db = database
    }

    private static let columns = """
    id, checkpoint_id, task_id, kind, state_before, state_after, reason, local_date,
    occurred_at_utc, expected_ml, drank_ml, shortfall_ml, snooze_count
    """

    public func append(_ record: EventRecord) throws {
        try db.run("""
        INSERT INTO reminder_events (\(Self.columns))
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """, [
            .text(record.id),
            .opt(record.checkpointID),
            .text(record.taskID),
            .text(record.kind),
            .opt(record.stateBefore),
            .opt(record.stateAfter),
            .opt(record.reason),
            .text(record.localDate.iso),
            .text(ISODate.string(from: record.occurredAtUTC)),
            .opt(record.expectedMl),
            .opt(record.drankMl),
            .opt(record.shortfallMl),
            .opt(record.snoozeCount)
        ])
    }

    public func events(on date: LocalDate) throws -> [EventRecord] {
        try db.query("""
        SELECT \(Self.columns) FROM reminder_events
        WHERE local_date = ? ORDER BY occurred_at_utc ASC, rowid ASC;
        """, [.text(date.iso)]).compactMap(Self.mapRow)
    }

    public func recent(limit: Int) throws -> [EventRecord] {
        try db.query("""
        SELECT \(Self.columns) FROM reminder_events
        ORDER BY occurred_at_utc DESC, rowid DESC LIMIT ?;
        """, [.int(max(1, limit))]).compactMap(Self.mapRow)
    }

    public func count() throws -> Int {
        try db.query("SELECT COUNT(*) AS c FROM reminder_events;").first?.int("c") ?? 0
    }

    public func deleteAll() throws {
        try db.run("DELETE FROM reminder_events;")
    }

    public func deleteEvents(olderThan date: LocalDate) throws -> Int {
        let before = try db.query("SELECT COUNT(*) AS c FROM reminder_events WHERE local_date < ?;", [.text(date.iso)])
            .first?.int("c") ?? 0
        try db.run("DELETE FROM reminder_events WHERE local_date < ?;", [.text(date.iso)])
        return before
    }

    /// 当日强弹窗次数（按「弹窗」计数，供 `strictDailyCap` 每日上限与重启恢复使用）。
    ///
    /// 一次合并弹窗会为组内每个条目各写一条 `escalated` 事件（同一 `occurred_at_utc`），
    /// 必须按时间戳去重，否则 3 项聚合弹窗会被算成 3 次、半上午就打满 8 次上限；
    /// 同时排除开发预览写入的 `reason = devPreview` 事件（开发阶段测试不计入正式额度）。
    public func strictEscalationCount(on date: LocalDate) throws -> Int {
        try db.query("""
        SELECT COUNT(DISTINCT occurred_at_utc) AS c FROM reminder_events
        WHERE local_date = ? AND kind = 'escalated'
          AND COALESCE(reason, '') != ?;
        """, [.text(date.iso), .text(DevPreview.escalatedEventReason)]).first?.int("c") ?? 0
    }

    /// 当日**连续的**「长按退出」次数（用于降级判断，B12）。
    /// 只看 skipped 事件序列，取头部连续为 longPressExit 的条数。
    public func consecutiveLongPressSkips(on date: LocalDate) throws -> Int {
        let rows = try db.query("""
        SELECT reason FROM reminder_events
        WHERE local_date = ? AND kind = 'skipped'
        ORDER BY occurred_at_utc DESC, rowid DESC;
        """, [.text(date.iso)])
        var consecutive = 0
        for row in rows {
            let reason = row.string("reason") ?? ""
            if reason == SkipReason.longPressExit.rawValue {
                consecutive += 1
            } else {
                break
            }
        }
        return consecutive
    }

    static func mapRow(_ row: Row) -> EventRecord? {
        guard let id = row.string("id"),
              let kind = row.string("kind"),
              let dateString = row.string("local_date"),
              let localDate = LocalDate(iso: dateString),
              let occurred = row.date("occurred_at_utc") else { return nil }

        return EventRecord(
            id: id,
            checkpointID: row.string("checkpoint_id"),
            taskID: row.string("task_id") ?? TaskIDs.water,
            kind: kind,
            stateBefore: row.string("state_before"),
            stateAfter: row.string("state_after"),
            reason: row.string("reason"),
            localDate: localDate,
            occurredAtUTC: occurred,
            expectedMl: row.int("expected_ml"),
            drankMl: row.int("drank_ml"),
            shortfallMl: row.int("shortfall_ml"),
            snoozeCount: row.int("snooze_count")
        )
    }
}
