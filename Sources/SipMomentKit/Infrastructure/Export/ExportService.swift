import Foundation

// MARK: - 导出 Schema（对齐架构 6.3）

struct ExportAppInfo: Codable {
    var name: String
    var version: String
    var build: String
}

struct ExportTimeZone: Codable {
    var identifier: String
    var secondsFromGMT: Int
}

struct ExportCounts: Codable {
    var days: Int
    var entries: Int
}

struct ExportEntry: Codable {
    var id: String
    var occurredAt: Date
    var localDate: String
    var amountMl: Int
    var source: String
    var beverageType: String
    var hydrationFactor: Double
    var externalId: String?
    var deleted: Bool
    var createdAt: Date
}

struct ExportDay: Codable {
    var localDate: String
    var goalMl: Int
    var totalMl: Int
    var entries: [ExportEntry]
}

struct ExportOverride: Codable {
    var localDate: String
    var endMinute: Int?
    var note: String?
}

struct ExportBundle: Codable {
    var schemaVersion: Int
    var app: ExportAppInfo
    var exportedAt: Date
    var timeZone: ExportTimeZone
    var counts: ExportCounts
    var settings: AppSettings
    var days: [ExportDay]
    var scheduleOverrides: [ExportOverride]
    var reminderEvents: [ExportEvent]?
}

struct ExportEvent: Codable {
    var id: String
    var checkpointId: String?
    var taskId: String
    var kind: String
    var stateBefore: String?
    var stateAfter: String?
    var reason: String?
    var localDate: String
    var occurredAt: Date
    var expectedMl: Int?
    var drankMl: Int?
    var shortfallMl: Int?
    var snoozeCount: Int?
}

// MARK: - ExportService

final class ExportService {

    static let currentSchemaVersion = 1

    private let intake: IntakeRepository
    private let summaries: DaySummaryRepository
    private let events: ReminderEventRepository
    private let settingsStore: SettingsStore
    private let calendar: Calendar

    init(intake: IntakeRepository,
         summaries: DaySummaryRepository,
         events: ReminderEventRepository,
         settingsStore: SettingsStore,
         calendar: Calendar) {
        self.intake = intake
        self.summaries = summaries
        self.events = events
        self.settingsStore = settingsStore
        self.calendar = calendar
    }

    // MARK: JSON

    func buildBundle(from: LocalDate, to: LocalDate, includeEvents: Bool = false) throws -> ExportBundle {
        let allEntries = try intake.allEntries(from: from, to: to)

        let grouped = Dictionary(grouping: allEntries) { $0.localDate }
        let summaryMap = Dictionary(uniqueKeysWithValues: (try summaries.summaries(from: from, to: to)).map { ($0.localDate, $0) })
        let goal = settingsStore.settings.goal.dailyGoalMl

        let days: [ExportDay] = grouped.keys.sorted().map { date in
            let entries = grouped[date] ?? []
            let active = entries.filter { !$0.isDeleted }
            let total = active.reduce(0) { $0 + $1.amountMl }
            return ExportDay(
                localDate: date.iso,
                goalMl: summaryMap[date]?.goalMl ?? goal,
                totalMl: summaryMap[date]?.totalMl ?? total,
                entries: entries.map { entry in
                    ExportEntry(
                        id: entry.id,
                        occurredAt: entry.occurredAtUTC,
                        localDate: entry.localDate.iso,
                        amountMl: entry.amountMl,
                        source: entry.source.rawValue,
                        beverageType: entry.beverageType.rawValue,
                        hydrationFactor: entry.hydrationFactor,
                        externalId: entry.externalID,
                        deleted: entry.isDeleted,
                        createdAt: entry.createdAtUTC
                    )
                }
            )
        }

        var eventDTOs: [ExportEvent]? = nil
        if includeEvents {
            var collected: [ExportEvent] = []
            var cursor = from
            while cursor <= to {
                for record in try events.events(on: cursor) {
                    collected.append(ExportEvent(
                        id: record.id,
                        checkpointId: record.checkpointID,
                        taskId: record.taskID,
                        kind: record.kind,
                        stateBefore: record.stateBefore,
                        stateAfter: record.stateAfter,
                        reason: record.reason,
                        localDate: record.localDate.iso,
                        occurredAt: record.occurredAtUTC,
                        expectedMl: record.expectedMl,
                        drankMl: record.drankMl,
                        shortfallMl: record.shortfallMl,
                        snoozeCount: record.snoozeCount
                    ))
                }
                cursor = cursor.nextDay(in: calendar)
            }
            eventDTOs = collected
        }

        let bundle = ExportBundle(
            schemaVersion: ExportService.currentSchemaVersion,
            app: ExportAppInfo(name: "SipMoment", version: "1.0.0", build: "1"),
            exportedAt: Date(),
            timeZone: ExportTimeZone(identifier: TimeZone.current.identifier,
                                     secondsFromGMT: TimeZone.current.secondsFromGMT()),
            counts: ExportCounts(days: days.count, entries: allEntries.count),
            settings: settingsStore.settings,
            days: days,
            scheduleOverrides: [],
            reminderEvents: eventDTOs
        )
        return bundle
    }

