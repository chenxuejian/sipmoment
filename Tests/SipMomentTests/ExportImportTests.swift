import Foundation
import SipMomentKit

enum ExportImportTests {
    private static let cal = Calendar.sipMoment

    // MARK: - 辅助

    private struct Env {
        let db: Database
        let paths: AppPaths
        let tmp: URL
        let intake: SQLiteIntakeRepository
        let summaries: SQLiteDaySummaryRepository
        let events: SQLiteReminderEventRepository
        let settings: SettingsStore
        let export: ExportService
        let importService: ImportService
        let backup: BackupService
    }

    private static func makeEnv() throws -> Env {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sipmoment-test-\(UUID().uuidString)")
        let paths = AppPaths(baseDirectory: tmp)
        try paths.prepare()
        let db = try Database(path: paths.databaseURL.path)
        try Migrations.migrate(db)
        let intake = SQLiteIntakeRepository(database: db)
        let summaries = SQLiteDaySummaryRepository(database: db)
        let events = SQLiteReminderEventRepository(database: db)
        let settings = SettingsStore(database: db)
        let export = ExportService(intake: intake, summaries: summaries, events: events,
                                   settingsStore: settings, calendar: cal)
        let importService = ImportService(database: db, intake: intake, summaries: summaries,
                                          events: events, settingsStore: settings, calendar: cal)
        let backup = BackupService(database: db, paths: paths, calendar: cal)
        return Env(db: db, paths: paths, tmp: tmp, intake: intake, summaries: summaries,
                   events: events, settings: settings, export: export,
                   importService: importService, backup: backup)
    }

    private static func day(_ y: Int, _ m: Int, _ d: Int) -> LocalDate {
        LocalDate(year: y, month: m, day: d)
    }

    private static func date(on d: LocalDate, minute: Int) -> Date {
        cal.date(on: d, minuteOfDay: minute)
    }

    private static func makeEntry(id: String,
                                  on d: LocalDate,
                                  minute: Int = 600,
                                  amount: Int = 250,
                                  source: EntrySource = .quickAdd,
                                  deletedAt: Date? = nil) -> IntakeEntry {
        let at = cal.date(on: d, minuteOfDay: minute)
        return IntakeEntry(id: id,
                           occurredAtUTC: at,
                           localDate: d,
                           amountMl: amount,
                           source: source,
                           createdAtUTC: at,
                           deletedAtUTC: deletedAt)
    }

    private static func makeEvent(id: String,
                                  checkpointID: String,
                                  kind: String,
                                  on d: LocalDate,
                                  minute: Int,
                                  reason: String? = nil,
                                  expectedMl: Int? = nil,
                                  drankMl: Int? = nil,
                                  shortfallMl: Int? = nil,
                                  snoozeCount: Int? = nil) -> EventRecord {
        EventRecord(id: id,
                    checkpointID: checkpointID,
                    taskID: TaskIDs.water,
                    kind: kind,
                    stateBefore: nil,
                    stateAfter: nil,
                    reason: reason,
                    localDate: d,
                    occurredAtUTC: cal.date(on: d, minuteOfDay: minute),
                    expectedMl: expectedMl,
                    drankMl: drankMl,
                    shortfallMl: shortfallMl,
                    snoozeCount: snoozeCount)
    }

    /// 导出一份三天数据的 JSON（d1 两条、d2 一条、d3 一条）。
    private static func seedAndExport(_ env: Env) throws -> (d1: LocalDate, d2: LocalDate, d3: LocalDate, data: Data) {
        let d1 = day(2024, 1, 15)
        let d2 = day(2024, 1, 16)
        let d3 = day(2024, 1, 17)
        try env.intake.append(makeEntry(id: "e1", on: d1, minute: 540, amount: 250))
        try env.intake.append(makeEntry(id: "e2", on: d1, minute: 660, amount: 150))
        try env.intake.append(makeEntry(id: "e3", on: d2, minute: 600, amount: 300))
        try env.intake.append(makeEntry(id: "e4", on: d3, minute: 600, amount: 200))
        let data = try env.export.encodeJSON(from: d1, to: d3)
        return (d1, d2, d3, data)
    }

