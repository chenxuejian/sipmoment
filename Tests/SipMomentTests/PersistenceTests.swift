import Foundation
import SipMomentKit

enum PersistenceTests {
    private static let cal = Calendar.sipMoment

    // MARK: - 辅助

    private static func makeDB() throws -> (db: Database, paths: AppPaths, tmp: URL) {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sipmoment-test-\(UUID().uuidString)")
        let paths = AppPaths(baseDirectory: tmp)
        try paths.prepare()
        let db = try Database(path: paths.databaseURL.path)
        try Migrations.migrate(db)
        return (db, paths, tmp)
    }

    private static func day(_ y: Int, _ m: Int, _ d: Int) -> LocalDate {
        LocalDate(year: y, month: m, day: d)
    }

    private static func date(on d: LocalDate, minute: Int) -> Date {
        cal.date(on: d, minuteOfDay: minute)
    }

    private static func makeEntry(id: String = UUID().uuidString.lowercased(),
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

    private static func makeEvent(id: String = UUID().uuidString.lowercased(),
                                  checkpointID: String? = nil,
                                  taskID: TaskID = TaskIDs.water,
                                  kind: String,
                                  reason: String? = nil,
                                  on d: LocalDate,
                                  minute: Int,
                                  expectedMl: Int? = nil,
                                  drankMl: Int? = nil,
                                  shortfallMl: Int? = nil,
                                  snoozeCount: Int? = nil) -> EventRecord {
        let at = cal.date(on: d, minuteOfDay: minute)
        return EventRecord(id: id,
                           checkpointID: checkpointID,
                           taskID: taskID,
                           kind: kind,
                           stateBefore: nil,
                           stateAfter: nil,
                           reason: reason,
                           localDate: d,
                           occurredAtUTC: at,
                           expectedMl: expectedMl,
                           drankMl: drankMl,
                           shortfallMl: shortfallMl,
                           snoozeCount: snoozeCount)
    }

    static var suite: TestSuite {
        TestSuite(name: "Persistence", cases: [

            // MARK: - Migrations

            TestCase(name: "Migrations - migrate 创建全部表并记录版本") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }

                let tables = try db.query("SELECT name FROM sqlite_master WHERE type = 'table';")
                    .compactMap { $0.string("name") }
                for name in ["schema_migrations", "intake_entries", "reminder_events",
                             "day_summaries", "settings", "work_schedule_overrides"] {
                    try expect(tables.contains(name), "应创建表 \(name)")
                }
                try expectEqual(db.userVersion, Migrations.currentVersion, "user_version 应等于当前版本")
                try expectEqual(db.userVersion, 2)
                try expect(db.quickCheck(), "quick_check 应为 ok")

                let migrationRows = try db.query("SELECT COUNT(*) AS c FROM schema_migrations;")
                try expectEqual(migrationRows.first?.int("c"), Migrations.all.count, "schema_migrations 应记录全部版本")

                // v2：最近事件查询走 occurred_at_utc 索引反向扫描，不再全表扫描 + 临时排序
                let indexes = try db.query("SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'reminder_events';")
                    .compactMap { $0.string("name") }
                try expect(indexes.contains("idx_events_occurred"), "应创建 idx_events_occurred 索引")
                let plan = try db.query("EXPLAIN QUERY PLAN SELECT id FROM reminder_events ORDER BY occurred_at_utc DESC, rowid DESC LIMIT 20;")
                    .compactMap { $0.string("detail") }
                    .joined(separator: " | ")
                try expect(plan.contains("idx_events_occurred"), "recent 查询应命中 idx_events_occurred：\(plan)")
                try expect(!plan.contains("TEMP B-TREE"), "recent 查询不应再临时排序：\(plan)")
            },

            TestCase(name: "Migrations - 重复 migrate 幂等不抛错") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }

                try Migrations.migrate(db)
                try Migrations.migrate(db)

                let rows = try db.query("SELECT COUNT(*) AS c FROM schema_migrations;")
                try expectEqual(rows.first?.int("c"), Migrations.all.count, "重复迁移不应新增版本记录")
                try expectEqual(db.userVersion, Migrations.currentVersion)
            },

