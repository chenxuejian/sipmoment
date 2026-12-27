import Foundation
@testable import SipMomentKit

/// 单条提醒「全屏强弹窗」独立开关：模型持久化、唯一事实源、触发路径与默认提醒回落。
enum PerTaskStrongPopupTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2026, month: 12, day: 26)

    private static func cp(taskID: TaskID, minute: Int = 630) -> Checkpoint {
        Checkpoint(id: "\(taskID)-2026-12-26-\(minute)", taskID: taskID, localDate: day,
                   at: cal.date(on: day, minuteOfDay: minute),
                   kind: .regular, sequence: 0)
    }

    private static func makeContext(now: Date,
                                    settings: AppSettings,
                                    checkpoints: [Checkpoint],
                                    policies: [TaskID: CheckpointPolicy],
                                    copyProvider: ((Checkpoint, TaskContext) -> NotificationCopy)? = nil) -> ReduceContext {
        let quiet = QuietContext(now: now,
                                 schedule: settings.schedule,
                                 settings: settings,
                                 calendar: cal,
                                 taskID: TaskIDs.pelvicFloor)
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
            strictEscalationsToday: 0,
            consecutiveLongPressSkips: 0,
            interruptionReason: nil,
            copyProvider: copyProvider,
            lastStrongPopupAt: nil
        )
    }

    private static func settingsWithPelvicFloor(enabled: Bool, strongPopup: Bool) throws -> AppSettings {
        var s = AppSettings.default
        var cfg = try expectNotNil(s.reminder.taskConfigs[TaskIDs.pelvicFloor])
        cfg.enabled = enabled
        cfg.strongPopup = strongPopup
        s.reminder.taskConfigs[TaskIDs.pelvicFloor] = cfg
        return s
    }

    static var suite: TestSuite {
        TestSuite(name: "PerTaskStrongPopup", cases: [

            TestCase(name: "TaskReminderConfig 缺少 strongPopup 字段时回落 false，显式值往返保留") {
                let legacy = Data(#"{"enabled":true,"intervalMinutes":45,"tier":"guided"}"#.utf8)
                let decoded = try JSONDecoder().decode(TaskReminderConfig.self, from: legacy)
                try expect(decoded.enabled)
                try expectEqual(decoded.intervalMinutes, 45)
                try expectEqual(decoded.tier, .guided)
                try expect(!decoded.strongPopup, "旧数据缺 strongPopup 应回落默认提醒方式")

                let cfg = TaskReminderConfig(enabled: true, intervalMinutes: 60, tier: .guided, strongPopup: true)
                let round = try JSONDecoder().decode(TaskReminderConfig.self, from: try JSONEncoder().encode(cfg))
                try expectEqual(round, cfg)
                try expect(round.strongPopup)
            },

            TestCase(name: "单条 strongPopup 与 strongPopupTaskIDs 双向同步且编码往返一致") {
                var s = AppSettings.default
                var cfg = try expectNotNil(s.reminder.taskConfigs[TaskIDs.pelvicFloor])
                cfg.enabled = true
                cfg.strongPopup = true
                s.reminder.taskConfigs[TaskIDs.pelvicFloor] = cfg
                try expect(s.reminder.strongPopupTaskIDs.contains(TaskIDs.pelvicFloor), "派生列表应包含提肛运动")
                try expect(s.reminder.isStrongPopupEnabled(for: TaskIDs.pelvicFloor))

                s.reminder.strongPopupTaskIDs = [TaskIDs.water]
                try expect(s.reminder.taskConfigs[TaskIDs.water]?.strongPopup == true)
                try expect(s.reminder.taskConfigs[TaskIDs.eyeRest]?.strongPopup == false)
                try expect(s.reminder.taskConfigs[TaskIDs.standUp]?.strongPopup == false)
                try expect(s.reminder.taskConfigs[TaskIDs.pelvicFloor]?.strongPopup == false)

                s.reminder.taskConfigs[TaskIDs.pelvicFloor]?.strongPopup = true
                let data = try JSONEncoder().encode(s.reminder)
                let decoded = try JSONDecoder().decode(ReminderSettings.self, from: data)
                try expect(decoded.taskConfigs[TaskIDs.pelvicFloor]?.strongPopup == true)
                try expect(decoded.strongPopupTaskIDs.contains(TaskIDs.pelvicFloor))
                try expectEqual(decoded, s.reminder)
            },

            TestCase(name: "旧版 ReminderSettings JSON 以 strongPopupTaskIDs 为准恢复单条开关") {
                let json = """
                {"strongPopupsEnabled":true,"strongPopupMinIntervalMinutes":30,"strongPopupTaskIDs":["water","pelvicFloor"]}
                """
                let decoded = try JSONDecoder().decode(ReminderSettings.self, from: Data(json.utf8))
                try expect(decoded.taskConfigs[TaskIDs.pelvicFloor]?.strongPopup == true, "旧字段应恢复提肛运动开关")
                try expect(decoded.taskConfigs[TaskIDs.water]?.strongPopup == true)
                try expect(decoded.taskConfigs[TaskIDs.eyeRest]?.strongPopup == false)
                try expect(decoded.taskConfigs[TaskIDs.standUp]?.strongPopup == false)
                try expectEqual(decoded.strongPopupTaskIDs, [TaskIDs.water, TaskIDs.pelvicFloor])
            },

            TestCase(name: "提肛运动开启全屏强弹窗后 policy 生效并带自身文案，关闭或总开关关闭即回落") {
                let task = PelvicFloorTask()
                let c = cp(taskID: TaskIDs.pelvicFloor)
                let offCtx = TaskContext(now: c.at, schedule: .default, settings: .default, calendar: cal,
                                         drankMl: 0, expectedMl: 0, shortfallMl: 0, isSnoozeResume: false)
                let off = task.policy(for: c, context: offCtx)
                try expect(!off.strongPopup, "默认关闭时使用默认提醒方式")
                try expectNil(off.fullScreenCopy)

                var s = try settingsWithPelvicFloor(enabled: true, strongPopup: true)
                let onCtx = TaskContext(now: c.at, schedule: s.schedule, settings: s, calendar: cal,
                                        drankMl: 0, expectedMl: 0, shortfallMl: 0, isSnoozeResume: false)
                let on = task.policy(for: c, context: onCtx)
                try expect(on.strongPopup, "单条开启后应参与全屏强弹窗")
                let copy = try expectNotNil(on.fullScreenCopy, "应提供该任务自身的全屏文案")
                try expectEqual(copy.headline, "做一组提肛运动")
                try expect(copy.detail.contains("收紧盆底肌"))
                try expectEqual(copy.confirmButtonTitle, "已完成，继续工作")
                try expect(!copy.shouldLogWater, "非喝水任务确认仅标记完成")
                try expectEqual(copy.countdownSeconds, 10)

                s.reminder.strongPopupsEnabled = false
                let masterOffCtx = TaskContext(now: c.at, schedule: s.schedule, settings: s, calendar: cal,
                                               drankMl: 0, expectedMl: 0, shortfallMl: 0, isSnoozeResume: false)
                let masterOff = task.policy(for: c, context: masterOffCtx)
                try expect(!masterOff.strongPopup, "总开关关闭后应按默认提醒方式")
                try expectNil(masterOff.fullScreenCopy)
            },

            TestCase(name: "开启开关的提肛运动到点先发默认通知并安排升级，未响应升级为全屏强弹窗") {
                let s = try settingsWithPelvicFloor(enabled: true, strongPopup: true)
                let task = PelvicFloorTask()
                let c = cp(taskID: TaskIDs.pelvicFloor)
                let taskCtx = TaskContext(now: c.at, schedule: s.schedule, settings: s, calendar: cal,
                                          drankMl: 0, expectedMl: 0, shortfallMl: 0, isSnoozeResume: false)
                let policy = task.policy(for: c, context: taskCtx)
                let copyProvider: (Checkpoint, TaskContext) -> NotificationCopy = { cp, ctx in
                    task.copy(for: cp, context: ctx)
                }

                // 1) 到点：仍先投递默认系统通知，同时安排升级唤醒
                let atCtx = makeContext(now: c.at, settings: s, checkpoints: [c],
                                        policies: [TaskIDs.pelvicFloor: policy], copyProvider: copyProvider)
                let reached = ReminderStateMachine.reduce(states: [:], event: .checkpointReached(c), ctx: atCtx)
                let deliveries = reached.effects.compactMap { effect -> Delivery? in
                    if case .present(let d) = effect { return d }
                    return nil
                }
                try expectEqual(deliveries.count, 1)
                try expectEqual(deliveries[0].kind, .systemNotification)
                try expectEqual(deliveries[0].taskID, TaskIDs.pelvicFloor)
                try expectEqual(deliveries[0].title, "做一组提肛运动")
                let scheduledEscalate = reached.effects.contains { effect in
                    if case .scheduleWakeup(_, let key) = effect { return key == WakeupKey.escalate(c.id) }
                    return false
                }
                try expect(scheduledEscalate, "开启全屏开关后应安排升级唤醒")

                // 2) 升级到点：弹出全屏强弹窗，使用任务自身文案且不出现快捷饮水档位
                let escNow = c.at.addingTimeInterval(60)
                let escCtx = makeContext(now: escNow, settings: s, checkpoints: [c],
                                         policies: [TaskIDs.pelvicFloor: policy], copyProvider: copyProvider)
                let states: [String: ReminderState] = [
                    c.id: .notified(deliveryID: "d1", notifiedAt: c.at, snoozeCount: 0)
                ]
                let escalated = ReminderStateMachine.reduce(states: states,
                                                            event: .escalationDelayElapsed(checkpointID: c.id),
                                                            ctx: escCtx)
                let requests = escalated.effects.compactMap { effect -> FullScreenRequest? in
                    if case .presentFullScreen(let r) = effect { return r }
                    return nil
                }
                try expectEqual(requests.count, 1)
                try expectEqual(requests[0].taskID, TaskIDs.pelvicFloor)
                try expectEqual(requests[0].headline, "做一组提肛运动")
                try expectEqual(requests[0].confirmButtonTitle, "已完成，继续工作")
                try expect(!requests[0].shouldLogWater)
                try expect(requests[0].quickAddMlOptions.isEmpty)
                try expect(requests[0].resolvedQuickAddMlOptions.isEmpty, "非喝水任务不应出现快捷饮水档位")
                try expectEqual(escalated.states[c.id],
                                .escalated(windowID: requests[0].windowID,
                                           shownAt: escNow,
                                           unlockableAt: requests[0].unlockableAt))
            },

            TestCase(name: "未开启全屏开关时提肛运动使用默认提醒：只投递通知且不升级") {
                let s = try settingsWithPelvicFloor(enabled: true, strongPopup: false)
                let task = PelvicFloorTask()
                let c = cp(taskID: TaskIDs.pelvicFloor)
                let taskCtx = TaskContext(now: c.at, schedule: s.schedule, settings: s, calendar: cal,
                                          drankMl: 0, expectedMl: 0, shortfallMl: 0, isSnoozeResume: false)
                let policy = task.policy(for: c, context: taskCtx)
                let copyProvider: (Checkpoint, TaskContext) -> NotificationCopy = { cp, ctx in
                    task.copy(for: cp, context: ctx)
                }
                let ctx = makeContext(now: c.at, settings: s, checkpoints: [c],
                                      policies: [TaskIDs.pelvicFloor: policy], copyProvider: copyProvider)
                let reached = ReminderStateMachine.reduce(states: [:], event: .checkpointReached(c), ctx: ctx)
                let deliveries = reached.effects.compactMap { effect -> Delivery? in
                    if case .present(let d) = effect { return d }
                    return nil
                }
                try expectEqual(deliveries.count, 1)
                try expectEqual(deliveries[0].kind, .systemNotification)
                try expectEqual(deliveries[0].title, "做一组提肛运动")
                let scheduledEscalate = reached.effects.contains { effect in
                    if case .scheduleWakeup(_, let key) = effect { return key == WakeupKey.escalate(c.id) }
                    return false
                }
                try expect(!scheduledEscalate, "未开启全屏开关时不应安排升级唤醒")

                let states: [String: ReminderState] = [
                    c.id: .notified(deliveryID: "d1", notifiedAt: c.at, snoozeCount: 0)
                ]
                let esc = ReminderStateMachine.reduce(states: states,
                                                      event: .escalationDelayElapsed(checkpointID: c.id),
                                                      ctx: ctx)
                let hasFullScreen = esc.effects.contains { effect in
                    if case .presentFullScreen = effect { return true }
                    return false
                }
                try expect(!hasFullScreen, "未开启全屏开关时升级事件也不应弹全屏")
                try expectEqual(esc.states[c.id], states[c.id], "保持普通通知状态")
            },

            TestCase(name: "轻量提醒预设关闭强弹窗后各条任务开关同步") {
                var s = AppSettings.default
                PresetKind.lightReminder.apply(to: &s)
                try expect(!s.reminder.strongPopupsEnabled)
                try expectEqual(s.reminder.strongPopupTaskIDs, [TaskIDs.water])
                try expect(s.reminder.taskConfigs[TaskIDs.water]?.strongPopup == true)
                try expect(s.reminder.taskConfigs[TaskIDs.eyeRest]?.strongPopup == false)
                try expect(s.reminder.taskConfigs[TaskIDs.standUp]?.strongPopup == false)
            },

            TestCase(name: "SettingsStore 持久化单条全屏开关，重新加载后仍生效") {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("sipmoment-strong-\(UUID().uuidString)")
                let paths = AppPaths(baseDirectory: tmp)
                try paths.prepare()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let db = try Database(path: paths.databaseURL.path)
                try Migrations.migrate(db)

                let store = SettingsStore(database: db)
                var s = store.settings
                var cfg = try expectNotNil(s.reminder.taskConfigs[TaskIDs.pelvicFloor])
                cfg.enabled = true
                cfg.strongPopup = true
                s.reminder.taskConfigs[TaskIDs.pelvicFloor] = cfg
                try store.update(s)

                let reloaded = SettingsStore(database: db)
                try expect(reloaded.settings.reminder.taskConfigs[TaskIDs.pelvicFloor]?.strongPopup == true,
                           "重载后提肛运动全屏开关应保持开启")
                try expect(reloaded.settings.reminder.taskConfigs[TaskIDs.pelvicFloor]?.enabled == true)
                try expect(reloaded.settings.reminder.isStrongPopupEnabled(for: TaskIDs.pelvicFloor))
                try expect(reloaded.settings.reminder.strongPopupTaskIDs.contains(TaskIDs.pelvicFloor))
                try expect(reloaded.settings.reminder.taskConfigs[TaskIDs.eyeRest]?.strongPopup == true,
                           "未改动的其他提醒开关应保持原值")
            },
        ])
    }
}
