import Foundation
@testable import SipMomentKit

/// 强弹窗每日配额（正式环境 8 次/日）与开发预览豁免（测试不计入上限）回归测试。
enum StrongPopupQuotaTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    private static func cp(taskID: TaskID, minute: Int = 630) -> Checkpoint {
        Checkpoint(id: "\(taskID)-2024-01-15-\(minute)", taskID: taskID, localDate: day,
                   at: cal.date(on: day, minuteOfDay: minute),
                   kind: .regular, sequence: 0)
    }

    private static func strongPolicy(priority: Int = 50) -> CheckpointPolicy {
        CheckpointPolicy(allowsEscalation: false, mergePriority: priority,
                         mergeWindowSeconds: 90, requiresShortfallGate: false,
                         maxPerDay: nil, strongPopup: true,
                         fullScreenCopy: FullScreenCopy(headline: "提醒", detail: "d",
                                                        confirmButtonTitle: "已完成，继续工作",
                                                        shouldLogWater: false))
    }

    private static func makeContext(now: Date,
                                    settings: AppSettings = AppSettings.default,
                                    checkpoints: [Checkpoint],
                                    policies: [TaskID: CheckpointPolicy],
                                    strictEscalationsToday: Int = 0,
                                    lastStrongPopupAt: Date? = nil,
                                    lastStrongPopupAtByTask: [TaskID: Date] = [:],
                                    lastFullScreenPopupAt: Date? = nil,
                                    devPreview: Bool = false) -> ReduceContext {
        let quiet = QuietContext(now: now,
                                 schedule: settings.schedule,
                                 settings: settings,
                                 calendar: cal,
                                 taskID: checkpoints.first?.taskID ?? TaskIDs.water)
        return ReduceContext(
            now: now,
            schedule: settings.schedule,
            settings: settings,
            calendar: cal,
            drankMl: 0,
            quietContext: quiet,
            quietRules: [SilenceAllRule(), ManualPauseRule(), SleepLockRule(),
                         MeetingWhitelistRule(), IdleRule(), LunchRule(),
                         GoalReachedRule(), FocusRule()],
            checkpoints: checkpoints,
            policies: policies,
            strictEscalationsToday: strictEscalationsToday,
            consecutiveLongPressSkips: 0,
            interruptionReason: nil,
            copyProvider: nil,
            lastStrongPopupAt: lastStrongPopupAt,
            lastStrongPopupAtByTask: lastStrongPopupAtByTask,
            lastFullScreenPopupAt: lastFullScreenPopupAt,
            devPreview: devPreview
        )
    }

    private static func persisted(_ effects: [Effect]) -> [EventRecord] {
        effects.compactMap { effect in
            if case .persist(let record) = effect { return record }
            return nil
        }
    }

    private static func fullScreenRequests(_ effects: [Effect]) -> [FullScreenRequest] {
        effects.compactMap { effect in
            if case .presentFullScreen(let request) = effect { return request }
            return nil
        }
    }

    private static func escalatedEvents(_ effects: [Effect]) -> [EventRecord] {
        persisted(effects).filter { $0.kind == "escalated" }
    }

    private static func makeDB() throws -> (db: Database, tmp: URL) {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sipmoment-quota-test-\(UUID().uuidString)")
        let paths = AppPaths(baseDirectory: tmp)
        try paths.prepare()
        let db = try Database(path: paths.databaseURL.path)
        try Migrations.migrate(db)
        return (db, tmp)
    }

    private static func event(kind: String,
                              reason: String? = nil,
                              on date: LocalDate = day,
                              minute: Int,
                              taskID: TaskID = TaskIDs.water,
                              checkpointID: String? = nil) -> EventRecord {
        EventRecord(checkpointID: checkpointID,
                    taskID: taskID,
                    kind: kind,
                    reason: reason,
                    localDate: date,
                    occurredAtUTC: cal.date(on: date, minuteOfDay: minute))
    }

    @MainActor
    private static func makeCoordinator(db: Database,
                                       devPreview: Bool,
                                       clock: Clock = SystemClock()) -> ReminderCoordinator {
        let stateStore = ReminderStateStore(day: day)
        let engine = ReminderEngine(clock: clock, store: stateStore, calendar: cal)
        return ReminderCoordinator(
            tasks: [WaterTask()],
            channels: [],
            quietRules: [SilenceAllRule(), ManualPauseRule()],
            engine: engine,
            intake: SQLiteIntakeRepository(database: db),
            eventRepo: SQLiteReminderEventRepository(database: db),
            settingsStore: SettingsStore(database: db),
            stateStore: stateStore,
            clock: clock,
            calendar: cal,
            devPreview: devPreview
        )
    }

    static var suite: TestSuite {
        TestSuite(name: "StrongPopupQuota", cases: [

            TestCase(name: "DevPreview 环境判定：正式环境为空返回 false，显式开关 / 隔离目录 / 调试入口为 true") {
                try expect(!DevPreview.isActive(in: [:]), "无环境变量 = 正式环境")
                try expect(!DevPreview.isActive(in: ["PATH": "/usr/bin", "HOME": "/tmp"]), "无关环境变量不影响")
                try expect(!DevPreview.isActive(in: ["SIPMOMENT_DEV_PREVIEW": "0"]), "=0 关闭")
                try expect(!DevPreview.isActive(in: ["SIPMOMENT_DEV_PREVIEW": "false"]), "=false 关闭")
                try expect(DevPreview.isActive(in: ["SIPMOMENT_DEV_PREVIEW": "1"]), "显式开启")
                try expect(DevPreview.isActive(in: ["SIPMOMENT_DATA_DIR": "/tmp/sipm"]), "隔离数据目录")
                try expect(DevPreview.isActive(in: ["SIPMOMENT_DEBUG_OPEN": "batch"]), "调试入口")
                try expect(DevPreview.isActive(in: ["SIPMOMENT_DEBUG_APPEARANCE": "dark"]), "走查外观变量")
                try expect(!DevPreview.isActive(in: ["SIPMOMENT_DEV_PREVIEW": "0", "PATH": "/usr/bin"]),
                           "显式关闭且无其它开发变量时仍属正式环境")
            },

            TestCase(name: "正式环境：达到 strictDailyCap（默认 8）后拦截升级并只记 strictDailyCap") {
                let water = cp(taskID: TaskIDs.water)
                let settings = AppSettings.default
                let cap = settings.reminder.strictDailyCap
                try expectEqual(cap, 8, "正式环境强弹窗每日上限默认 8 次")
                let now = water.at.addingTimeInterval(61)
                let ctx = makeContext(now: now, settings: settings, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy()],
                                      strictEscalationsToday: cap, lastStrongPopupAt: nil,
                                      lastStrongPopupAtByTask: [:], devPreview: false)
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "d1", notifiedAt: water.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .escalationDelayElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                try expect(fullScreenRequests(result.effects).isEmpty, "达上限不应弹全屏")
                try expectEqual(result.states[water.id]?.kindLabel, "notified")
                let records = persisted(result.effects)
                try expectEqual(records.filter { $0.kind == "strictDailyCap" }.count, 1)
                try expect(escalatedEvents(result.effects).isEmpty, "不应写入 escalated 事件")
                try expectEqual(records.first { $0.kind == "strictDailyCap" }?.reason,
                                MissReason.strictDailyCap.rawValue)

                // 少一次（7 次）仍可正常弹出作为对照
                let below = makeContext(now: now, settings: settings, checkpoints: [water],
                                        policies: [TaskIDs.water: strongPolicy()],
                                        strictEscalationsToday: cap - 1, lastStrongPopupAt: nil,
                                        lastStrongPopupAtByTask: [:], devPreview: false)
                let allowed = ReminderStateMachine.reduce(states: states,
                                                          event: .escalationDelayElapsed(checkpointID: water.id),
                                                          ctx: below)
                try expectEqual(fullScreenRequests(allowed.effects).count, 1, "第 8 次应照常弹出")
                try expectEqual(escalatedEvents(allowed.effects).count, 1)
                try expectNil(escalatedEvents(allowed.effects)[0].reason, "正式环境 escalated 事件不带开发标记")
            },

            TestCase(name: "开发预览：已达日上限仍按现有触发逻辑弹全屏，事件标记 devPreview 且不记 strictDailyCap") {
                let water = cp(taskID: TaskIDs.water)
                let settings = AppSettings.default
                let now = water.at.addingTimeInterval(61)
                let ctx = makeContext(now: now, settings: settings, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy()],
                                      strictEscalationsToday: 99, lastStrongPopupAt: nil,
                                      lastStrongPopupAtByTask: [:], devPreview: true)
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "d1", notifiedAt: water.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .escalationDelayElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                try expectEqual(fullScreenRequests(result.effects).count, 1, "开发预览不受日上限拦截")
                try expectEqual(result.states[water.id]?.kindLabel, "escalated")
                let records = persisted(result.effects)
                try expect(records.filter { $0.kind == "strictDailyCap" }.isEmpty,
                           "开发预览不写 strictDailyCap 事件")
                let escalated = escalatedEvents(result.effects)
                try expectEqual(escalated.count, 1)
                try expectEqual(escalated[0].reason, DevPreview.escalatedEventReason,
                                "开发预览弹窗事件应带 devPreview 标记，便于计数时排除")
                try expect(DevPreview.isDevPreviewEscalation(reason: escalated[0].reason))
            },

            TestCase(name: "开发预览仍执行按任务最小间隔限频：30 分钟内刚弹过不重复弹") {
                let water = cp(taskID: TaskIDs.water)
                let settings = AppSettings.default
                let now = water.at.addingTimeInterval(61)
                let ctx = makeContext(now: now, settings: settings, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy()],
                                      strictEscalationsToday: 0,
                                      lastStrongPopupAt: now.addingTimeInterval(-60),
                                      lastStrongPopupAtByTask: [TaskIDs.water: now.addingTimeInterval(-60)],
                                      devPreview: true)
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "d1", notifiedAt: water.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .escalationDelayElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                try expect(fullScreenRequests(result.effects).isEmpty, "最小间隔内不应弹全屏（开发预览同样受限频）")
                try expect(escalatedEvents(result.effects).isEmpty)
                try expectEqual(result.states[water.id]?.kindLabel, "notified")
            },

            TestCase(name: "开发预览仍执行合并最小间隔节流") {
                let water = cp(taskID: TaskIDs.water)
                var settings = AppSettings.default
                settings.reminder.mergeEnabled = true
                settings.reminder.mergeMinIntervalMinutes = 30
                let now = water.at.addingTimeInterval(61)
                let ctx = makeContext(now: now, settings: settings, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy()],
                                      strictEscalationsToday: 0,
                                      lastFullScreenPopupAt: now.addingTimeInterval(-120),
                                      devPreview: true)
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "d1", notifiedAt: water.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .escalationDelayElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                try expect(fullScreenRequests(result.effects).isEmpty,
                           "合并节流期内不应弹全屏（开发预览同样受限频）")
                try expectEqual(result.states[water.id]?.kindLabel, "notified")
            },

            TestCase(name: "strictEscalationCount 按弹窗去重：同一次聚合弹窗的多条 escalated 只算 1 次") {
                let (db, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteReminderEventRepository(database: db)
                let d1 = LocalDate(year: 2026, month: 12, day: 31)
                // 10:31 一次聚合弹窗写入 3 条（water / eyeRest / standUp 同时刻）
                let mergedAt = cal.date(on: d1, minuteOfDay: 631)
                for task in [TaskIDs.water, TaskIDs.eyeRest, TaskIDs.standUp] {
                    let cpID = "\(task)-2026-12-31-10:30"
                    try repo.append(EventRecord(checkpointID: cpID, taskID: task, kind: "escalated",
                                                stateBefore: "notified", stateAfter: "escalated",
                                                localDate: d1, occurredAtUTC: mergedAt))
                }
                // 10:01 一次聚合弹窗写入 2 条
                let mergedAt2 = cal.date(on: d1, minuteOfDay: 601)
                for task in [TaskIDs.water, TaskIDs.pelvicFloor] {
                    try repo.append(EventRecord(checkpointID: "\(task)-2026-12-31-10:00", taskID: task,
                                                kind: "escalated", localDate: d1, occurredAtUTC: mergedAt2))
                }
                // 非 escalated 事件不计
                try repo.append(event(kind: "notified", on: d1, minute: 630))
                try repo.append(event(kind: "strictDailyCap", on: d1, minute: 631, taskID: TaskIDs.eyeRest))

                try expectEqual(try repo.strictEscalationCount(on: d1), 2,
                                "5 条 escalated 行实际只有 2 次弹窗")
            },

            TestCase(name: "strictEscalationCount 与日汇总排除 devPreview 事件（开发测试不计入正式上限）") {
                let (db, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteReminderEventRepository(database: db)
                let d1 = LocalDate(year: 2026, month: 12, day: 31)
                // 正式环境 2 次
                try repo.append(event(kind: "escalated", on: d1, minute: 600))
                try repo.append(event(kind: "escalated", on: d1, minute: 630))
                // 开发预览 3 次（reason = devPreview，其中 2 条同一时刻为聚合组）
                try repo.append(event(kind: "escalated", reason: DevPreview.escalatedEventReason, on: d1, minute: 700))
                try repo.append(event(kind: "escalated", reason: DevPreview.escalatedEventReason, on: d1, minute: 720))
                try repo.append(event(kind: "escalated", reason: DevPreview.escalatedEventReason, on: d1, minute: 720))

                try expectEqual(try repo.strictEscalationCount(on: d1), 2,
                                "devPreview 事件不应计入每日上限计数")

                let events = try repo.events(on: d1)
                let stats = MainActor.assumeIsolated { ReminderStateStore.stats(fromEvents: events) }
                try expectEqual(stats.strictTriggered, 2, "日汇总强弹窗次数也不计入 devPreview")
            },

            TestCase(name: "Coordinator：开发预览弹窗不占当日配额但刷新限频时间；正式模式计数并写入上下文") {
                let (db, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let repo = SQLiteReminderEventRepository(database: db)
                let d1 = LocalDate(year: 2026, month: 12, day: 31)
                // 正式 2 次 + 开发预览 2 次（重启恢复场景）
                try repo.append(event(kind: "escalated", on: d1, minute: 600))
                try repo.append(event(kind: "escalated", on: d1, minute: 630))
                try repo.append(event(kind: "escalated", reason: DevPreview.escalatedEventReason, on: d1, minute: 700))
                try repo.append(event(kind: "escalated", reason: DevPreview.escalatedEventReason, on: d1, minute: 730))

                struct Snapshot {
                    let restored: Int
                    let afterNote: Int
                    let ctxDev: Bool
                    let ctxCount: Int
                    let popupAtUpdated: Bool
                }

                let devSnap = MainActor.assumeIsolated { () -> Snapshot in
                    let dev = makeCoordinator(db: db, devPreview: true)
                    dev.refreshCounters(for: d1)
                    let restored = dev.strictEscalationsToday
                    let before = dev.lastStrongPopupAtByTask[TaskIDs.water]
                    dev.noteStrictEscalation(taskID: TaskIDs.water)
                    let ctx = dev.makeContext()
                    return Snapshot(restored: restored,
                                    afterNote: dev.strictEscalationsToday,
                                    ctxDev: ctx.devPreview,
                                    ctxCount: ctx.strictEscalationsToday,
                                    popupAtUpdated: dev.lastStrongPopupAtByTask[TaskIDs.water] != before)
                }
                try expectEqual(devSnap.restored, 2, "重启恢复只数正式弹窗，devPreview 行排除")
                try expectEqual(devSnap.afterNote, 2, "开发预览弹窗不增加当日配额计数")
                try expect(devSnap.ctxDev, "开发预览标记应传入 reducer 上下文")
                try expectEqual(devSnap.ctxCount, 2, "开发预览上下文中的当日计数保持正式累计值")
                try expect(devSnap.popupAtUpdated, "开发预览弹窗仍需刷新按任务最小间隔时间戳（限频生效）")

                let prodSnap = MainActor.assumeIsolated { () -> Snapshot in
                    let prod = makeCoordinator(db: db, devPreview: false)
                    prod.refreshCounters(for: d1)
                    let restored = prod.strictEscalationsToday
                    let before = prod.lastStrongPopupAtByTask[TaskIDs.water]
                    prod.noteStrictEscalation(taskID: TaskIDs.water)
                    let ctx = prod.makeContext()
                    return Snapshot(restored: restored,
                                    afterNote: prod.strictEscalationsToday,
                                    ctxDev: ctx.devPreview,
                                    ctxCount: ctx.strictEscalationsToday,
                                    popupAtUpdated: prod.lastStrongPopupAtByTask[TaskIDs.water] != before)
                }
                try expectEqual(prodSnap.restored, 2, "正式模式恢复只数正式弹窗")
                try expectEqual(prodSnap.afterNote, 3, "正式模式每次弹窗 +1")
                try expect(!prodSnap.ctxDev, "正式环境上下文不带开发预览豁免")
                try expectEqual(prodSnap.ctxCount, 3)
                try expect(prodSnap.popupAtUpdated, "正式模式同样刷新按任务最小间隔时间戳")
            },
        ])
    }
}