            // MARK: - SQLiteIntakeRepository

            TestCase(name: "Intake - append 后 entries(on:) 按时间降序返回") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteIntakeRepository(database: db)
                let d = day(2024, 1, 15)
                let e1 = makeEntry(on: d, minute: 540, amount: 100)
                let e2 = makeEntry(on: d, minute: 600, amount: 200)
                let e3 = makeEntry(on: d, minute: 660, amount: 300)
                try repo.append(e1)
                try repo.append(e2)
                try repo.append(e3)

                let entries = try repo.entries(on: d)
                try expectEqual(entries.map { $0.id }, [e3.id, e2.id, e1.id], "应按 occurredAt 降序")
                try expectEqual(try repo.entries(on: day(2024, 1, 16)).count, 0, "其他日期无记录")
            },

            TestCase(name: "Intake - 字段 roundtrip（source/beverage/hydration/externalID）") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteIntakeRepository(database: db)
                let d = day(2024, 1, 15)
                let at = date(on: d, minute: 600)
                let entry = IntakeEntry(id: "e-roundtrip",
                                        occurredAtUTC: at,
                                        localDate: d,
                                        amountMl: 320,
                                        source: .custom,
                                        createdAtUTC: at,
                                        deletedAtUTC: nil,
                                        beverageType: .tea,
                                        hydrationFactor: 0.8,
                                        externalID: "ext-001")
                try repo.append(entry)

                let loaded = try expectNotNil(try repo.entries(on: d).first, "应能读回条目")
                try expectEqual(loaded.id, "e-roundtrip")
                try expectEqual(loaded.amountMl, 320)
                try expectEqual(loaded.source, .custom)
                try expectEqual(loaded.beverageType, .tea)
                try expectEqual(loaded.hydrationFactor, 0.8)
                try expectEqual(loaded.externalID, "ext-001")
                try expectEqual(loaded.occurredAtUTC, at)
                try expectEqual(loaded.localDate, d)
                try expectNil(loaded.deletedAtUTC)
            },

            TestCase(name: "Intake - todayTotal 求和与 lastEntry 返回最新未删除") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteIntakeRepository(database: db)
                let d = day(2024, 1, 15)
                try repo.append(makeEntry(on: d, minute: 540, amount: 100))
                let last = makeEntry(on: d, minute: 700, amount: 250)
                try repo.append(last)
                try repo.append(makeEntry(on: d, minute: 620, amount: 150))

                try expectEqual(try repo.todayTotal(on: d), 500, "合计应为 500")
                let latest = try expectNotNil(try repo.lastEntry(on: d), "应返回最新一条")
                try expectEqual(latest.id, last.id)
                try expectEqual(latest.amountMl, 250)

                let other = day(2024, 1, 16)
                try expectEqual(try repo.todayTotal(on: other), 0)
                try expectNil(try repo.lastEntry(on: other))
            },

            TestCase(name: "Intake - softDelete 后不参与统计但 exists 仍为 true") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteIntakeRepository(database: db)
                let d = day(2024, 1, 15)
                let e1 = makeEntry(on: d, minute: 540, amount: 100)
                let e2 = makeEntry(on: d, minute: 600, amount: 200)
                let e3 = makeEntry(on: d, minute: 660, amount: 300)
                try repo.append(e1)
                try repo.append(e2)
                try repo.append(e3)

                try repo.softDelete(id: e2.id, at: date(on: d, minute: 700))

                try expectEqual(try repo.entries(on: d).map { $0.id }, [e3.id, e1.id], "软删条目不出现")
                try expectEqual(try repo.todayTotal(on: d), 400, "软删条目不计入合计")
                try expectEqual(try repo.count(), 2, "count 只统计未删除")
                try expect(try repo.exists(id: e2.id), "软删行仍存在于库中")
                try expect(!(try repo.exists(id: "no-such-id")), "不存在 id 应返回 false")

                try repo.softDelete(id: e3.id, at: date(on: d, minute: 710))
                let latest = try expectNotNil(try repo.lastEntry(on: d), "最新未删除应为 e1")
                try expectEqual(latest.id, e1.id)
            },

            TestCase(name: "Intake - allEntries 区间过滤与排序（含软删除行）") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteIntakeRepository(database: db)
                let d1 = day(2024, 1, 15)
                let d2 = day(2024, 1, 16)
                let d3 = day(2024, 1, 17)
                let a1 = makeEntry(on: d1, minute: 600, amount: 100)
                let a2 = makeEntry(on: d2, minute: 660, amount: 200)
                let a3 = makeEntry(on: d2, minute: 540, amount: 300)
                let a4 = makeEntry(on: d3, minute: 600, amount: 400)
                try repo.append(a1)
                try repo.append(a2)
                try repo.append(a3)
                try repo.append(a4)
                try repo.softDelete(id: a1.id, at: date(on: d1, minute: 700))

                let all = try repo.allEntries(from: nil, to: nil)
                try expectEqual(all.count, 4, "allEntries 应包含软删除行")
                try expectEqual(all.map { $0.id }, [a1.id, a3.id, a2.id, a4.id],
                                "应按日期升序、同日内时间升序")

                let onlyD2 = try repo.allEntries(from: d2, to: d2)
                try expectEqual(onlyD2.map { $0.id }, [a3.id, a2.id], "仅 d2")

                let fromD2 = try repo.allEntries(from: d2, to: nil)
                try expectEqual(fromD2.map { $0.id }, [a3.id, a2.id, a4.id], "from d2 无上界")

                let toD2 = try repo.allEntries(from: nil, to: d2)
                try expectEqual(toD2.map { $0.id }, [a1.id, a3.id, a2.id], "无下界到 d2")
            },

            TestCase(name: "Intake - count/deleteAll/deleteEntries(olderThan:)/distinctDates") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteIntakeRepository(database: db)
                let d1 = day(2024, 1, 15)
                let d2 = day(2024, 1, 16)
                let d3 = day(2024, 1, 17)
                let a1 = makeEntry(on: d1, minute: 600, amount: 100)
                let a1Deleted = makeEntry(on: d1, minute: 610, amount: 150,
                                          deletedAt: date(on: d1, minute: 620))
                let a2 = makeEntry(on: d2, minute: 600, amount: 200)
                let a3 = makeEntry(on: d3, minute: 600, amount: 300)
                try repo.append(a3)
                try repo.append(a1)
                try repo.append(a2)
                try repo.append(a1Deleted)

                try expectEqual(try repo.count(), 3, "count 只算未删除")
                try expectEqual(try repo.distinctDates(), [d1, d2, d3], "去重升序日期")

                let removed = try repo.deleteEntries(olderThan: d2)
                try expectEqual(removed, 2, "d1 的两条（含软删行）都应被删")
                try expectEqual(try repo.count(), 2)
                try expect(!(try repo.exists(id: a1.id)), "硬删后不存在")
                try expectEqual(try repo.distinctDates(), [d2, d3])

                try repo.deleteAll()
                try expectEqual(try repo.count(), 0)
                try expectEqual(try repo.allEntries(from: nil, to: nil).count, 0)
                try expectEqual(try repo.distinctDates().count, 0)
            },

            TestCase(name: "Intake - 重复 id 与非法 amount 触发约束错误") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteIntakeRepository(database: db)
                let d = day(2024, 1, 15)
                let e = makeEntry(id: "dup-id", on: d, amount: 250)
                try repo.append(e)

                var dupThrew = false
                do { try repo.append(e) } catch { dupThrew = true }
                try expect(dupThrew, "重复 id 应抛错")

                var zeroThrew = false
                do { try repo.append(makeEntry(on: d, amount: 0)) } catch { zeroThrew = true }
                try expect(zeroThrew, "amount=0 应违反 CHECK 约束")

                var tooLargeThrew = false
                do { try repo.append(makeEntry(on: d, amount: 2001)) } catch { tooLargeThrew = true }
                try expect(tooLargeThrew, "amount=2001 应违反 CHECK 约束")

                try expectEqual(try repo.count(), 1, "失败写入不应落库")
            },

            // MARK: - SQLiteDaySummaryRepository

            TestCase(name: "DaySummary - upsert / summary(on:) 字段 roundtrip") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteDaySummaryRepository(database: db)
                let d = day(2024, 1, 15)
                let now = date(on: d, minute: 700)
                let first = date(on: d, minute: 540)
                let last = date(on: d, minute: 660)
                let summary = DaySummary(
                    localDate: d,
                    goalMl: 2000,
                    totalMl: 1250,
                    entryCount: 3,
                    achievementRate: 0.625,
                    metGoal: false,
                    firstEntryAtUTC: first,
                    lastEntryAtUTC: last,
                    checkpointsTotal: 10,
                    checkpointsCompleted: 4,
                    checkpointsSkipped: 2,
                    checkpointsMissed: 1,
                    strictTriggered: 2,
                    computedAtUTC: now
                )
                try repo.upsert(summary)

                let loaded = try expectNotNil(try repo.summary(on: d), "应能读回 summary")
                try expectEqual(loaded, summary, "全部字段应 roundtrip")
                try expectEqual(try repo.count(), 1)
                try expectNil(try repo.summary(on: day(2024, 1, 16)))
            },

            TestCase(name: "DaySummary - 同日期 upsert 覆盖更新且 nil 时间字段正确") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteDaySummaryRepository(database: db)
                let d = day(2024, 1, 15)
                let now = date(on: d, minute: 700)
                try repo.upsert(DaySummary(localDate: d, goalMl: 2000, totalMl: 500,
                                           entryCount: 2, achievementRate: 0.25,
                                           computedAtUTC: now))
                try expectNil(try repo.summary(on: d)?.firstEntryAtUTC)
                try expectNil(try repo.summary(on: d)?.lastEntryAtUTC)

                try repo.upsert(DaySummary(localDate: d, goalMl: 2000, totalMl: 2100,
                                           entryCount: 5, achievementRate: 1.05,
                                           metGoal: true, computedAtUTC: now))
                try expectEqual(try repo.count(), 1, "upsert 不应新增行")
                let loaded = try expectNotNil(try repo.summary(on: d))
                try expectEqual(loaded.totalMl, 2100)
                try expectEqual(loaded.entryCount, 5)
                try expect(loaded.metGoal, "metGoal 应更新为 true")
                try expectEqual(loaded.achievementRate, 1.05)
            },

            TestCase(name: "DaySummary - summaries 区间升序 / delete / deleteAll / count") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteDaySummaryRepository(database: db)
                let d1 = day(2024, 1, 15)
                let d2 = day(2024, 1, 16)
                let d3 = day(2024, 1, 17)
                let now = date(on: d1, minute: 700)
                try repo.upsert(DaySummary(localDate: d3, goalMl: 2000, totalMl: 300, computedAtUTC: now))
                try repo.upsert(DaySummary(localDate: d1, goalMl: 2000, totalMl: 100, computedAtUTC: now))
                try repo.upsert(DaySummary(localDate: d2, goalMl: 2000, totalMl: 200, computedAtUTC: now))

                let range = try repo.summaries(from: d1, to: d2)
                try expectEqual(range.map { $0.localDate }, [d1, d2], "区间应升序且排除 d3")
                try expectEqual(range.map { $0.totalMl }, [100, 200])

                try repo.delete(on: d2)
                try expectNil(try repo.summary(on: d2))
                try expectEqual(try repo.count(), 2)

                try repo.deleteAll()
                try expectEqual(try repo.count(), 0)
                try expectEqual(try repo.summaries(from: d1, to: d3).count, 0)
            },

            // MARK: - DaySummaryBuilder

            TestCase(name: "DaySummaryBuilder - 只统计未删除并透传 stats") {
                let d = day(2024, 1, 15)
                let now = date(on: d, minute: 720)
                let deleted = makeEntry(on: d, minute: 500, amount: 500,
                                        deletedAt: date(on: d, minute: 505))
                let later = makeEntry(on: d, minute: 660, amount: 250)
                let earlier = makeEntry(on: d, minute: 540, amount: 100)
                let stats = CheckpointStats(total: 10, completed: 3, skipped: 2,
                                            missed: 1, strictTriggered: 4)
                let summary = DaySummaryBuilder.build(
                    date: d, goalMl: 2000,
                    entries: [later, deleted, earlier],
                    stats: stats, now: now)

                try expectEqual(summary.localDate, d)
                try expectEqual(summary.goalMl, 2000)
                try expectEqual(summary.totalMl, 350, "软删除条目不计入 totalMl")
                try expectEqual(summary.entryCount, 2, "软删除条目不计数")
                try expectEqual(summary.achievementRate, 350.0 / 2000.0)
                try expect(!summary.metGoal)
                try expectEqual(summary.firstEntryAtUTC, earlier.occurredAtUTC, "first 取最早未删除")
                try expectEqual(summary.lastEntryAtUTC, later.occurredAtUTC, "last 取最晚未删除")
                try expectEqual(summary.checkpointsTotal, 10)
                try expectEqual(summary.checkpointsCompleted, 3)
                try expectEqual(summary.checkpointsSkipped, 2)
                try expectEqual(summary.checkpointsMissed, 1)
                try expectEqual(summary.strictTriggered, 4)
                try expectEqual(summary.computedAtUTC, now)
            },

            TestCase(name: "DaySummaryBuilder - 达标判定与 goal=0 边界") {
                let d = day(2024, 1, 15)
                let now = date(on: d, minute: 720)
                let entries = [makeEntry(on: d, minute: 600, amount: 1000),
                               makeEntry(on: d, minute: 610, amount: 1000)]

                let met = DaySummaryBuilder.build(date: d, goalMl: 2000,
                                                  entries: entries, stats: CheckpointStats(), now: now)
                try expect(met.metGoal, "总量等于目标应达标")
                try expectEqual(met.achievementRate, 1.0)

                let over = DaySummaryBuilder.build(date: d, goalMl: 1500,
                                                   entries: entries, stats: CheckpointStats(), now: now)
                try expect(over.metGoal, "超过目标应达标")
                try expect(over.achievementRate > 1.0)

                let zeroGoal = DaySummaryBuilder.build(date: d, goalMl: 0,
                                                       entries: entries, stats: CheckpointStats(), now: now)
                try expectEqual(zeroGoal.achievementRate, 0, "goal=0 达成率应为 0")
                try expect(!zeroGoal.metGoal, "goal=0 不应判定达标")
                try expectEqual(zeroGoal.totalMl, 2000)

                let empty = DaySummaryBuilder.build(date: d, goalMl: 2000,
                                                    entries: [], stats: CheckpointStats(), now: now)
                try expectNil(empty.firstEntryAtUTC)
                try expectNil(empty.lastEntryAtUTC)
                try expectEqual(empty.entryCount, 0)
            },

            // MARK: - SQLiteReminderEventRepository

            TestCase(name: "Events - append 后 events(on:) 按时间升序并 roundtrip") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteReminderEventRepository(database: db)
                let d = day(2024, 1, 15)
                let first = makeEvent(id: "ev-1", checkpointID: "cp-1", kind: "notified",
                                      on: d, minute: 600)
                let second = makeEvent(id: "ev-2", checkpointID: "cp-1", kind: "completed",
                                       reason: "entry-1", on: d, minute: 610,
                                       expectedMl: 375, drankMl: 250, shortfallMl: 125,
                                       snoozeCount: 1)
                try repo.append(second)
                try repo.append(first)

                let events = try repo.events(on: d)
                try expectEqual(events.map { $0.id }, ["ev-1", "ev-2"], "应按 occurredAt 升序")
                try expectEqual(events[0], first, "字段应 roundtrip")
                try expectEqual(events[1], second, "字段应 roundtrip")
                try expectEqual(try repo.events(on: day(2024, 1, 16)).count, 0)
                try expectEqual(try repo.count(), 2)
            },

            TestCase(name: "Events - recent(limit:) 倒序与 limit 钳制") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteReminderEventRepository(database: db)
                let d = day(2024, 1, 15)
                try repo.append(makeEvent(id: "e1", kind: "notified", on: d, minute: 540))
                try repo.append(makeEvent(id: "e2", kind: "notified", on: d, minute: 600))
                try repo.append(makeEvent(id: "e3", kind: "notified", on: d, minute: 660))

                try expectEqual(try repo.recent(limit: 2).map { $0.id }, ["e3", "e2"], "最近 2 条倒序")
                try expectEqual(try repo.recent(limit: 10).count, 3, "limit 大于总数返回全部")
                try expectEqual(try repo.recent(limit: 0).count, 1, "limit<=0 应钳制为 1")
                try expectEqual(try repo.recent(limit: -5).count, 1, "负 limit 应钳制为 1")
            },

            TestCase(name: "Events - deleteEvents(olderThan:) / deleteAll") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteReminderEventRepository(database: db)
                let d1 = day(2024, 1, 15)
                let d2 = day(2024, 1, 16)
                let d3 = day(2024, 1, 17)
                try repo.append(makeEvent(kind: "notified", on: d1, minute: 540))
                try repo.append(makeEvent(kind: "notified", on: d1, minute: 600))
                try repo.append(makeEvent(kind: "notified", on: d2, minute: 600))
                try repo.append(makeEvent(kind: "notified", on: d3, minute: 600))

                let removed = try repo.deleteEvents(olderThan: d2)
                try expectEqual(removed, 2, "应删除 d1 的 2 条")
                try expectEqual(try repo.count(), 2)
                try expectEqual(try repo.events(on: d1).count, 0)
                try expectEqual(try repo.events(on: d2).count, 1)

                try repo.deleteAll()
                try expectEqual(try repo.count(), 0)
            },

            TestCase(name: "Events - strictEscalationCount 只统计当日 escalated") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteReminderEventRepository(database: db)
                let d1 = day(2024, 1, 15)
                let d2 = day(2024, 1, 16)
                try repo.append(makeEvent(kind: "escalated", on: d1, minute: 600))
                try repo.append(makeEvent(kind: "notified", on: d1, minute: 601))
                try repo.append(makeEvent(kind: "escalated", on: d1, minute: 660))
                try repo.append(makeEvent(kind: "completed", on: d1, minute: 670))
                try repo.append(makeEvent(kind: "escalated", on: d2, minute: 600))

                try expectEqual(try repo.strictEscalationCount(on: d1), 2)
                try expectEqual(try repo.strictEscalationCount(on: d2), 1)
                try expectEqual(try repo.strictEscalationCount(on: day(2024, 1, 17)), 0)
            },

            TestCase(name: "Events - consecutiveLongPressSkips 从最新往回数连续段") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteReminderEventRepository(database: db)
                let d = day(2024, 1, 15)
                let longPress = SkipReason.longPressExit.rawValue
                let userAction = SkipReason.userAction.rawValue

                try repo.append(makeEvent(kind: "skipped", reason: longPress, on: d, minute: 540))
                try repo.append(makeEvent(kind: "skipped", reason: longPress, on: d, minute: 550))
                try repo.append(makeEvent(kind: "skipped", reason: userAction, on: d, minute: 560))
                try repo.append(makeEvent(kind: "skipped", reason: longPress, on: d, minute: 570))
                try expectEqual(try repo.consecutiveLongPressSkips(on: d), 1,
                                "最新 1 条为长按退出，再往前是 userAction")

                try repo.append(makeEvent(kind: "skipped", reason: longPress, on: d, minute: 580))
                try expectEqual(try repo.consecutiveLongPressSkips(on: d), 2,
                                "最新连续 2 条长按退出")

                // 非 skipped 事件不应打断 skipped 序列
                try repo.append(makeEvent(kind: "notified", on: d, minute: 585))
                try expectEqual(try repo.consecutiveLongPressSkips(on: d), 2)

                // 最新一条是 userAction → 0
                try repo.append(makeEvent(kind: "skipped", reason: userAction, on: d, minute: 590))
                try expectEqual(try repo.consecutiveLongPressSkips(on: d), 0)
                try expectEqual(try repo.consecutiveLongPressSkips(on: day(2024, 1, 16)), 0)
            },

            // MARK: - SettingsStore

            TestCase(name: "SettingsStore - 空库返回默认设置") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let store = SettingsStore(database: db)
                try expectEqual(store.settings, AppSettings(), "空库应返回默认 AppSettings")
                try expectEqual(store.current(), AppSettings())
                try expectEqual(store.settings.goal.dailyGoalMl, 2000)
            },

            TestCase(name: "SettingsStore - update 合法值持久化并跨实例读取") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let store = SettingsStore(database: db)
                var next = store.settings
                next.goal.dailyGoalMl = 2500
                next.schedule.intervalMinutes = 30
                let saved = try store.update(next)

                try expectEqual(saved.goal.dailyGoalMl, 2500)
                try expectEqual(store.settings.goal.dailyGoalMl, 2500)
                try expectEqual(store.settings.schedule.intervalMinutes, 30)

                let reopened = SettingsStore(database: db)
                try expectEqual(reopened.settings.goal.dailyGoalMl, 2500, "重新打开应读到已保存目标")
                try expectEqual(reopened.settings.schedule.intervalMinutes, 30)
            },

            TestCase(name: "SettingsStore - update 非法值抛错且不落库") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let store = SettingsStore(database: db)
                var bad = store.settings
                bad.goal.dailyGoalMl = 100

                var caughtErrors: [SettingsField: String]?
                do {
                    _ = try store.update(bad)
                    throw TestError.assertionFailed("非法 dailyGoalMl 应抛错")
                } catch let SettingsError.invalid(errors) {
                    caughtErrors = errors
                }
                let errors = try expectNotNil(caughtErrors, "应抛出 SettingsError.invalid")
                try expectNotNil(errors[.dailyGoalMl], "错误应包含 dailyGoalMl")

                try expectEqual(store.settings.goal.dailyGoalMl, 2000, "内存缓存不应改变")
                let rows = try db.query("SELECT COUNT(*) AS c FROM settings;")
                try expectEqual(rows.first?.int("c"), 0, "校验失败不应写入 settings 表")
                let reopened = SettingsStore(database: db)
                try expectEqual(reopened.settings.goal.dailyGoalMl, 2000)
            },

            TestCase(name: "SettingsStore - update 非法 schedule 抛错") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let store = SettingsStore(database: db)
                var bad = store.settings
                bad.schedule.intervalMinutes = 5

                var threw = false
                do {
                    _ = try store.update(bad)
                } catch let SettingsError.invalid(errors) {
                    threw = errors[.interval] != nil
                }
                try expect(threw, "interval=5 应报 interval 错误")
                try expectEqual(store.settings.schedule.intervalMinutes, 30, "缓存不变")
            },

            TestCase(name: "SettingsStore - updateUnvalidated 跳过校验并持久化") {
                let (db, _, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let store = SettingsStore(database: db)
                try store.updateUnvalidated { settings in
                    settings.goal.dailyGoalMl = 100
                    settings.pause.pauseUntil = Date(timeIntervalSince1970: 1_700_000_000)
                }
                try expectEqual(store.settings.goal.dailyGoalMl, 100, "未校验值应生效")

                let reopened = SettingsStore(database: db)
                try expectEqual(reopened.settings.goal.dailyGoalMl, 100, "未校验值应持久化")
                try expectEqual(reopened.settings.pause.pauseUntil,
                                Date(timeIntervalSince1970: 1_700_000_000))
            }
        ])
    }
}
