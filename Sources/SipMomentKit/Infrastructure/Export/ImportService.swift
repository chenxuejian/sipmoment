import Foundation

// MARK: - 导入报告

public struct ImportReport: Equatable, Sendable {
    public var addedEntries: Int = 0
    public var skippedExisting: Int = 0
    public var skippedDays: Int = 0
    public var invalidEntries: Int = 0
    public var timeZoneMismatch: Int = 0
    public var affectedDates: [LocalDate] = []

    public init() {}

    public var summaryText: String {
        var parts: [String] = []
        parts.append("新增 \(addedEntries) 条")
        parts.append("跳过已存在 \(skippedExisting) 条")
        if invalidEntries > 0 { parts.append("非法 \(invalidEntries) 条") }
        if skippedDays > 0 { parts.append("跳过空日 \(skippedDays) 天") }
        if timeZoneMismatch > 0 { parts.append("时区不一致 \(timeZoneMismatch) 条（本地日期未重算）") }
        return parts.joined(separator: "，")
    }
}

// MARK: - ImportService

/// 按日期合并、只补缺失、不覆盖已有记录；幂等由 `id` 保证。
public final class ImportService {

    private let database: Database
    private let intake: IntakeRepository
    private let summaries: DaySummaryRepository
    private let events: ReminderEventRepository
    private let settingsStore: SettingsStore
    private let calendar: Calendar

    public init(database: Database,
         intake: IntakeRepository,
         summaries: DaySummaryRepository,
         events: ReminderEventRepository,
         settingsStore: SettingsStore,
         calendar: Calendar) {
        self.database = database
        self.intake = intake
        self.summaries = summaries
        self.events = events
        self.settingsStore = settingsStore
        self.calendar = calendar
    }

    // MARK: 入口

    public func importFile(at url: URL) throws -> ImportReport {
        let data = try Data(contentsOf: url)
        return try importData(data)
    }

    public func importData(_ data: Data) throws -> ImportReport {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // 先只看版本号：过高版本必须直接拒绝（T41）
        struct VersionProbe: Decodable { var schemaVersion: Int }
        let probe: VersionProbe
        do {
            probe = try decoder.decode(VersionProbe.self, from: data)
        } catch {
            throw ImportError.malformed("无法解析 JSON：\(error.localizedDescription)")
        }
        if probe.schemaVersion > ExportService.currentSchemaVersion {
            throw ExportError.unsupportedSchema(probe.schemaVersion)
        }

        let bundle: ExportBundle
        do {
            bundle = try decoder.decode(ExportBundle.self, from: data)
        } catch {
            throw ImportError.malformed("文件结构不符合预期：\(error.localizedDescription)")
        }

        return try merge(bundle)
    }

    // MARK: 合并

    private func merge(_ bundle: ExportBundle) throws -> ImportReport {
        var report = ImportReport()

        let localOffset = TimeZone.current.secondsFromGMT()
        if bundle.timeZone.secondsFromGMT != localOffset {
            report.timeZoneMismatch = bundle.counts.entries
        }

        var affected = Set<LocalDate>()

        try database.transaction {
            for day in bundle.days {
                // 冲突 C：只有汇总数字、没有 entries → 整日跳过
                if day.entries.isEmpty {
                    report.skippedDays += 1
                    continue
                }

                for dto in day.entries {
                    // 冲突 A / B：同 id 已存在（含软删除行）→ 跳过，不覆盖、不复活
                    if try intake.exists(id: dto.id) {
                        report.skippedExisting += 1
                        continue
                    }

                    guard let localDate = LocalDate(iso: dto.localDate),
                          IntakeEntry.isValidAmount(dto.amountMl) else {
                        report.invalidEntries += 1
                        continue
                    }

                    let entry = IntakeEntry(
                        id: dto.id,
                        occurredAtUTC: dto.occurredAt,
                        localDate: localDate,
                        amountMl: dto.amountMl,
                        source: EntrySource(rawValue: dto.source) ?? .importSource,
                        createdAtUTC: dto.createdAt,
                        deletedAtUTC: dto.deleted ? dto.createdAt : nil,
                        beverageType: BeverageType(rawValue: dto.beverageType) ?? .water,
                        hydrationFactor: dto.hydrationFactor,
                        externalID: dto.externalId
                    )

                    do {
                        try intake.append(entry)
                        report.addedEntries += 1
                        affected.insert(localDate)
                    } catch {
                        // CHECK 约束等：记非法，继续
                        report.invalidEntries += 1
                    }
                }
            }

            // 受影响日期重算 day_summaries
            let goal = settingsStore.settings.goal.dailyGoalMl
            let now = Date()
            for date in affected.sorted() {
                let entries = try intake.allEntries(from: date, to: date)
                let existing = try summaries.summary(on: date)
                let stats = CheckpointStats(
                    total: existing?.checkpointsTotal ?? 0,
                    completed: existing?.checkpointsCompleted ?? 0,
                    skipped: existing?.checkpointsSkipped ?? 0,
                    missed: existing?.checkpointsMissed ?? 0,
                    strictTriggered: existing?.strictTriggered ?? 0
                )
                let summary = DaySummaryBuilder.build(
                    date: date,
                    goalMl: existing?.goalMl ?? goal,
                    entries: entries,
                    stats: stats,
                    now: now
                )
                try summaries.upsert(summary)
            }

            // 审计事件
            let audit = EventRecord(
                taskID: TaskIDs.system,
                kind: "import",
                stateBefore: nil,
                stateAfter: nil,
                reason: "added=\(report.addedEntries) skipped=\(report.skippedExisting)",
                localDate: LocalDate(date: Date(), calendar: calendar),
                occurredAtUTC: Date()
            )
            try events.append(audit)
        }

        report.affectedDates = affected.sorted()
        return report
    }
}

public enum ImportError: Error, LocalizedError {
    case malformed(String)

    public var errorDescription: String? {
        switch self {
        case .malformed(let message): return message
        }
    }
}
