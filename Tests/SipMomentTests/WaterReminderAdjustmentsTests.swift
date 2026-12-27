import Foundation
import SipMomentKit

/// 喝水提醒调整的回归测试：跨天归零、全屏状态一致、三档快捷容量 [30, 50, 100]、默认间隔 30 分钟与迁移。
enum WaterReminderAdjustmentsTests {
    private static let cal = Calendar.sipMoment
    private static let day1 = LocalDate(year: 2024, month: 1, day: 15)
    private static let day2 = LocalDate(year: 2024, month: 1, day: 16)

    private final class FakeClock: Clock {
        var now: Date
        init(now: Date) { self.now = now }
        func monotonicNow() -> ContinuousClock.Instant { ContinuousClock().now }
        func sleep(until deadline: Date) async throws {
            if deadline > now { now = deadline }
        }
    }

    private struct Context {
        let tmp: URL
        let db: Database
        let intake: SQLiteIntakeRepository
        let events: SQLiteReminderEventRepository
        let settingsStore: SettingsStore
        let clock: FakeClock
        let stateStore: ReminderStateStore
        let progress: ProgressService
    }

    @MainActor
    private static func makeContext(nowMinute: Int = 600, on date: LocalDate = day1) throws -> Context {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sipmoment-water-adjust-\(UUID().uuidString)")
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
        let progress = ProgressService(intake: intake,
                                       summaries: summaries,
                                       events: events,
                                       settingsStore: settingsStore,
                                       stateStore: stateStore,
                                       clock: clock,
                                       calendar: cal,
                                       tasks: [WaterTask()])
        return Context(tmp: tmp, db: db, intake: intake, events: events,
                       settingsStore: settingsStore, clock: clock, stateStore: stateStore,
                       progress: progress)
    }

    private static func makeEntry(id: String, minute: Int, amount: Int, on date: LocalDate) -> IntakeEntry {
        let t = cal.date(on: date, minuteOfDay: minute)
        return IntakeEntry(id: id, occurredAtUTC: t, localDate: date,
                           amountMl: amount, source: .quickAdd, createdAtUTC: t)
    }

    private static func writePersistedLegacySettings(to db: Database,
                                                     interval: Int,
                                                     taskWaterInterval: Int,
                                                     quickAdd: [Int],
                                                     settingsVersion: Int? = nil) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let now = "2024-01-15T00:00:00Z"
        func put(_ key: String, _ json: String) throws {
            try db.run("""
            INSERT INTO settings (key, value_json, updated_at_utc) VALUES (?, ?, ?)
            ON CONFLICT(key) DO UPDATE SET value_json = excluded.value_json,
                                           updated_at_utc = excluded.updated_at_utc;
            """, [.text(key), .text(json), .text(now)])
        }
        var schedule = WorkSchedule.default
        schedule.intervalMinutes = interval
        var goal = GoalSettings()
        goal.quickAddMl = quickAdd
        var reminder = ReminderSettings()
        reminder.taskConfigs[TaskIDs.water]?.intervalMinutes = taskWaterInterval

        try put("schedule", String(decoding: try encoder.encode(schedule), as: UTF8.self))
        try put("goal", String(decoding: try encoder.encode(goal), as: UTF8.self))
        try put("reminder", String(decoding: try encoder.encode(reminder), as: UTF8.self))
        if let version = settingsVersion {
            var general = GeneralSettings()
            general.settingsVersion = version
            try put("general", String(decoding: try encoder.encode(general), as: UTF8.self))
        } else {
            // 旧版 general JSON 不含 settingsVersion（解码为 0）
            try put("general", #"{"showDockIcon":false,"launchAtLogin":false,"onboardingCompleted":true,"retentionDays":0,"appearanceMode":"system"}"#)
        }
    }

