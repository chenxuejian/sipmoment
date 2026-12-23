import Foundation
import SipMomentKit

enum ProgressServiceTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    // MARK: - FakeClock

    private final class FakeClock: Clock {
        var now: Date

        init(now: Date) {
            self.now = now
        }

        func monotonicNow() -> ContinuousClock.Instant {
            ContinuousClock().now
        }

        func sleep(until deadline: Date) async throws {
            if deadline > now { now = deadline }
        }
    }

    // MARK: - 环境

    private struct Context {
        let tmp: URL
        let db: Database
        let intake: SQLiteIntakeRepository
        let summaries: SQLiteDaySummaryRepository
        let events: SQLiteReminderEventRepository
        let settingsStore: SettingsStore
        let clock: FakeClock
        let stateStore: ReminderStateStore
        let service: ProgressService
    }

    @MainActor
    private static func makeContext(nowMinute: Int = 600, on date: LocalDate = day) throws -> Context {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sipmoment-test-\(UUID().uuidString)")
        let paths = AppPaths(baseDirectory: tmp)
        try paths.prepare()
        let db = try Database(path: paths.databaseURL.path)
        try Migrations.migrate(db)
        let intake = SQLiteIntakeRepository(database: db)
        let summaries = SQLiteDaySummaryRepository(database: db)
        let events = SQLiteReminderEventRepository(database: db)
        let settingsStore = SettingsStore(database: db)
        let clock = FakeClock(now: cal.date(on: date, minuteOfDay: nowMinute))
        let stateStore = ReminderStateStore(day: date)
        let service = ProgressService(intake: intake,
                                      summaries: summaries,
                                      events: events,
                                      settingsStore: settingsStore,
                                      stateStore: stateStore,
                                      clock: clock,
                                      calendar: cal,
                                      tasks: [])
        return Context(tmp: tmp, db: db, intake: intake, summaries: summaries,
                       events: events, settingsStore: settingsStore, clock: clock,
                       stateStore: stateStore, service: service)
    }

    // MARK: - 数据构造

    private static func at(_ minute: Int, on date: LocalDate = day) -> Date {
        cal.date(on: date, minuteOfDay: minute)
    }

    private static func makeEntry(id: String = UUID().uuidString.lowercased(),
                                  minute: Int,
                                  amount: Int,
                                  on date: LocalDate = day) -> IntakeEntry {
        let t = cal.date(on: date, minuteOfDay: minute)
        return IntakeEntry(id: id,
                           occurredAtUTC: t,
                           localDate: date,
                           amountMl: amount,
                           source: .quickAdd,
                           createdAtUTC: t)
    }

    private static func waterCheckpoints(on date: LocalDate = day) -> [Checkpoint] {
        CheckpointGenerator.checkpoints(for: date, schedule: .default, interval: 60,
                                        taskID: TaskIDs.water, calendar: cal)
    }

    private static func makeEvent(id: String = UUID().uuidString.lowercased(),
                                  checkpointID: String?,
                                  kind: String,
                                  reason: String? = nil,
                                  minute: Int,
                                  on date: LocalDate = day,
                                  snoozeCount: Int? = nil,
                                  drankMl: Int? = nil) -> EventRecord {
        EventRecord(id: id,
                    checkpointID: checkpointID,
                    taskID: TaskIDs.water,
                    kind: kind,
                    stateBefore: nil,
                    stateAfter: nil,
                    reason: reason,
                    localDate: date,
                    occurredAtUTC: cal.date(on: date, minuteOfDay: minute),
                    expectedMl: nil,
                    drankMl: drankMl,
                    shortfallMl: nil,
                    snoozeCount: snoozeCount)
    }

    static var suite: TestSuite {
        TestSuite(name: "ProgressService", cases: [

            // MARK: - ProgressService

            TestCase(name: "Progress - 无记录时 refresh 快照各字段正确") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }

                    ctx.service.refresh()
                    let s = ctx.service.snapshot
                    try expectEqual(s.localDate, day)
                    try expectEqual(s.goalMl, 2000)
                    try expectEqual(s.drankMl, 0)
                    try expectEqual(s.expectedMl, 375, "10:00 应已过 90/480 活跃分钟 → 375ml")
                    try expectEqual(s.shortfallMl, 375)
                    try expectEqual(s.percent, 0)
                    try expectEqual(s.achievement, 0)
                    try expect(!s.isGoalReached)
                    try expectEqual(s.overMl, 0)
                    try expectEqual(s.entries.count, 0)
                    try expect(!s.undoAvailable)
                    try expectNil(s.nextCheckpoint)
                    try expectNil(s.minutesToNextCheckpoint)
                    try expectEqual(s.minutesToEndOfWorkday, 480)
                    try expect(!s.isPaused)
                    try expectNil(s.pauseUntil)
                    try expect(!s.strictModeEnabled)
                    try expect(!s.strictDegraded)
                    try expectEqual(s.taskLines.count, 0)
                    try expectNil(s.badgeMessage)
                    try expectEqual(s.checkpointsTotal, 0)
                    try expectEqual(s.stats, CheckpointStats())
                    try expectEqual(s.now, ctx.clock.now)
                }
            },

            TestCase(name: "Progress - 有记录时 drank/achievement/percent/shortfall/entries 正确") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    let yesterday = day.adding(days: -1, in: cal)
                    try ctx.intake.append(makeEntry(id: "prev", minute: 600, amount: 500, on: yesterday))
                    let e1 = makeEntry(id: "e1", minute: 540, amount: 250)
                    let e2 = makeEntry(id: "e2", minute: 600, amount: 150)
                    try ctx.intake.append(e1)
                    try ctx.intake.append(e2)

                    ctx.service.refresh()
                    let s = ctx.service.snapshot
                    try expectEqual(s.drankMl, 400, "只统计当日：250+150")
                    try expectEqual(s.goalMl, 2000)
                    try expectEqual(s.expectedMl, 375)
                    try expectEqual(s.shortfallMl, 0, "已喝超过期望值，缺口为 0")
                    try expectEqual(s.achievement, 400.0 / 2000.0)
                    try expectEqual(s.percent, 20)
                    try expect(!s.isGoalReached)
                    try expectEqual(s.overMl, 0)
                    try expectEqual(s.entries.count, 2)
                    try expectEqual(s.entries.map { $0.id }, ["e2", "e1"], "entries 按时间降序")
                    try expect(s.undoAvailable, "有记录应可撤销")
                }
            },

            TestCase(name: "Progress - 达标时 isGoalReached/overMl/percent 正确") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    try ctx.intake.append(makeEntry(id: "e1", minute: 540, amount: 1200))
                    try ctx.intake.append(makeEntry(id: "e2", minute: 600, amount: 1000))

                    ctx.service.refresh()
                    let s = ctx.service.snapshot
                    try expectEqual(s.drankMl, 2200)
                    try expect(s.isGoalReached, "超过目标应达标")
                    try expectEqual(s.overMl, 200, "overMl = drank - goal")
                    try expectEqual(s.achievement, 2200.0 / 2000.0)
                    try expectEqual(s.percent, 100, "percent 封顶 100")
                    try expectEqual(s.shortfallMl, 0)
                    try expect(s.undoAvailable)

                    let mb = ctx.service.menuBarSnapshot(badgeCount: 2)
                    try expectEqual(mb.drankMl, 2200)
                    try expectEqual(mb.goalMl, 2000)
                    try expectEqual(mb.percent, 100)
                    try expect(!mb.isPaused)
                    try expect(mb.isGoalReached)
                    try expectEqual(mb.badgeCount, 2)
                    try expectEqual(mb.accessibilityLabel,
                                    "饮刻：已喝 2200 毫升，目标 2000 毫升，今日达标")
                }
            },

            TestCase(name: "Progress - menuBarSnapshot 未达标与暂停文案") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }

                    ctx.service.refresh()
                    let mb = ctx.service.menuBarSnapshot(badgeCount: 2)
                    try expectEqual(mb.drankMl, 0)
                    try expectEqual(mb.goalMl, 2000)
                    try expectEqual(mb.percent, 0)
                    try expect(!mb.isPaused)
                    try expect(!mb.isGoalReached)
                    try expectEqual(mb.badgeCount, 2)
                    try expectEqual(mb.accessibilityLabel,
                                    "饮刻：已喝 0 毫升，目标 2000 毫升，还差 375 毫升")

                    let pauseUntil = ctx.clock.now.addingTimeInterval(3600)
                    var settings = ctx.settingsStore.settings
                    settings.pause.pauseUntil = pauseUntil
                    _ = try ctx.settingsStore.update(settings)
                    ctx.service.refresh()
                    let paused = ctx.service.snapshot
                    try expect(paused.isPaused, "应处于暂停")
                    try expectEqual(paused.pauseUntil, pauseUntil)
                    let pausedMB = ctx.service.menuBarSnapshot(badgeCount: 1)
                    try expect(pausedMB.isPaused)
                    try expectEqual(pausedMB.badgeCount, 1)
                    try expectEqual(pausedMB.accessibilityLabel,
                                    "饮刻：已喝 0 毫升，目标 2000 毫升，还差 375 毫升，已暂停")
                }
            },

            TestCase(name: "Progress - nextCheckpoint 跳过终态并计算剩余分钟与检查点统计") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    let cps = waterCheckpoints()
                    try expectEqual(cps.count, 10, "默认应生成 10 个检查点")
                    ctx.stateStore.replaceCheckpoints(cps)
                    ctx.stateStore.replaceStates([
                        cps[0].id: .completed(entryID: "e0", amountMl: 250),
                        cps[1].id: .completed(entryID: "e1", amountMl: 250),
                        cps[2].id: .completed(entryID: "e2", amountMl: 250),
                        cps[3].id: .skipped(reason: .userAction)
                    ])

                    ctx.service.refresh()
                    let s = ctx.service.snapshot
                    let next = try expectNotNil(s.nextCheckpoint, "应找到下一个检查点")
                    try expectEqual(next.id, "water-2024-01-15-13:30",
                                    "10:30/11:30 已终态，下一个应为 13:30")
                    try expectEqual(s.minutesToNextCheckpoint, 210, "10:00 → 13:30 为 210 分钟")
                    try expectEqual(s.checkpointsTotal, 10)
                    try expectEqual(s.stats.total, 10)
                    try expectEqual(s.stats.completed, 3)
                    try expectEqual(s.stats.skipped, 1)
                    try expectEqual(s.stats.missed, 0)

                    ctx.stateStore.replaceStates([
                        cps[0].id: .completed(entryID: "e0", amountMl: 250),
                        cps[1].id: .completed(entryID: "e1", amountMl: 250),
                        cps[2].id: .completed(entryID: "e2", amountMl: 250),
                        cps[3].id: .skipped(reason: .userAction),
                        cps[4].id: .missed(reason: .responseWindow)
                    ])
                    ctx.service.refresh()
                    let s2 = ctx.service.snapshot
                    try expectEqual(s2.nextCheckpoint?.id, "water-2024-01-15-14:30")
                    try expectEqual(s2.minutesToNextCheckpoint, 270)
                    try expectEqual(s2.stats.missed, 1)
                }
            },

            TestCase(name: "Progress - summaries(lastDays: 7) 升序 7 天且缺失日补零") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }

                    var settings = ctx.settingsStore.settings
                    settings.goal.dailyGoalMl = 2400
                    _ = try ctx.settingsStore.update(settings)

                    let today = day
                    let threeDaysAgo = day.adding(days: -3, in: cal)
                    try ctx.summaries.upsert(DaySummary(localDate: threeDaysAgo, goalMl: 2000,
                                                        totalMl: 500, entryCount: 2,
                                                        achievementRate: 0.25, metGoal: false))
                    try ctx.summaries.upsert(DaySummary(localDate: today, goalMl: 2400,
                                                        totalMl: 400, entryCount: 2,
                                                        achievementRate: 400.0 / 2400.0,
                                                        metGoal: false))

                    let result = ctx.service.summaries(lastDays: 7)
                    try expectEqual(result.count, 7, "应返回 7 天")
                    try expectEqual(result.first?.localDate.iso, "2024-01-09")
                    try expectEqual(result.last?.localDate.iso, "2024-01-15")
                    for index in 1..<result.count {
                        try expect(result[index - 1].localDate < result[index].localDate,
                                   "应按日期升序")
                    }

                    let missing = result[0]
                    try expectEqual(missing.localDate, LocalDate(year: 2024, month: 1, day: 9))
                    try expectEqual(missing.totalMl, 0, "缺失日补 0")
                    try expectEqual(missing.entryCount, 0)
                    try expectEqual(missing.goalMl, 2400, "补零行使用当前目标")
                    try expect(!missing.metGoal)

                    let existingOld = result[3]
                    try expectEqual(existingOld.localDate, threeDaysAgo)
                    try expectEqual(existingOld.totalMl, 500)
                    try expectEqual(existingOld.goalMl, 2000, "已有汇总保留历史目标")

                    try expectEqual(result[6].localDate, today)
                    try expectEqual(result[6].totalMl, 400)
                    try expectEqual(result[6].goalMl, 2400)

                    let oneDay = ctx.service.summaries(lastDays: 1)
                    try expectEqual(oneDay.count, 1)
                    try expectEqual(oneDay.first?.localDate, today)
                    try expectEqual(oneDay.first?.totalMl, 400)
                }
            },

            TestCase(name: "Progress - recomputeSummary 写入当日汇总并保留已有目标") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    let cps = waterCheckpoints()
                    ctx.stateStore.replaceCheckpoints(cps)
                    ctx.stateStore.replaceStates([
                        cps[0].id: .completed(entryID: "e0", amountMl: 250),
                        cps[1].id: .skipped(reason: .userAction),
                        cps[2].id: .missed(reason: .responseWindow)
                    ])
                    try ctx.intake.append(makeEntry(id: "e1", minute: 540, amount: 250))
                    try ctx.intake.append(makeEntry(id: "e2", minute: 600, amount: 150))
                    // 预置历史目标，验证重算保留 existing.goalMl
                    try ctx.summaries.upsert(DaySummary(localDate: day, goalMl: 1500))

                    ctx.service.recomputeSummary(for: day)

                    let summary = try expectNotNil(try ctx.summaries.summary(on: day), "应写入汇总")
                    try expectEqual(summary.localDate, day)
                    try expectEqual(summary.goalMl, 1500, "应保留已有汇总的 goalMl")
                    try expectEqual(summary.totalMl, 400)
                    try expectEqual(summary.entryCount, 2)
                    try expectEqual(summary.achievementRate, 400.0 / 1500.0)
                    try expect(!summary.metGoal)
                    try expectEqual(summary.firstEntryAtUTC, at(540))
                    try expectEqual(summary.lastEntryAtUTC, at(600))
                    try expectEqual(summary.checkpointsTotal, 10)
                    try expectEqual(summary.checkpointsCompleted, 1)
                    try expectEqual(summary.checkpointsSkipped, 1)
                    try expectEqual(summary.checkpointsMissed, 1)
                    try expectEqual(summary.strictTriggered, 0)
                    try expectEqual(summary.computedAtUTC, ctx.clock.now)
                }
            },

            TestCase(name: "Progress - recomputeSummary 历史日从事件统计检查点") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    let yesterday = day.adding(days: -1, in: cal)
                    try ctx.intake.append(makeEntry(id: "y1", minute: 600, amount: 300, on: yesterday))
                    try ctx.events.append(makeEvent(checkpointID: "cp1", kind: "completed",
                                                    reason: "entry-y", minute: 540, on: yesterday,
                                                    drankMl: 300))
                    try ctx.events.append(makeEvent(checkpointID: "cp2", kind: "skipped",
                                                    reason: SkipReason.userAction.rawValue,
                                                    minute: 550, on: yesterday))
                    try ctx.events.append(makeEvent(checkpointID: "cp3", kind: "missed",
                                                    reason: MissReason.responseWindow.rawValue,
                                                    minute: 560, on: yesterday))
                    try ctx.events.append(makeEvent(checkpointID: "cp4", kind: "escalated",
                                                    minute: 570, on: yesterday))
                    try ctx.events.append(makeEvent(checkpointID: "cp5", kind: "notified",
                                                    minute: 580, on: yesterday))

                    ctx.service.recomputeSummary(for: yesterday)
                    let summary = try expectNotNil(try ctx.summaries.summary(on: yesterday))
                    try expectEqual(summary.goalMl, 2000, "无已有汇总时使用当前目标")
                    try expectEqual(summary.totalMl, 300)
                    try expectEqual(summary.entryCount, 1)
                    try expectEqual(summary.checkpointsTotal, 3, "只统计有终态的检查点")
                    try expectEqual(summary.checkpointsCompleted, 1)
                    try expectEqual(summary.checkpointsSkipped, 1)
                    try expectEqual(summary.checkpointsMissed, 1)
                    try expectEqual(summary.strictTriggered, 1, "escalated 计数")
                    try expectEqual(summary.computedAtUTC, ctx.clock.now)
                }
            },

            TestCase(name: "Progress - 暂停/严格模式/降级/badgeMessageProvider 透传") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    let pauseUntil = ctx.clock.now.addingTimeInterval(3600)
                    let degradedUntil = ctx.clock.now.addingTimeInterval(600)
                    var settings = ctx.settingsStore.settings
                    settings.pause.pauseUntil = pauseUntil
                    settings.reminder.style = .strict
                    settings.reminder.strictModeDegradedUntil = degradedUntil
                    _ = try ctx.settingsStore.update(settings)
                    ctx.service.badgeMessageProvider = { "还有 2 个待处理" }

                    ctx.service.refresh()
                    let s = ctx.service.snapshot
                    try expect(s.isPaused)
                    try expectEqual(s.pauseUntil, pauseUntil)
                    try expect(s.strictModeEnabled, "style=strict 应开启 strictModeEnabled")
                    try expect(s.strictDegraded, "降级时间未过应为 true")
                    try expectEqual(s.badgeMessage, "还有 2 个待处理")

                    var cleared = ctx.settingsStore.settings
                    cleared.pause.pauseUntil = nil
                    cleared.reminder.style = .gentle
                    cleared.reminder.strictModeDegradedUntil = nil
                    _ = try ctx.settingsStore.update(cleared)
                    ctx.service.badgeMessageProvider = nil
                    ctx.service.refresh()
                    let s2 = ctx.service.snapshot
                    try expect(!s2.isPaused)
                    try expectNil(s2.pauseUntil)
                    try expect(!s2.strictModeEnabled)
                    try expect(!s2.strictDegraded)
                    try expectNil(s2.badgeMessage)
                }
            },

            // MARK: - ReminderStateStore

            TestCase(name: "ReminderStateStore - 读写检查点与状态、默认 planned") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    let store = ctx.stateStore
                    let cps = waterCheckpoints()
                    let eyeCP = Checkpoint(id: "eye-1", taskID: TaskIDs.eyeRest, localDate: day,
                                           at: at(585), kind: .regular, sequence: 0)
                    store.replaceCheckpoints(cps + [eyeCP])

                    try expectEqual(store.checkpoints.count, 11)
                    try expectEqual(store.checkpoints(for: TaskIDs.water).count, 10)
                    try expectEqual(store.checkpoints(for: TaskIDs.eyeRest).map { $0.id }, ["eye-1"])
                    let water = store.checkpoints(for: TaskIDs.water)
                    for index in 1..<water.count {
                        try expect(water[index - 1].at < water[index].at, "同任务检查点按时间升序")
                    }

                    try expectEqual(store.state(of: cps[0].id), .planned, "未知检查点默认 planned")
                    let completed = ReminderState.completed(entryID: "e1", amountMl: 250)
                    store.replaceStates([cps[0].id: completed])
                    try expectEqual(store.state(of: cps[0].id), completed)
                    try expectEqual(store.state(of: cps[1].id), .planned)
                    try expectEqual(store.currentDay, day)
                    let yesterday = day.adding(days: -1, in: cal)
                    store.setDay(yesterday)
                    try expectEqual(store.currentDay, yesterday)
                }
            },

            TestCase(name: "ReminderStateStore - nextCheckpoint 跳过终态并支持 taskID 过滤") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    let store = ctx.stateStore
                    let cps = waterCheckpoints()
                    let eyeCP = Checkpoint(id: "eye-1", taskID: TaskIDs.eyeRest, localDate: day,
                                           at: at(585), kind: .regular, sequence: 0)
                    store.replaceCheckpoints(cps + [eyeCP])

                    let beforeWork = at(500)
                    try expectEqual(store.nextCheckpoint(after: beforeWork)?.id, cps[0].id,
                                    "不过滤时取最早未终态（08:30）")
                    try expectEqual(store.nextCheckpoint(after: beforeWork, taskID: TaskIDs.water)?.id,
                                    cps[0].id)
                    try expectEqual(store.nextCheckpoint(after: beforeWork, taskID: TaskIDs.eyeRest)?.id,
                                    "eye-1")

                    store.replaceStates([
                        cps[0].id: .completed(entryID: "e0", amountMl: 250),
                        cps[1].id: .skipped(reason: .userAction),
                        cps[2].id: .missed(reason: .responseWindow)
                    ])
                    try expectEqual(store.nextCheckpoint(after: beforeWork, taskID: TaskIDs.water)?.id,
                                    cps[3].id, "前三个已终态，应跳到第 4 个")
                    try expectEqual(store.nextCheckpoint(after: at(700), taskID: TaskIDs.water)?.id,
                                    cps[4].id, "now 之后的第一个未终态")
                    try expectNil(store.nextCheckpoint(after: at(1100)), "下班后无下一个")
                }
            },

            TestCase(name: "ReminderStateStore - activeCheckpoint 返回最近活跃状态") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    let store = ctx.stateStore
                    let cps = waterCheckpoints()
                    let eyeCP = Checkpoint(id: "eye-1", taskID: TaskIDs.eyeRest, localDate: day,
                                           at: at(585), kind: .regular, sequence: 0)
                    store.replaceCheckpoints(cps + [eyeCP])

                    try expectNil(store.activeCheckpoint(), "无活跃状态时应为 nil")

                    let notified0 = ReminderState.notified(deliveryID: "d0", notifiedAt: at(510),
                                                           snoozeCount: 0)
                    let escalated1 = ReminderState.escalated(windowID: "w1", shownAt: at(570),
                                                             unlockableAt: at(580))
                    let snoozed3 = ReminderState.snoozed(until: at(700), count: 1,
                                                         originCheckpointID: cps[3].id)
                    let eyeNotified = ReminderState.notified(deliveryID: "de", notifiedAt: at(585),
                                                             snoozeCount: 0)
                    store.replaceStates([
                        cps[0].id: notified0,
                        cps[1].id: escalated1,
                        cps[2].id: .completed(entryID: "e2", amountMl: 250),
                        cps[3].id: snoozed3,
                        "eye-1": eyeNotified
                    ])
                    try expectEqual(store.activeCheckpoint()?.id, cps[3].id,
                                    "活跃检查点中 at 最晚的是 11:30")

                    store.replaceStates([
                        cps[0].id: notified0,
                        cps[1].id: escalated1,
                        cps[2].id: .completed(entryID: "e2", amountMl: 250),
                        "eye-1": eyeNotified
                    ])
                    try expectEqual(store.activeCheckpoint()?.id, "eye-1")

                    store.replaceStates([
                        cps[0].id: notified0,
                        cps[2].id: .completed(entryID: "e2", amountMl: 250)
                    ])
                    try expectEqual(store.activeCheckpoint()?.id, cps[0].id)

                    store.replaceStates([cps[2].id: .completed(entryID: "e2", amountMl: 250)])
                    try expectNil(store.activeCheckpoint(), "只有终态时无活跃检查点")
                }
            },

            TestCase(name: "ReminderStateStore - stats(for:) 统计 total/completed/skipped/missed") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    let store = ctx.stateStore
                    let cps = waterCheckpoints()
                    let eyeCP = Checkpoint(id: "eye-1", taskID: TaskIDs.eyeRest, localDate: day,
                                           at: at(585), kind: .regular, sequence: 0)
                    store.replaceCheckpoints(cps + [eyeCP])
                    store.replaceStates([
                        cps[0].id: .completed(entryID: "e0", amountMl: 250),
                        cps[1].id: .skipped(reason: .longPressExit),
                        cps[2].id: .missed(reason: .idle),
                        "eye-1": .completed(entryID: "ee", amountMl: 0)
                    ])

                    let water = store.stats(for: TaskIDs.water)
                    try expectEqual(water.total, 10, "water 共 10 个检查点")
                    try expectEqual(water.completed, 1)
                    try expectEqual(water.skipped, 1)
                    try expectEqual(water.missed, 1)
                    try expectEqual(water.strictTriggered, 0, "store 统计不计算 strictTriggered")

                    let all = store.stats()
                    try expectEqual(all.total, 11)
                    try expectEqual(all.completed, 2)
                    try expectEqual(all.skipped, 1)
                    try expectEqual(all.missed, 1)

                    let eye = store.stats(for: TaskIDs.eyeRest)
                    try expectEqual(eye.total, 1)
                    try expectEqual(eye.completed, 1)
                    try expectEqual(eye.skipped, 0)
                    try expectEqual(eye.missed, 0)
                }
            },

            TestCase(name: "ReminderStateStore.rebuild - 从事件序列重建各状态") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    let settings = AppSettings()

                    let formatter = ISO8601DateFormatter()
                    formatter.formatOptions = [.withInternetDateTime]
                    formatter.timeZone = TimeZone(secondsFromGMT: 0)
                    let snoozeUntil = Date(timeIntervalSince1970: 1_700_000_000)
                    let untilString = formatter.string(from: snoozeUntil)

                    let events: [EventRecord] = [
                        // cpA：故意乱序传入 completed 在 notified 之前，按时间排序后 completed 生效
                        makeEvent(id: "a2", checkpointID: "cpA", kind: "completed",
                                  reason: "entry-1", minute: 605, drankMl: 250),
                        makeEvent(id: "a1", checkpointID: "cpA", kind: "notified",
                                  minute: 600, snoozeCount: 0),
                        // cpB：skipped longPressExit
                        makeEvent(id: "b1", checkpointID: "cpB", kind: "notified", minute: 600),
                        makeEvent(id: "b2", checkpointID: "cpB", kind: "skipped",
                                  reason: SkipReason.longPressExit.rawValue, minute: 602),
                        // cpC：missed responseWindow
                        makeEvent(id: "c1", checkpointID: "cpC", kind: "missed",
                                  reason: MissReason.responseWindow.rawValue, minute: 603),
                        // cpD：escalated
                        makeEvent(id: "d1", checkpointID: "cpD", kind: "escalated", minute: 604),
                        // cpE：snoozed，reason 为 ISO8601
                        makeEvent(id: "e1", checkpointID: "cpE", kind: "snoozed",
                                  reason: untilString, minute: 605, snoozeCount: 1),
                        // cpF：snoozed，reason 缺失 → 回退 occurred + snoozeMinutes
                        makeEvent(id: "f1", checkpointID: "cpF", kind: "snoozed",
                                  minute: 606, snoozeCount: 2),
                        // cpG：notified 带 snoozeCount
                        makeEvent(id: "g1", checkpointID: "cpG", kind: "notified",
                                  minute: 607, snoozeCount: 1),
                        // cpH：preNotice
                        makeEvent(id: "h1", checkpointID: "cpH", kind: "preNotice", minute: 608),
                        // cpI：planned
                        makeEvent(id: "i1", checkpointID: "cpI", kind: "planned", minute: 609),
                        // 无 checkpointID 的事件应被忽略
                        makeEvent(id: "sys1", checkpointID: nil, kind: "strictDailyCap", minute: 610),
                        // 未知 kind 不产生状态
                        makeEvent(id: "j1", checkpointID: "cpJ", kind: "weirdKind", minute: 611)
                    ]

                    let rebuilt = ReminderStateStore.rebuild(from: events, settings: settings)
                    try expectEqual(rebuilt.count, 9, "应重建 9 个检查点状态")

                    let a: ReminderState = .completed(entryID: "entry-1", amountMl: 250)
                    let b: ReminderState = .skipped(reason: .longPressExit)
                    let c: ReminderState = .missed(reason: .responseWindow)
                    let d: ReminderState = .escalated(windowID: "win-d1",
                                                      shownAt: at(604),
                                                      unlockableAt: at(604).addingTimeInterval(ReminderConstants.strictUnlockDelaySeconds))
                    let e: ReminderState = .snoozed(until: snoozeUntil, count: 1,
                                                    originCheckpointID: "cpE")
                    let f: ReminderState = .snoozed(until: at(606).addingTimeInterval(15 * 60),
                                                    count: 2, originCheckpointID: "cpF")
                    let g: ReminderState = .notified(deliveryID: "g1", notifiedAt: at(607),
                                                     snoozeCount: 1)
                    let h: ReminderState = .preNotice
                    let i: ReminderState = .planned

                    try expectEqual(rebuilt["cpA"], a, "completed 应覆盖更早的 notified")
                    try expectEqual(rebuilt["cpB"], b)
                    try expectEqual(rebuilt["cpC"], c)
                    try expectEqual(rebuilt["cpD"], d)
                    try expectEqual(rebuilt["cpE"], e, "snoozed.until 应从 reason 的 ISO8601 读回")
                    try expectEqual(rebuilt["cpF"], f, "reason 缺失时回退 occurred + snoozeMinutes")
                    try expectEqual(rebuilt["cpG"], g)
                    try expectEqual(rebuilt["cpH"], h)
                    try expectEqual(rebuilt["cpI"], i)
                    try expectNil(rebuilt["cpJ"], "未知 kind 不应产生状态")
                    try expectNil(rebuilt["sys1"])
                }
            },

            TestCase(name: "ReminderStateStore.stats(fromEvents:) - 终态取最后一次并计 escalated") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext(nowMinute: 600)
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }

                    let events: [EventRecord] = [
                        makeEvent(id: "1", checkpointID: "cp1", kind: "completed",
                                  reason: "entry-1", minute: 600, drankMl: 250),
                        makeEvent(id: "2", checkpointID: "cp2", kind: "completed",
                                  reason: "entry-2", minute: 601, drankMl: 250),
                        makeEvent(id: "3", checkpointID: "cp2", kind: "missed",
                                  reason: MissReason.responseWindow.rawValue, minute: 605),
                        makeEvent(id: "4", checkpointID: "cp3", kind: "skipped",
                                  reason: SkipReason.userAction.rawValue, minute: 602),
                        makeEvent(id: "5", checkpointID: "cp4", kind: "notified", minute: 603),
                        makeEvent(id: "6", checkpointID: "cp5", kind: "escalated", minute: 604),
                        makeEvent(id: "7", checkpointID: nil, kind: "escalated", minute: 606),
                        makeEvent(id: "8", checkpointID: nil, kind: "completed", minute: 607)
                    ]

                    let stats = ReminderStateStore.stats(fromEvents: events)
                    try expectEqual(stats.total, 3, "只统计有终态事件的检查点")
                    try expectEqual(stats.completed, 1, "cp2 最后一次终态是 missed")
                    try expectEqual(stats.skipped, 1)
                    try expectEqual(stats.missed, 1)
                    try expectEqual(stats.strictTriggered, 2, "两条 escalated 均计入（含无 checkpointID）")

                    try expectEqual(ReminderStateStore.stats(fromEvents: []), CheckpointStats(),
                                    "空事件返回全零统计")
                }
            }
        ])
    }
}