    func encodeJSON(from: LocalDate, to: LocalDate, includeEvents: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(try buildBundle(from: from, to: to, includeEvents: includeEvents))
    }

    @discardableResult
    func writeJSON(from: LocalDate, to: LocalDate, includeEvents: Bool = false, to url: URL) throws -> Int {
        let data = try encodeJSON(from: from, to: to, includeEvents: includeEvents)
        try FileWriter.atomicWrite(data: data, to: url)
        return data.count
    }

    // MARK: CSV（按日汇总）

    func csvString(from: LocalDate, to: LocalDate) throws -> String {
        let rows = try summaries.summaries(from: from, to: to)
        var lines: [String] = []
        lines.append("localDate,goalMl,totalMl,achievementRatePct,entryCount,metGoal,checkpointsTotal,checkpointsCompleted,checkpointsSkipped,checkpointsMissed,strictTriggered")
        for row in rows {
            let pct = String(format: "%.1f", row.achievementRate * 100)
            let fields: [String] = [
                row.localDate.iso,
                "\(row.goalMl)",
                "\(row.totalMl)",
                pct,
                "\(row.entryCount)",
                row.metGoal ? "1" : "0",
                "\(row.checkpointsTotal)",
                "\(row.checkpointsCompleted)",
                "\(row.checkpointsSkipped)",
                "\(row.checkpointsMissed)",
                "\(row.strictTriggered)"
            ]
            lines.append(fields.joined(separator: ","))
        }
        // UTF-8 带 BOM + CRLF（Excel 直接打开不乱码）
        return "\u{FEFF}" + lines.joined(separator: "\r\n") + "\r\n"
    }

    func writeCSV(from: LocalDate, to: LocalDate, to url: URL) throws {
        let csv = try csvString(from: from, to: to)
        guard let data = csv.data(using: .utf8) else {
            throw ExportError.encodingFailed
        }
        try FileWriter.atomicWrite(data: data, to: url)
    }
}

enum ExportError: Error, LocalizedError {
    case encodingFailed
    case unsupportedSchema(Int)

    var errorDescription: String? {
        switch self {
        case .encodingFailed: return "导出编码失败"
        case .unsupportedSchema(let version): return "文件来自更新版本（schema v\(version)），请升级应用"
        }
    }
}

// MARK: - 原子写盘

enum FileWriter {
    /// 临时文件 + 原子替换（不静默写盘：路径由调用方通过系统文件选择器给出）。
    static func atomicWrite(data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        let temp = directory.appendingPathComponent(".sipmoment-\(UUID().uuidString).tmp")
        try data.write(to: temp, options: .atomic)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: temp)
        } else {
            try fm.moveItem(at: temp, to: url)
        }
    }
}