    private static func mutateJSON(_ data: Data,
                                   _ mutate: (inout [String: Any]) throws -> Void) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: data)
        guard var root = object as? [String: Any] else {
            throw TestError.assertionFailed("导出 JSON 顶层应为对象")
        }
        try mutate(&root)
        return try JSONSerialization.data(withJSONObject: root)
    }

    private static func mutateFirstEntry(_ data: Data,
                                         _ mutate: (inout [String: Any]) -> Void) throws -> Data {
        try mutateJSON(data) { root in
            guard var days = root["days"] as? [[String: Any]], !days.isEmpty,
                  var entries = days[0]["entries"] as? [[String: Any]], !entries.isEmpty else {
                throw TestError.assertionFailed("导出 JSON 应包含 days/entries")
            }
            mutate(&entries[0])
            days[0]["entries"] = entries
            root["days"] = days
        }
    }

    static var suite: TestSuite {
        TestSuite(name: "ExportImport", cases: [

            // MARK: - ExportService

            TestCase(name: "Export - buildBundle counts 与 days 正确（无汇总时按条目求和）") {
                let env = try makeEnv()
                defer { try? FileManager.default.removeItem(at: env.tmp) }
                let d1 = day(2024, 1, 15)
                let d2 = day(2024, 1, 16)
                try env.intake.append(makeEntry(id: "e1", on: d1, minute: 600, amount: 250))
                try env.intake.append(makeEntry(id: "e2", on: d1, minute: 660, amount: 150))
                try env.intake.append(makeEntry(id: "e3", on: d2, minute: 540, amount: 300))

                let bundle = try env.export.buildBundle(from: d1, to: d2)
                try expectEqual(bundle.schemaVersion, ExportService.currentSchemaVersion)
                try expectEqual(bundle.schemaVersion, 1)
                try expectEqual(bundle.counts.days, 2, "应有 2 天")
                try expectEqual(bundle.counts.entries, 3, "应有 3 条记录")
                try expectEqual(bundle.days.map { $0.localDate }, ["2024-01-15", "2024-01-16"],
                                "days 应按日期升序")
                try expectEqual(bundle.days[0].goalMl, 2000, "无汇总时使用当前目标")
                try expectEqual(bundle.days[0].totalMl, 400, "无汇总时按未删除条目求和")
                try expectEqual(bundle.days[0].entries.count, 2)
                try expectEqual(bundle.days[1].totalMl, 300)
                let exported = try expectNotNil(bundle.days[0].entries.first { $0.id == "e1" })
                try expectEqual(exported.amountMl, 250)
                try expectEqual(exported.localDate, "2024-01-15")
                try expectEqual(exported.source, EntrySource.quickAdd.rawValue)
                try expect(!exported.deleted)
                try expectEqual(exported.hydrationFactor, 1.0)
                try expectNil(exported.externalId)
            },

            TestCase(name: "Export - 有 day_summaries 时优先使用汇总的 goalMl/totalMl") {
                let env = try makeEnv()
                defer { try? FileManager.default.removeItem(at: env.tmp) }
                let d1 = day(2024, 1, 15)
                let d2 = day(2024, 1, 16)
                try env.intake.append(makeEntry(id: "e1", on: d1, minute: 600, amount: 250))
                try env.intake.append(makeEntry(id: "e2", on: d2, minute: 600, amount: 300))
                try env.summaries.upsert(DaySummary(localDate: d1, goalMl: 1500, totalMl: 999))

                let bundle = try env.export.buildBundle(from: d1, to: d2)
                try expectEqual(bundle.days[0].goalMl, 1500, "应使用汇总里的历史目标")
                try expectEqual(bundle.days[0].totalMl, 999, "应使用汇总里的 totalMl")
                try expectEqual(bundle.days[1].goalMl, 2000, "无汇总日回退当前目标")
                try expectEqual(bundle.days[1].totalMl, 300)
            },

            TestCase(name: "Export - 软删除条目计入 counts 并标记 deleted，但不计入 totalMl") {
                let env = try makeEnv()
                defer { try? FileManager.default.removeItem(at: env.tmp) }
                let d1 = day(2024, 1, 15)
                let deletedAt = date(on: d1, minute: 610)
                try env.intake.append(makeEntry(id: "alive", on: d1, minute: 600, amount: 200))
                try env.intake.append(makeEntry(id: "gone", on: d1, minute: 605, amount: 500,
                                                deletedAt: deletedAt))

                let bundle = try env.export.buildBundle(from: d1, to: d1)
                try expectEqual(bundle.counts.entries, 2, "allEntries 包含软删除行")
                try expectEqual(bundle.days[0].entries.count, 2)
                try expectEqual(bundle.days[0].totalMl, 200, "软删除条目不参与求和")
                let gone = try expectNotNil(bundle.days[0].entries.first { $0.id == "gone" })
                try expect(gone.deleted, "软删除条目应标记 deleted=true")
            },

            TestCase(name: "Export - includeEvents 开关与事件映射") {
                let env = try makeEnv()
                defer { try? FileManager.default.removeItem(at: env.tmp) }
                let d1 = day(2024, 1, 15)
                let d2 = day(2024, 1, 16)
                let d3 = day(2024, 1, 17)
                try env.intake.append(makeEntry(id: "e1", on: d1, minute: 600, amount: 250))
                try env.events.append(makeEvent(id: "ev1", checkpointID: "water-2024-01-15-10:30",
                                                kind: "notified", on: d1, minute: 630))
                try env.events.append(makeEvent(id: "ev2", checkpointID: "water-2024-01-16-10:30",
                                                kind: "completed", on: d2, minute: 630,
                                                reason: "entry-x", expectedMl: 375,
                                                drankMl: 250, shortfallMl: 125,
                                                snoozeCount: 1))
                try env.events.append(makeEvent(id: "ev3", checkpointID: "water-2024-01-17-10:30",
                                                kind: "notified", on: d3, minute: 630))

                let without = try env.export.buildBundle(from: d1, to: d2, includeEvents: false)
                try expectNil(without.reminderEvents, "includeEvents=false 时 reminderEvents 应为 nil")

                let with = try env.export.buildBundle(from: d1, to: d2, includeEvents: true)
                let eventDTOs = try expectNotNil(with.reminderEvents, "includeEvents=true 应有事件")
                try expectEqual(eventDTOs.map { $0.id }, ["ev1", "ev2"], "只包含区间内事件")
                let second = eventDTOs[1]
                try expectEqual(second.checkpointId, "water-2024-01-16-10:30")
                try expectEqual(second.taskId, TaskIDs.water)
                try expectEqual(second.kind, "completed")
                try expectEqual(second.reason, "entry-x")
                try expectEqual(second.localDate, "2024-01-16")
                try expectEqual(second.expectedMl, 375)
                try expectEqual(second.drankMl, 250)
                try expectEqual(second.shortfallMl, 125)
                try expectEqual(second.snoozeCount, 1)
            },

            TestCase(name: "Export - encodeJSON 可被 JSONDecoder(.iso8601) 解码且关键字段不丢") {
                let env = try makeEnv()
                defer { try? FileManager.default.removeItem(at: env.tmp) }
                let d1 = day(2024, 1, 15)
                let d2 = day(2024, 1, 16)
                var settings = env.settings.settings
                settings.goal.dailyGoalMl = 2600
                _ = try env.settings.update(settings)
                try env.intake.append(makeEntry(id: "e1", on: d1, minute: 600, amount: 250))
                try env.intake.append(makeEntry(id: "e2", on: d2, minute: 600, amount: 300))

                let data = try env.export.encodeJSON(from: d1, to: d2, includeEvents: true)
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let decoded = try decoder.decode(ExportBundle.self, from: data)

                try expectEqual(decoded.schemaVersion, 1)
                try expectEqual(decoded.counts.days, 2)
                try expectEqual(decoded.counts.entries, 2)
                try expectEqual(decoded.days.count, 2)
                try expectEqual(decoded.days[0].entries.first?.id, "e1")
                try expectEqual(decoded.days[0].entries.first?.amountMl, 250)
                try expectEqual(decoded.days[1].entries.first?.id, "e2")
                try expectEqual(decoded.settings.goal.dailyGoalMl, 2600)
                try expectEqual(decoded.app.name, "SipMoment")
                try expectNotNil(decoded.reminderEvents, "includeEvents=true 解码后应有事件数组")
                try expectEqual(decoded.timeZone.secondsFromGMT, TimeZone.current.secondsFromGMT())
            },

            TestCase(name: "Export - writeJSON 写文件返回字节数并可解码") {
                let env = try makeEnv()
                defer { try? FileManager.default.removeItem(at: env.tmp) }
                let d1 = day(2024, 1, 15)
                try env.intake.append(makeEntry(id: "e1", on: d1, minute: 600, amount: 250))
                let url = env.tmp.appendingPathComponent("export.json")

                let bytes = try env.export.writeJSON(from: d1, to: d1, to: url)
                try expect(bytes > 0, "应返回正字节数")
                try expect(FileManager.default.fileExists(atPath: url.path), "文件应存在")
                let data = try Data(contentsOf: url)
                try expectEqual(data.count, bytes, "返回字节数应等于文件大小")

                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let decoded = try decoder.decode(ExportBundle.self, from: data)
                try expectEqual(decoded.counts.entries, 1)
                try expectEqual(decoded.days[0].entries.first?.id, "e1")

                // 覆盖写已有文件
                let bytes2 = try env.export.writeJSON(from: d1, to: d1, to: url)
                try expectEqual(bytes2, bytes, "相同内容覆盖写字节数一致")
            },

            TestCase(name: "Export - csvString 含 BOM/表头/数据行/CRLF 与 writeCSV") {
                let env = try makeEnv()
                defer { try? FileManager.default.removeItem(at: env.tmp) }
                let d1 = day(2024, 1, 15)
                let d2 = day(2024, 1, 16)
                try env.summaries.upsert(DaySummary(localDate: d1, goalMl: 2000, totalMl: 1250,
                                                   entryCount: 3, achievementRate: 0.625,
                                                   metGoal: false, checkpointsTotal: 10,
                                                   checkpointsCompleted: 4, checkpointsSkipped: 2,
                                                   checkpointsMissed: 1, strictTriggered: 2))
                try env.summaries.upsert(DaySummary(localDate: d2, goalMl: 2000, totalMl: 2100,
                                                   entryCount: 5, achievementRate: 1.05,
                                                   metGoal: true))

                let csv = try env.export.csvString(from: d1, to: d2)
                try expect(csv.hasPrefix("\u{FEFF}"), "CSV 应以 UTF-8 BOM 开头")
                let lines = csv.components(separatedBy: "\r\n")
                try expectEqual(lines[0],
                                "\u{FEFF}localDate,goalMl,totalMl,achievementRatePct,entryCount,metGoal,checkpointsTotal,checkpointsCompleted,checkpointsSkipped,checkpointsMissed,strictTriggered",
                                "表头列名应完全一致")
                try expectEqual(lines[1], "2024-01-15,2000,1250,62.5,3,0,10,4,2,1,2", "第一行数据")
                try expectEqual(lines[2], "2024-01-16,2000,2100,105.0,5,1,0,0,0,0,0", "第二行数据")
                try expectEqual(lines[3], "", "末尾应有 CRLF 结尾")
                try expect(csv.hasSuffix("\r\n"), "应以 CRLF 结尾")

                let url = env.tmp.appendingPathComponent("summary.csv")
                try env.export.writeCSV(from: d1, to: d2, to: url)
                try expect(FileManager.default.fileExists(atPath: url.path), "CSV 文件应存在")
                let raw = try Data(contentsOf: url)
                try expect(raw.count >= 3, "CSV 文件应非空")
                let bytes = [UInt8](raw.prefix(3))
                try expectEqual(bytes, [0xEF, 0xBB, 0xBF], "写盘文件应以 UTF-8 BOM 字节开头")
                let content = String(decoding: raw, as: UTF8.self)
                try expect(content.contains("2024-01-15,2000,1250,62.5,3,0"), "写盘内容应包含数据行")
            },

            // MARK: - ImportService

            TestCase(name: "Import - 全新库导入 addedEntries 正确且日期受影响") {
                let source = try makeEnv()
                defer { try? FileManager.default.removeItem(at: source.tmp) }
                let seeded = try seedAndExport(source)
                let target = try makeEnv()
                defer { try? FileManager.default.removeItem(at: target.tmp) }

                let report = try target.importService.importData(seeded.data)
                try expectEqual(report.addedEntries, 4, "应新增 4 条")
                try expectEqual(report.skippedExisting, 0)
                try expectEqual(report.invalidEntries, 0)
                try expectEqual(report.skippedDays, 0)
                try expectEqual(report.timeZoneMismatch, 0)
                try expectEqual(report.affectedDates, [seeded.d1, seeded.d2, seeded.d3])

                try expectEqual(try target.intake.count(), 4)
                try expectEqual(try target.intake.entries(on: seeded.d1).count, 2)
                try expectEqual(try target.intake.todayTotal(on: seeded.d1), 400)
                try expectEqual(try target.intake.todayTotal(on: seeded.d2), 300)
                try expectEqual(try target.intake.todayTotal(on: seeded.d3), 200)
                try expect(try target.intake.exists(id: "e1"))
                try expect(try target.intake.exists(id: "e4"))
            },

            TestCase(name: "Import - 重复导入幂等（added 0 / skippedExisting 原条目数）") {
                let source = try makeEnv()
                defer { try? FileManager.default.removeItem(at: source.tmp) }
                let seeded = try seedAndExport(source)
                let target = try makeEnv()
                defer { try? FileManager.default.removeItem(at: target.tmp) }

                _ = try target.importService.importData(seeded.data)
                let second = try target.importService.importData(seeded.data)
                try expectEqual(second.addedEntries, 0, "第二次导入不应新增")
                try expectEqual(second.skippedExisting, 4, "4 条均已存在")
                try expectEqual(second.affectedDates.count, 0)
                try expectEqual(try target.intake.count(), 4, "库内条目数不变")
            },

            TestCase(name: "Import - 同 id 不覆盖已有记录") {
                let source = try makeEnv()
                defer { try? FileManager.default.removeItem(at: source.tmp) }
                let seeded = try seedAndExport(source)
                let target = try makeEnv()
                defer { try? FileManager.default.removeItem(at: target.tmp) }

                try target.intake.append(makeEntry(id: "e1", on: seeded.d1, minute: 500, amount: 999))

                let report = try target.importService.importData(seeded.data)
                try expectEqual(report.addedEntries, 3, "其余 3 条应新增")
                try expectEqual(report.skippedExisting, 1, "同 id e1 应跳过")
                let existing = try target.intake.entries(on: seeded.d1).first { $0.id == "e1" }
                try expectEqual(existing?.amountMl, 999, "已有记录不应被覆盖")
                try expectEqual(try target.intake.count(), 4)
            },

            TestCase(name: "Import - 同 id 已软删除时跳过且不复活") {
                let source = try makeEnv()
                defer { try? FileManager.default.removeItem(at: source.tmp) }
                let seeded = try seedAndExport(source)
                let target = try makeEnv()
                defer { try? FileManager.default.removeItem(at: target.tmp) }

                try target.intake.append(makeEntry(id: "e2", on: seeded.d1, minute: 600, amount: 150))
                try target.intake.softDelete(id: "e2", at: date(on: seeded.d1, minute: 700))

                let report = try target.importService.importData(seeded.data)
                try expectEqual(report.skippedExisting, 1, "软删除行同 id 应跳过")
                try expectEqual(report.addedEntries, 3)
                try expect(try target.intake.exists(id: "e2"), "软删除行仍存在")
                try expect(!(try target.intake.entries(on: seeded.d1).contains { $0.id == "e2" }),
                           "不应复活软删除记录")
            },

            TestCase(name: "Import - 非法 amount 计入 invalidEntries 且合法条目仍导入") {
                let source = try makeEnv()
                defer { try? FileManager.default.removeItem(at: source.tmp) }
                let d1 = day(2024, 1, 15)
                try source.intake.append(makeEntry(id: "good", on: d1, minute: 540, amount: 250))
                try source.intake.append(makeEntry(id: "bad", on: d1, minute: 600, amount: 300))
                let data = try source.export.encodeJSON(from: d1, to: d1)
                let mutated = try mutateJSON(data) { root in
                    guard var days = root["days"] as? [[String: Any]], !days.isEmpty,
                          var entries = days[0]["entries"] as? [[String: Any]] else {
                        throw TestError.assertionFailed("缺少 days/entries")
                    }
                    var matched = false
                    for index in entries.indices where (entries[index]["id"] as? String) == "bad" {
                        entries[index]["amountMl"] = 0
                        matched = true
                    }
                    guard matched else { throw TestError.assertionFailed("未找到 bad 条目") }
                    days[0]["entries"] = entries
                    root["days"] = days
                }

                let target = try makeEnv()
                defer { try? FileManager.default.removeItem(at: target.tmp) }
                let report = try target.importService.importData(mutated)
                try expectEqual(report.invalidEntries, 1, "amount=0 应计非法")
                try expectEqual(report.addedEntries, 1, "合法条目仍应导入")
                try expect(try target.intake.exists(id: "good"))
                try expect(!(try target.intake.exists(id: "bad")))
            },

            TestCase(name: "Import - amount=2001 与非法 localDate 均计非法") {
                let source = try makeEnv()
                defer { try? FileManager.default.removeItem(at: source.tmp) }
                let d1 = day(2024, 1, 15)
                try source.intake.append(makeEntry(id: "too-big", on: d1, minute: 540, amount: 250))
                try source.intake.append(makeEntry(id: "bad-date", on: d1, minute: 600, amount: 300))
                let data = try source.export.encodeJSON(from: d1, to: d1)
                let mutated = try mutateFirstEntry(data) { entry in
                    if (entry["id"] as? String) == "too-big" {
                        entry["amountMl"] = 2001
                    }
                }
                let mutated2 = try mutateJSON(mutated) { root in
                    guard var days = root["days"] as? [[String: Any]], !days.isEmpty,
                          var entries = days[0]["entries"] as? [[String: Any]] else {
                        throw TestError.assertionFailed("缺少 days/entries")
                    }
                    for index in entries.indices where (entries[index]["id"] as? String) == "bad-date" {
                        entries[index]["localDate"] = "2024-13-99"
                    }
                    days[0]["entries"] = entries
                    root["days"] = days
                }

                let target = try makeEnv()
                defer { try? FileManager.default.removeItem(at: target.tmp) }
                let report = try target.importService.importData(mutated2)
                try expectEqual(report.invalidEntries, 2, "amount=2001 与非法日期都应计非法")
                try expectEqual(report.addedEntries, 0)
                try expectEqual(try target.intake.count(), 0)
            },

            TestCase(name: "Import - 空 entries 的 day 计入 skippedDays") {
                let source = try makeEnv()
                defer { try? FileManager.default.removeItem(at: source.tmp) }
                let seeded = try seedAndExport(source)
                let mutated = try mutateJSON(seeded.data) { root in
                    guard var days = root["days"] as? [[String: Any]], !days.isEmpty else {
                        throw TestError.assertionFailed("缺少 days")
                    }
                    days[0]["entries"] = []
                    root["days"] = days
                }

                let target = try makeEnv()
                defer { try? FileManager.default.removeItem(at: target.tmp) }
                let report = try target.importService.importData(mutated)
                try expectEqual(report.skippedDays, 1, "空日应跳过")
                try expectEqual(report.addedEntries, 2, "剩余两天共 2 条")
                try expectEqual(report.affectedDates, [seeded.d2, seeded.d3])
            },

            TestCase(name: "Import - 导入后重算 day_summaries 且保留已有目标与检查点统计") {
                let source = try makeEnv()
                defer { try? FileManager.default.removeItem(at: source.tmp) }
                let seeded = try seedAndExport(source)
                let target = try makeEnv()
                defer { try? FileManager.default.removeItem(at: target.tmp) }

                // 预先给 d1 一条带统计的历史汇总，验证重算保留 goalMl 与 stats
                try target.summaries.upsert(DaySummary(localDate: seeded.d1, goalMl: 1500,
                                                       totalMl: 0, checkpointsTotal: 10,
                                                       checkpointsCompleted: 4,
                                                       checkpointsSkipped: 2,
                                                       checkpointsMissed: 1))

                let report = try target.importService.importData(seeded.data)
                try expectEqual(report.addedEntries, 4)
                try expectEqual(try target.summaries.count(), 3, "三个受影响日期都应有汇总")

                let s1 = try expectNotNil(try target.summaries.summary(on: seeded.d1))
                try expectEqual(s1.totalMl, 400, "d1 合计应为 400")
                try expectEqual(s1.entryCount, 2)
                try expectEqual(s1.goalMl, 1500, "已有汇总目标应保留")
                try expectEqual(s1.achievementRate, 400.0 / 1500.0)
                try expect(!s1.metGoal)
                try expectEqual(s1.checkpointsTotal, 10, "检查点统计应保留")
                try expectEqual(s1.checkpointsCompleted, 4)
                try expectEqual(s1.checkpointsSkipped, 2)
                try expectEqual(s1.checkpointsMissed, 1)

                let s2 = try expectNotNil(try target.summaries.summary(on: seeded.d2))
                try expectEqual(s2.totalMl, 300)
                try expectEqual(s2.entryCount, 1)
                try expectEqual(s2.goalMl, 2000, "无历史汇总时使用当前目标")
                try expectEqual(s2.checkpointsTotal, 0)

                let s3 = try expectNotNil(try target.summaries.summary(on: seeded.d3))
                try expectEqual(s3.totalMl, 200)
                try expectEqual(s3.entryCount, 1)
            },

            TestCase(name: "Import - 审计事件写入 reminder_events") {
                let source = try makeEnv()
                defer { try? FileManager.default.removeItem(at: source.tmp) }
                let seeded = try seedAndExport(source)
                let target = try makeEnv()
                defer { try? FileManager.default.removeItem(at: target.tmp) }

                _ = try target.importService.importData(seeded.data)
                try expectEqual(try target.events.count(), 1, "应写入一条 import 审计事件")
                let recent = try expectNotNil(try target.events.recent(limit: 1).first)
                try expectEqual(recent.kind, "import")
                try expectEqual(recent.taskID, TaskIDs.system)
                try expectEqual(recent.reason, "added=4 skipped=0")
            },

            TestCase(name: "Import - summaryText 含关键数字") {
                let source = try makeEnv()
                defer { try? FileManager.default.removeItem(at: source.tmp) }
                let seeded = try seedAndExport(source)
                let target = try makeEnv()
                defer { try? FileManager.default.removeItem(at: target.tmp) }

                let first = try target.importService.importData(seeded.data)
                try expect(first.summaryText.contains("新增 4 条"), "应含新增数：\(first.summaryText)")
                try expect(first.summaryText.contains("跳过已存在 0 条"), "应含跳过数")
                try expect(!first.summaryText.contains("非法"), "无非法条目时不显示非法")

                let second = try target.importService.importData(seeded.data)
                try expect(second.summaryText.contains("新增 0 条"))
                try expect(second.summaryText.contains("跳过已存在 4 条"))

                try expectEqual(ImportReport().summaryText, "新增 0 条，跳过已存在 0 条")
            },

            TestCase(name: "Import - schemaVersion 过高抛 unsupportedSchema，非法 JSON 抛 malformed") {
                let source = try makeEnv()
                defer { try? FileManager.default.removeItem(at: source.tmp) }
                let seeded = try seedAndExport(source)
                let target = try makeEnv()
                defer { try? FileManager.default.removeItem(at: target.tmp) }

                let tooNew = try mutateJSON(seeded.data) { root in
                    root["schemaVersion"] = 99
                }
                var unsupportedVersion: Int?
                do {
                    _ = try target.importService.importData(tooNew)
                    throw TestError.assertionFailed("schemaVersion=99 应抛错")
                } catch let ExportError.unsupportedSchema(version) {
                    unsupportedVersion = version
                }
                try expectEqual(unsupportedVersion, 99)

                var malformed = false
                do {
                    _ = try target.importService.importData(Data("not json".utf8))
                } catch is ImportError {
                    malformed = true
                }
                try expect(malformed, "非法 JSON 应抛 ImportError")
                try expectEqual(try target.intake.count(), 0, "失败导入不应写入数据")
            },

            // MARK: - BackupService

            TestCase(name: "Backup - backupIfNeeded 首次创建、同日第二次返回 nil") {
                let env = try makeEnv()
                defer { try? FileManager.default.removeItem(at: env.tmp) }
                let d1 = day(2024, 1, 15)
                try env.intake.append(makeEntry(id: "e1", on: d1, minute: 600, amount: 250))

                let url = try expectNotNil(env.backup.backupIfNeeded(today: d1), "首次应创建备份")
                try expectEqual(url, env.backup.backupURL(for: d1))
                try expectEqual(url.lastPathComponent, "sipmoment-20240115.sqlite", "备份文件名")
                try expect(FileManager.default.fileExists(atPath: url.path), "备份文件应存在")
                let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
                try expect(size > 0, "备份文件应非空")

                try expectNil(env.backup.backupIfNeeded(today: d1), "同日第二次应返回 nil")
                try expectEqual(env.backup.listBackups().count, 1, "不应重复创建")
                try expectEqual(env.backup.latestBackup()?.lastPathComponent, url.lastPathComponent)
                try expectEqual(env.backup.latestBackup()?.standardizedFileURL.path,
                                url.standardizedFileURL.path)
            },

            TestCase(name: "Backup - 多日备份自动保留最新 3 份，prune(keep:) 与 latestBackup") {
                let env = try makeEnv()
                defer { try? FileManager.default.removeItem(at: env.tmp) }
                let dates = [day(2024, 1, 15), day(2024, 1, 16), day(2024, 1, 17), day(2024, 1, 18)]
                for d in dates {
                    try expectNotNil(env.backup.backupIfNeeded(today: d), "应创建 \(d.iso) 备份")
                }

                let backups = env.backup.listBackups()
                try expectEqual(backups.count, BackupService.keepCount, "应只保留 3 份")
                try expectEqual(backups.map { $0.lastPathComponent },
                                ["sipmoment-20240118.sqlite", "sipmoment-20240117.sqlite",
                                 "sipmoment-20240116.sqlite"],
                                "应删除最早一份并按文件名倒序")
                try expectEqual(env.backup.latestBackup()?.lastPathComponent,
                                "sipmoment-20240118.sqlite")
                try expectNotNil(env.backup.latestBackupDate)

                env.backup.prune(keep: 2)
                try expectEqual(env.backup.listBackups().map { $0.lastPathComponent },
                                ["sipmoment-20240118.sqlite", "sipmoment-20240117.sqlite"],
                                "prune(keep:2) 保留最新 2 份")

                env.backup.prune(keep: 5)
                try expectEqual(env.backup.listBackups().count, 2, "keep 大于数量时不变")
            },

            TestCase(name: "Backup - restoreLatestBackup 在数据文件缺失时恢复并可打开") {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("sipmoment-test-\(UUID().uuidString)")
                let paths = AppPaths(baseDirectory: tmp)
                try paths.prepare()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let d1 = day(2024, 1, 15)

                do {
                    let db = try Database(path: paths.databaseURL.path)
                    try Migrations.migrate(db)
                    let repo = SQLiteIntakeRepository(database: db)
                    try repo.append(makeEntry(id: "restored", on: d1, minute: 600, amount: 321))
                    let backup = BackupService(database: db, paths: paths, calendar: cal)
                    try expectNotNil(backup.backupIfNeeded(today: d1), "应先创建备份")
                }

                let fm = FileManager.default
                for suffix in ["", "-wal", "-shm"] {
                    let url = URL(fileURLWithPath: paths.databaseURL.path + suffix)
                    if fm.fileExists(atPath: url.path) {
                        try fm.removeItem(at: url)
                    }
                }
                try expect(!fm.fileExists(atPath: paths.databaseURL.path), "数据文件应已缺失")

                try expect(BackupService.restoreLatestBackup(paths: paths), "恢复应成功")
                try expect(fm.fileExists(atPath: paths.databaseURL.path), "应恢复数据库文件")

                let restoredDB = try Database(path: paths.databaseURL.path)
                try expect(restoredDB.quickCheck(), "恢复后的库应通过 quick_check")
                let repo = SQLiteIntakeRepository(database: restoredDB)
                let entries = try repo.entries(on: d1)
                try expectEqual(entries.count, 1, "应恢复备份前数据")
                try expectEqual(entries.first?.id, "restored")
                try expectEqual(entries.first?.amountMl, 321)
            },

            TestCase(name: "Backup - 无备份时 restoreLatestBackup 返回 false") {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("sipmoment-test-\(UUID().uuidString)")
                let paths = AppPaths(baseDirectory: tmp)
                try paths.prepare()
                defer { try? FileManager.default.removeItem(at: tmp) }

                try expect(!BackupService.restoreLatestBackup(paths: paths), "无备份应返回 false")
            }
        ])
    }
}