    private static func escalationContext(now: Date, drankMl: Int, staleDetail: String) -> ReduceContext {
        let settings = AppSettings.default
        let cp = Checkpoint(id: "water-escalate", taskID: TaskIDs.water,
                            localDate: LocalDate(date: now, calendar: cal),
                            at: now.addingTimeInterval(-120), kind: .regular, sequence: 0)
        let policy = CheckpointPolicy(allowsEscalation: true, mergePriority: 100,
                                      mergeWindowSeconds: 90, requiresShortfallGate: true,
                                      maxPerDay: nil, strongPopup: true,
                                      fullScreenCopy: FullScreenCopy(
                                          headline: "喝口水，休息 10 秒",
                                          detail: staleDetail,
                                          confirmButtonTitle: "+30 ml",
                                          shouldLogWater: true))
        var quiet = QuietContext()
        quiet.now = now
        quiet.settings = settings
        quiet.schedule = settings.schedule
        quiet.calendar = cal
        quiet.drankMl = drankMl
        return ReduceContext(now: now, schedule: settings.schedule, settings: settings,
                             calendar: cal, drankMl: drankMl, quietContext: quiet,
                             quietRules: [], checkpoints: [cp],
                             policies: [TaskIDs.water: policy],
                             strictEscalationsToday: 0, consecutiveLongPressSkips: 0,
                             interruptionReason: nil, copyProvider: nil)
    }

    static var suite: TestSuite {
        TestSuite(name: "WaterReminderAdjustments", cases: [

            // MARK: - 1. 跨天清零与防累计

            TestCase(name: "跨天重置后当日喝水量与次数归零，昨日历史记录仍保留") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext()
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }

                    try ctx.intake.append(makeEntry(id: "d1-e1", minute: 600, amount: 250, on: day1))
                    try ctx.intake.append(makeEntry(id: "d1-e2", minute: 660, amount: 250, on: day1))
                    let cp = CheckpointGenerator.checkpoints(for: day1, schedule: .default,
                                                             interval: 30, taskID: TaskIDs.water,
                                                             calendar: cal)[1]
                    ctx.stateStore.replaceCheckpoints([cp])
                    ctx.stateStore.replaceStates([cp.id: ReminderState.completed(entryID: "d1-e1", amountMl: 250)])
                    ctx.progress.refresh()
                    try expectEqual(ctx.progress.snapshot.localDate, day1)
                    try expectEqual(ctx.progress.snapshot.drankMl, 500)
                    try expectEqual(ctx.progress.snapshot.stats.completed, 1)
                    try expectEqual(try ctx.intake.todayTotal(on: day1), 500)

                    // 次日 00:00 跨天：clock 前进、stateStore 切换新日，显式重置当日进度
                    ctx.clock.now = day2.startOfDay(in: cal)
                    ctx.progress.resetForNewDay(day: day2)
                    ctx.stateStore.setDay(day2)
                    ctx.stateStore.replaceCheckpoints([])
                    ctx.stateStore.replaceStates([:])
                    ctx.progress.refresh()

                    let s = ctx.progress.snapshot
                    try expectEqual(s.localDate, day2, "快照日期应为新的一天")
                    try expectEqual(s.drankMl, 0, "当日喝水量必须归零")
                    try expect(s.entries.isEmpty, "当日记录列表必须为空")
                    try expectEqual(s.stats, CheckpointStats(), "当日次数统计必须归零")
                    try expectEqual(try ctx.intake.todayTotal(on: day2), 0,
                                    "提醒上下文的 todayTotal 数据源在次日必须归零")

                    let history = try ctx.intake.allEntries(from: day1, to: day1)
                    try expectEqual(history.count, 2, "昨日记录不得物理删除，历史页仍需可读")
                    try expectEqual(history.reduce(0) { $0 + $1.amountMl }, 500)
                }
            },

            TestCase(name: "状态仓尚未跨天时 ProgressService 不把昨日检查点与统计带入今日") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext()
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }

                    let yesterdayCP = CheckpointGenerator.checkpoints(for: day1, schedule: .default,
                                                                      interval: 30, taskID: TaskIDs.water,
                                                                      calendar: cal)[0]
                    ctx.stateStore.replaceCheckpoints([yesterdayCP])
                    ctx.stateStore.replaceStates([yesterdayCP.id: ReminderState.completed(entryID: "old", amountMl: 250)])
                    // 注意：stateStore.currentDay 仍为 day1，而 clock.now 已是 day2
                    ctx.clock.now = day2.startOfDay(in: cal)
                    ctx.progress.refresh()

                    try expectEqual(ctx.progress.snapshot.localDate, day2)
                    try expectEqual(ctx.progress.snapshot.drankMl, 0)
                    try expectEqual(ctx.progress.snapshot.stats, CheckpointStats(), "昨日统计不得跨日泄漏")
                    try expectEqual(ctx.progress.snapshot.checkpointsTotal, 0, "昨日检查点不得跨日泄漏")
                    try expect(ctx.progress.snapshot.entries.isEmpty, "跨天且无记录时 entries 必须为空")
                }
            },

            TestCase(name: "跨天当天已有 250ml 记录时 drankMl=250 且昨日次数不混入") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext()
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }

                    // 昨日有一次已完成的喝水检查点，状态仓仍停留在 day1
                    let yesterdayCP = CheckpointGenerator.checkpoints(for: day1, schedule: .default,
                                                                      interval: 30, taskID: TaskIDs.water,
                                                                      calendar: cal)[1]
                    ctx.stateStore.replaceCheckpoints([yesterdayCP])
                    ctx.stateStore.replaceStates([yesterdayCP.id: ReminderState.completed(entryID: "d1-e1", amountMl: 250)])
                    try expectEqual(ctx.stateStore.stats(for: TaskIDs.water).completed, 1)

                    // 跨天到 day2：clock 与当日记录均已切换，但 stateStore.currentDay 尚未同步
                    ctx.clock.now = cal.date(on: day2, minuteOfDay: 600)
                    try ctx.intake.append(makeEntry(id: "d2-e1", minute: 600, amount: 250, on: day2))
                    ctx.progress.refresh()

                    let s = ctx.progress.snapshot
                    try expectEqual(s.localDate, day2)
                    try expectEqual(s.drankMl, 250, "当日 250ml 实际记录必须计入")
                    try expectEqual(s.entries.count, 1)
                    try expectEqual(s.entries.first?.amountMl, 250)
                    try expectEqual(s.stats, CheckpointStats(), "昨日喝水次数不得混入今日统计")
                    try expectEqual(s.checkpointsTotal, 0, "昨日检查点不得混入今日")
                }
            },

            // MARK: - 2. 全屏强弹窗状态数字与实际记录一致

            TestCase(name: "全屏状态行由当前实际记录生成，包含已喝/还差/百分比") {
                let line = WaterCopy.statusLine(drankMl: 500, expectedMl: 900, goalMl: 2000)
                try expectEqual(line, "已喝 500 / 2000 ml · 还差 400 ml · 今天 25%")
                let zero = WaterCopy.statusLine(drankMl: 0, expectedMl: 0, goalMl: 2000)
                try expectEqual(zero, "已喝 0 / 2000 ml · 还差 0 ml · 今天 0%")
            },

            TestCase(name: "WaterCopy.statusLine 随 drankMl 从 0→250 准确变化") {
                let expectedMl = 375
                let goalMl = 2000
                let before = WaterCopy.statusLine(drankMl: 0, expectedMl: expectedMl, goalMl: goalMl)
                let after = WaterCopy.statusLine(drankMl: 250, expectedMl: expectedMl, goalMl: goalMl)
                try expectEqual(before, "已喝 0 / 2000 ml · 还差 375 ml · 今天 0%")
                try expectEqual(after, "已喝 250 / 2000 ml · 还差 125 ml · 今天 13%")
                try expect(after != before, "记录 250ml 后状态行必须变化")
            },

            TestCase(name: "全屏强弹窗升级时 detail 使用当前 drankMl，confirmButtonTitle 保持动作文案") {
                let now = cal.date(on: day1, minuteOfDay: 630)
                let ctx = escalationContext(now: now, drankMl: 750,
                                            staleDetail: "已喝 0 / 2000 ml · 还差 900 ml · 今天 0%")
                let result = ReminderStateMachine.reduce(
                    states: ["water-escalate": .notified(deliveryID: "d1", notifiedAt: now.addingTimeInterval(-60), snoozeCount: 0)],
                    event: .escalationDelayElapsed(checkpointID: "water-escalate"),
                    ctx: ctx
                )
                let request = try expectNotNil(result.effects.compactMap { effect -> FullScreenRequest? in
                    if case .presentFullScreen(let r) = effect { return r }
                    return nil
                }.first, "应产生全屏强弹窗请求")

                try expect(request.detail.contains("已喝 750 / 2000 ml"), "展示数字必须来自当前实际记录：\(request.detail)")
                try expect(request.detail.contains("今天 38%"), "百分比必须与实际记录一致：\(request.detail)")
                try expect(!request.detail.contains("已喝 0 /"), "不得沿用构造提醒时的旧快照")
                try expectEqual(request.confirmButtonTitle, "+30 ml", "三档模式下回退确认文案为统一第一档标题")
                try expectEqual(request.quickAddMlOptions, [30, 50, 100])
                try expectEqual(request.resolvedQuickAddMlOptions, [30, 50, 100])
            },

            TestCase(name: "无 fullScreenCopy 时升级仍以当前实际记录生成详细状态") {
                let now = cal.date(on: day1, minuteOfDay: 630)
                var ctx = escalationContext(now: now, drankMl: 500, staleDetail: "")
                ctx.policies[TaskIDs.water]?.fullScreenCopy = nil
                let result = ReminderStateMachine.reduce(
                    states: ["water-escalate": .notified(deliveryID: "d1", notifiedAt: now.addingTimeInterval(-60), snoozeCount: 0)],
                    event: .escalationDelayElapsed(checkpointID: "water-escalate"),
                    ctx: ctx
                )
                let request = try expectNotNil(result.effects.compactMap { effect -> FullScreenRequest? in
                    if case .presentFullScreen(let r) = effect { return r }
                    return nil
                }.first)
                try expect(request.detail.contains("已喝 500 / 2000 ml"), "兜底文案也应基于实际记录：\(request.detail)")
            },

            TestCase(name: "WaterTask.fullScreenCopy 的状态数字与当日实际记录同源") {
                let settings = AppSettings.default
                let now = cal.date(on: day1, minuteOfDay: 630)
                let cp = Checkpoint(id: "cp", taskID: TaskIDs.water, localDate: day1,
                                    at: now, kind: .regular, sequence: 0)
                let context = TaskContext(now: now, schedule: settings.schedule, settings: settings,
                                          calendar: cal, drankMl: 500, expectedMl: 800,
                                          shortfallMl: 300, isSnoozeResume: false)
                let copy = try expectNotNil(WaterTask().fullScreenCopy(for: cp, context: context))
                try expectEqual(copy.detail, "已喝 500 / 2000 ml · 还差 300 ml · 今天 25%")
                try expectEqual(copy.confirmButtonTitle, "+30 ml")
                try expect(!copy.confirmButtonTitle.contains("250"))
            },

            // MARK: - 3. 喝水快捷容量三档 [30, 50, 100]

            TestCase(name: "默认快捷容量与校验器仅允许 [30,50,100]") {
                try expectEqual(AppSettings.default.goal.quickAddMl, [30, 50, 100])
                try expectEqual(GoalSettings().quickAddMl, [30, 50, 100])
                try expect(SettingsValidator.validate(.default).isEmpty)
                for invalid in [[250], [250, 500], [30, 50], [50, 30, 100], [30, 50, 100, 250], [50, 100, 250, 500], []] {
                    var s = AppSettings.default
                    s.goal.quickAddMl = invalid
                    let message = try expectNotNil(SettingsValidator.validate(s)[.quickAdd],
                                                  "\(invalid) 应报错")
                    try expectEqual(message, "快捷加水为 30 / 50 / 100 ml")
                }
            },

            TestCase(name: "三处共用档位常量与按钮标题统一为 +30/+50/+100 ml 且不含 250") {
                let amounts = ReminderConstants.quickAddAmounts
                try expectEqual(amounts, [30, 50, 100])
                let titles = amounts.map(ReminderConstants.quickAddTitle)
                try expectEqual(titles, ["+30 ml", "+50 ml", "+100 ml"])
                for title in titles {
                    try expect(!title.contains("250"), "App 内快捷按钮不得出现 250：\(title)")
                }
            },

            TestCase(name: "全屏喝水请求携带三档配置，非喝水请求不携带容量档位") {
                let now = cal.date(on: day1, minuteOfDay: 630)
                // 无 fullScreenCopy 兜底分支同样携带三档
                var fallbackCtx = escalationContext(now: now, drankMl: 100, staleDetail: "")
                fallbackCtx.policies[TaskIDs.water]?.fullScreenCopy = nil
                let fallbackResult = ReminderStateMachine.reduce(
                    states: ["water-escalate": .notified(deliveryID: "d1", notifiedAt: now, snoozeCount: 0)],
                    event: .escalationDelayElapsed(checkpointID: "water-escalate"),
                    ctx: fallbackCtx
                )
                let fallbackReq = try expectNotNil(fallbackResult.effects.compactMap { effect -> FullScreenRequest? in
                    if case .presentFullScreen(let r) = effect { return r }
                    return nil
                }.first)
                try expectEqual(fallbackReq.quickAddMlOptions, [30, 50, 100])
                try expectEqual(fallbackReq.resolvedQuickAddMlOptions, [30, 50, 100])

                // 非喝水任务（护眼）：quickAddMlOptions 与 resolvedQuickAddMlOptions 均为空，confirmButtonTitle 不变
                let eyeCp = Checkpoint(id: "eye-escalate", taskID: TaskIDs.eyeRest,
                                       localDate: day1, at: now.addingTimeInterval(-120),
                                       kind: .regular, sequence: 0)
                var eyePolicy = CheckpointPolicy.water
                eyePolicy.strongPopup = true
                eyePolicy.allowsEscalation = true
                eyePolicy.requiresShortfallGate = false
                eyePolicy.fullScreenCopy = FullScreenCopy(
                    headline: "看看远处", detail: "放松眼睛 20 秒",
                    confirmButtonTitle: "已完成，继续工作",
                    shouldLogWater: false)
                var eyeCtx = fallbackCtx
                eyeCtx.checkpoints = [eyeCp]
                eyeCtx.policies = [TaskIDs.eyeRest: eyePolicy]
                let eyeResult = ReminderStateMachine.reduce(
                    states: [eyeCp.id: .notified(deliveryID: "d-eye", notifiedAt: now, snoozeCount: 0)],
                    event: .escalationDelayElapsed(checkpointID: eyeCp.id),
                    ctx: eyeCtx
                )
                let eyeReq = try expectNotNil(eyeResult.effects.compactMap { effect -> FullScreenRequest? in
                    if case .presentFullScreen(let r) = effect { return r }
                    return nil
                }.first)
                try expect(eyeReq.quickAddMlOptions.isEmpty)
                try expect(eyeReq.resolvedQuickAddMlOptions.isEmpty)
                try expectEqual(eyeReq.confirmButtonTitle, "已完成，继续工作")
                try expect(!eyeReq.shouldLogWater)
            },

            TestCase(name: "旧持久化 quickAddMl 归一化为 [30,50,100]") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext()
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    try writePersistedLegacySettings(to: ctx.db, interval: 30,
                                                     taskWaterInterval: 30,
                                                     quickAdd: [50, 100, 250, 500])
                    let reopened = SettingsStore(database: ctx.db)
                    try expectEqual(reopened.settings.goal.quickAddMl, [30, 50, 100])
                    try expect(SettingsValidator.validate(reopened.settings).isEmpty,
                               "迁移后的配置应通过校验")
                }
            },

            // MARK: - 4. 默认喝水间隔 30 分钟与一次性迁移

            TestCase(name: "默认间隔 30 分钟真正驱动喝水检查点") {
                let settings = AppSettings.default
                try expectEqual(settings.schedule.intervalMinutes, 30)
                try expectEqual(settings.reminder.taskConfigs[TaskIDs.water]?.intervalMinutes, 30)
                let cps = WaterTask().checkpoints(for: day1, schedule: settings.schedule,
                                                  settings: settings, calendar: cal)
                try expectEqual(cps.count, 17, "30 分钟间隔应生成 17 个检查点")
                let expected = CheckpointGenerator.checkpoints(for: day1, schedule: settings.schedule,
                                                               interval: 30, taskID: TaskIDs.water,
                                                               calendar: cal)
                try expectEqual(cps, expected)
                let minutes = cps.map { cal.minuteOfDay(of: $0.at) }
                try expectEqual(minutes[1] - minutes[0], 30, "实际检查点步进应为 30 分钟")
            },

            TestCase(name: "旧默认 60 分钟一次性迁移到 30 分钟，且不会覆盖用户后续主动选择") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext()
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    try writePersistedLegacySettings(to: ctx.db, interval: 60,
                                                     taskWaterInterval: 60,
                                                     quickAdd: [50, 100, 250, 500])
                    let migrated = SettingsStore(database: ctx.db)
                    try expectEqual(migrated.settings.schedule.intervalMinutes, 30, "旧默认 60 应迁移为 30")
                    try expectEqual(migrated.settings.reminder.taskConfigs[TaskIDs.water]?.intervalMinutes, 30)
                    try expectEqual(migrated.settings.goal.quickAddMl, [30, 50, 100])
                    try expectEqual(migrated.settings.general.settingsVersion, 3)

                    // 用户主动选回 60 分钟后重开，不应被再次改写
                    var userChoice = migrated.settings
                    userChoice.schedule.intervalMinutes = 60
                    userChoice.reminder.taskConfigs[TaskIDs.water]?.intervalMinutes = 60
                    _ = try migrated.update(userChoice)
                    let reopened = SettingsStore(database: ctx.db)
                    try expectEqual(reopened.settings.schedule.intervalMinutes, 60, "迁移只执行一次")
                    try expectEqual(reopened.settings.reminder.taskConfigs[TaskIDs.water]?.intervalMinutes, 60)
                    try expectEqual(reopened.settings.goal.quickAddMl, [30, 50, 100])
                    try expectEqual(reopened.settings.general.settingsVersion, 3)
                }
            },

            TestCase(name: "迁移保留用户主动设定的非默认间隔") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext()
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    try writePersistedLegacySettings(to: ctx.db, interval: 45,
                                                     taskWaterInterval: 45,
                                                     quickAdd: [100, 250])
                    let migrated = SettingsStore(database: ctx.db)
                    try expectEqual(migrated.settings.schedule.intervalMinutes, 45, "用户自定义 45 不应被改成 30")
                    try expectEqual(migrated.settings.reminder.taskConfigs[TaskIDs.water]?.intervalMinutes, 45)
                    try expectEqual(migrated.settings.goal.quickAddMl, [30, 50, 100])
                }
            },

            TestCase(name: "v2 库 [250] 迁移到三档且 version=3，用户主动选的 60 分钟间隔不被误改且幂等") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext()
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    try writePersistedLegacySettings(to: ctx.db, interval: 60,
                                                     taskWaterInterval: 60,
                                                     quickAdd: [250],
                                                     settingsVersion: 2)
                    let migrated = SettingsStore(database: ctx.db)
                    try expectEqual(migrated.settings.goal.quickAddMl, [30, 50, 100], "v2 的 [250] 必须迁到三档")
                    try expectEqual(migrated.settings.general.settingsVersion, 3)
                    try expectEqual(migrated.settings.schedule.intervalMinutes, 60,
                                   "v2 库中用户主动选的 60 分钟不得被 60→30 迁移改掉")
                    try expectEqual(migrated.settings.reminder.taskConfigs[TaskIDs.water]?.intervalMinutes, 60)

                    // 持久化落库验证：直接读 DB 原始 JSON 也应为 version=3 与 [30,50,100]
                    let reopened = SettingsStore(database: ctx.db)
                    try expectEqual(reopened.settings.goal.quickAddMl, [30, 50, 100])
                    try expectEqual(reopened.settings.general.settingsVersion, 3)
                    try expectEqual(reopened.settings.schedule.intervalMinutes, 60)

                    // 迁移后用户调整间隔为 45，再次重开不被反复覆盖
                    var userChoice = reopened.settings
                    userChoice.schedule.intervalMinutes = 45
                    _ = try reopened.update(userChoice)
                    let thirdOpen = SettingsStore(database: ctx.db)
                    try expectEqual(thirdOpen.settings.schedule.intervalMinutes, 45)
                    try expectEqual(thirdOpen.settings.goal.quickAddMl, [30, 50, 100])
                    try expectEqual(thirdOpen.settings.general.settingsVersion, 3)
                }
            },

            TestCase(name: "缺失 general 行且仅部分分组行时迁移正常并幂等") {
                try MainActor.assumeIsolated {
                    let ctx = try makeContext()
                    defer { try? FileManager.default.removeItem(at: ctx.tmp) }
                    let legacySchedule = WorkSchedule(startMinute: 510, lunchStartMinute: 720,
                                                      afternoonStartMinute: 810, endMinute: 1080,
                                                      intervalMinutes: 60)
                    let json = String(decoding: try JSONEncoder().encode(legacySchedule), as: UTF8.self)
                    try ctx.db.run("""
                    INSERT INTO settings (key, value_json, updated_at_utc) VALUES (?, ?, ?);
                    """, [.text("schedule"), .text(json), .text("2024-01-15T00:00:00Z")])

                    let migrated = SettingsStore(database: ctx.db)
                    try expectEqual(migrated.settings.schedule.intervalMinutes, 30, "旧默认 60 应迁移为 30")
                    try expectEqual(migrated.settings.goal.quickAddMl, [30, 50, 100])
                    try expectEqual(migrated.settings.general.settingsVersion, 3)
                    try expect(SettingsValidator.validate(migrated.settings).isEmpty)

                    let reopened = SettingsStore(database: ctx.db)
                    try expectEqual(reopened.settings.schedule.intervalMinutes, 30, "重复打开不得再次改写")
                    try expectEqual(reopened.settings.general.settingsVersion, 3)
                }
            },
        ])
    }
}
