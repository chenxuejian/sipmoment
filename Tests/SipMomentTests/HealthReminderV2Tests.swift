import Foundation
import SipMomentKit

enum HealthReminderV2Tests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    private static func cp(taskID: TaskID = TaskIDs.water,
                           id: String = "water-2024-01-15-10:30",
                           minute: Int = 630) -> Checkpoint {
        Checkpoint(id: id, taskID: taskID, localDate: day,
                   at: cal.date(on: day, minuteOfDay: minute),
                   kind: .regular, sequence: 0)
    }

    private static func makeContext(now: Date,
                                    settings: AppSettings = AppSettings(),
                                    policy: CheckpointPolicy = .water,
                                    lastStrongPopupAt: Date? = nil) -> ReduceContext {
        let quiet = QuietContext(now: now,
                                 schedule: settings.schedule,
                                 settings: settings,
                                 calendar: cal,
                                 taskID: TaskIDs.water)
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
            checkpoints: [cp()],
            policies: [TaskIDs.water: policy],
            strictEscalationsToday: 0,
            consecutiveLongPressSkips: 0,
            interruptionReason: nil,
            copyProvider: nil,
            lastStrongPopupAt: lastStrongPopupAt
        )
    }

    private static func notified(_ id: String) -> [String: ReminderState] {
        [id: .notified(deliveryID: "d1", notifiedAt: cp().at, snoozeCount: 0)]
    }

    static var suite: TestSuite {
        TestSuite(name: "HealthReminderV2", cases: [

            TestCase(name: "TaskReminderConfig.defaults 覆盖 12 类且默认只开 3 类强弹窗") {
                let configs = TaskReminderConfig.defaults()
                try expectEqual(configs.count, 12)
                let enabled = configs.filter { $0.value.enabled }.keys.sorted()
                try expectEqual(enabled, [TaskIDs.eyeRest, TaskIDs.standUp, TaskIDs.water].sorted())
                let strong = configs.filter { $0.value.strongPopup }.keys.sorted()
                try expectEqual(strong, [TaskIDs.eyeRest, TaskIDs.standUp, TaskIDs.water].sorted())
                let tiers: [TaskID: ReminderTier] = [
                    TaskIDs.water: .strong, TaskIDs.eyeRest: .strong, TaskIDs.standUp: .strong,
                    TaskIDs.stretch: .guided, TaskIDs.posture: .guided,
                    TaskIDs.breathing: .guided, TaskIDs.microBreak: .guided,
                    TaskIDs.pelvicFloor: .guided,
                    TaskIDs.pomodoro: .gentle, TaskIDs.bedtime: .gentle,
                    TaskIDs.screenTime: .gentle, TaskIDs.sunlight: .gentle
                ]
                for (id, tier) in tiers {
                    try expectEqual(configs[id]?.tier, tier, "\(id) 层级应为 \(tier)")
                }
            },

            TestCase(name: "强弹窗默认参数：总开关开、间隔 30 分钟、3 类、会议与专注抑制开") {
                let r = AppSettings.default.reminder
                try expect(r.strongPopupsEnabled)
                try expectEqual(r.strongPopupMinIntervalMinutes, 30)
                try expectEqual(Set(r.strongPopupTaskIDs), Set([TaskIDs.water, TaskIDs.standUp, TaskIDs.eyeRest]))
                try expectNil(r.silenceAllUntil)
                try expect(r.suppressDuringMeetings)
                try expect(r.suppressDuringFocus)
            },

            TestCase(name: "SettingsValidator：强弹窗最小间隔 20–45 与任务间隔 5–240 校验") {
                var s = AppSettings.default
                s.reminder.strongPopupMinIntervalMinutes = 19
                try expectNotNil(SettingsValidator.validate(s)[.strongPopupMinInterval])
                s.reminder.strongPopupMinIntervalMinutes = 46
                try expectNotNil(SettingsValidator.validate(s)[.strongPopupMinInterval])
                s.reminder.strongPopupMinIntervalMinutes = 20
                try expectNil(SettingsValidator.validate(s)[.strongPopupMinInterval])
                s.reminder.strongPopupMinIntervalMinutes = 45
                try expectNil(SettingsValidator.validate(s)[.strongPopupMinInterval])

                var t = AppSettings.default
                var cfg = try expectNotNil(t.reminder.taskConfigs[TaskIDs.stretch])
                cfg.intervalMinutes = 4
                t.reminder.taskConfigs[TaskIDs.stretch] = cfg
                try expectNotNil(SettingsValidator.validate(t)[.taskInterval])
                cfg.intervalMinutes = 241
                t.reminder.taskConfigs[TaskIDs.stretch] = cfg
                try expectNotNil(SettingsValidator.validate(t)[.taskInterval])
                cfg.intervalMinutes = 5
                t.reminder.taskConfigs[TaskIDs.stretch] = cfg
                try expectNil(SettingsValidator.validate(t)[.taskInterval])
            },

            TestCase(name: "PauseScope.twoHours 暂停到 now + 7200 秒") {
                let now = cal.date(on: day, minuteOfDay: 600)
                let until = PauseScope.twoHours.pauseUntil(now: now, schedule: .default, calendar: cal)
                try expect(abs(until.timeIntervalSince(now) - 7200) < 0.001, "应暂停 7200 秒")
                try expectEqual(PauseScope.twoHours.displayName, "暂停 2 小时")
            },

            TestCase(name: "SilenceAllRule：一键静默期间全部抑制，过期后放行") {
                let now = cal.date(on: day, minuteOfDay: 600)
                var s = AppSettings.default
                s.reminder.silenceAllUntil = now.addingTimeInterval(600)
                let quiet = QuietContext(now: now, settings: s, calendar: cal)
                try expectEqual(SilenceAllRule().evaluate(quiet), .suppress(.manualPause))

                s.reminder.silenceAllUntil = now.addingTimeInterval(-1)
                try expectEqual(SilenceAllRule().evaluate(QuietContext(now: now, settings: s, calendar: cal)), .allow)
                try expectEqual(SilenceAllRule().evaluate(QuietContext(now: now, settings: .default, calendar: cal)), .allow)
            },

            TestCase(name: "FocusRule：专注会话 / 专注应用前台抑制，可关闭开关") {
                let now = cal.date(on: day, minuteOfDay: 600)
                let active = QuietContext(now: now, calendar: cal, isFocusSessionActive: true)
                try expectEqual(FocusRule().evaluate(active), .suppress(.meetingWhitelist))

                let inIDE = QuietContext(now: now, calendar: cal, frontmostBundleID: "com.apple.dt.Xcode")
                try expectEqual(FocusRule().evaluate(inIDE), .suppress(.meetingWhitelist))

                var off = AppSettings.default
                off.reminder.suppressDuringFocus = false
                let disabled = QuietContext(now: now, settings: off, calendar: cal,
                                            frontmostBundleID: "com.apple.dt.Xcode",
                                            isFocusSessionActive: true)
                try expectEqual(FocusRule().evaluate(disabled), .allow)

                let normal = QuietContext(now: now, calendar: cal, frontmostBundleID: "com.apple.Safari")
                try expectEqual(FocusRule().evaluate(normal), .allow)
            },

            TestCase(name: "MeetingWhitelistRule 受 suppressDuringMeetings 开关控制") {
                let now = cal.date(on: day, minuteOfDay: 600)
                let meeting = QuietContext(now: now, calendar: cal, frontmostBundleID: "us.zoom.xos")
                try expectEqual(MeetingWhitelistRule().evaluate(meeting), .suppress(.meetingWhitelist))
                var off = AppSettings.default
                off.reminder.suppressDuringMeetings = false
                let disabled = QuietContext(now: now, settings: off, calendar: cal, frontmostBundleID: "us.zoom.xos")
                try expectEqual(MeetingWhitelistRule().evaluate(disabled), .allow)
            },

            TestCase(name: "FullScreenRequest 新字段默认值向后兼容") {
                let req = FullScreenRequest(windowID: "w", checkpointID: "c", taskID: TaskIDs.water,
                                            headline: "h", detail: "d", countdownSeconds: 10,
                                            unlockableAt: Date(), confirmAmountMl: 250, snoozeMinutes: 10)
                try expectNil(req.confirmButtonTitle)
                try expectNil(req.snoozeButtonTitle)
                try expect(req.allowsLongPressSkip)
                try expect(req.allowsExitStrictMode)
                try expect(req.shouldLogWater)
                try expect(req.quickAddMlOptions.isEmpty, "quickAddMlOptions 默认应为空以保持构造兼容")
                try expectEqual(req.resolvedQuickAddMlOptions, [30, 50, 100], "喝水任务缺省解析回统一三档")
            },

            TestCase(name: "A 级强弹窗：fullScreenCopy 参数化进入 FullScreenRequest（非喝水任务）") {
                let c = cp()
                let now = c.at
                let copy = FullScreenCopy(headline: "起来活动一下", detail: "走动 60 秒",
                                          confirmButtonTitle: "已完成，继续工作",
                                          shouldLogWater: false, countdownSeconds: 10)
                let policy = CheckpointPolicy(allowsEscalation: false, mergePriority: 60,
                                              mergeWindowSeconds: 90, requiresShortfallGate: false,
                                              maxPerDay: nil, strongPopup: true, fullScreenCopy: copy)
                let ctx = makeContext(now: now, policy: policy)
                let result = ReminderStateMachine.reduce(states: notified(c.id),
                                                         event: .escalationDelayElapsed(checkpointID: c.id),
                                                         ctx: ctx)
                let requests = result.effects.compactMap { effect -> FullScreenRequest? in
                    if case .presentFullScreen(let r) = effect { return r }
                    return nil
                }
                try expectEqual(requests.count, 1)
                try expectEqual(requests[0].headline, "起来活动一下")
                try expectEqual(requests[0].confirmButtonTitle, "已完成，继续工作")
                try expect(!requests[0].shouldLogWater)
                try expectEqual(requests[0].countdownSeconds, 10)
            },

            TestCase(name: "强弹窗跨任务最小间隔互斥：30 分钟内不重复弹全屏") {
                let c = cp()
                let now = c.at
                let copy = FullScreenCopy(headline: "看看远处", detail: "20 秒", confirmButtonTitle: "已完成", shouldLogWater: false)
                let policy = CheckpointPolicy(allowsEscalation: false, mergePriority: 40,
                                              mergeWindowSeconds: 90, requiresShortfallGate: false,
                                              maxPerDay: nil, strongPopup: true, fullScreenCopy: copy)
                let throttled = makeContext(now: now, policy: policy, lastStrongPopupAt: now.addingTimeInterval(-600))
                let r1 = ReminderStateMachine.reduce(states: notified(c.id),
                                                     event: .escalationDelayElapsed(checkpointID: c.id),
                                                     ctx: throttled)
                try expectEqual(r1.states[c.id], notified(c.id)[c.id], "间隔内保持 notified")
                try expect(r1.effects.isEmpty, "间隔内不应产生全屏副作用")

                let allowed = makeContext(now: now, policy: policy, lastStrongPopupAt: now.addingTimeInterval(-1800))
                let r2 = ReminderStateMachine.reduce(states: notified(c.id),
                                                     event: .escalationDelayElapsed(checkpointID: c.id),
                                                     ctx: allowed)
                let hasFullScreen = r2.effects.contains { effect in
                    if case .presentFullScreen = effect { return true }
                    return false
                }
                try expect(hasFullScreen, "超过最小间隔应允许全屏")
            },

            TestCase(name: "强弹窗总开关关闭时 A 级策略不升级") {
                let c = cp()
                var s = AppSettings.default
                s.reminder.strongPopupsEnabled = false
                let policy = CheckpointPolicy(allowsEscalation: false, mergePriority: 40,
                                              mergeWindowSeconds: 90, requiresShortfallGate: false,
                                              maxPerDay: nil, strongPopup: true,
                                              fullScreenCopy: FullScreenCopy(headline: "h", detail: "d", confirmButtonTitle: "ok"))
                let ctx = makeContext(now: c.at, settings: s, policy: policy)
                let r = ReminderStateMachine.reduce(states: notified(c.id),
                                                    event: .escalationDelayElapsed(checkpointID: c.id),
                                                    ctx: ctx)
                try expectEqual(r.states[c.id], notified(c.id)[c.id])
                try expect(r.effects.isEmpty)
            },

            TestCase(name: "一键静默命中升级前静默链：A 级强弹窗被抑制并记 missed") {
                let c = cp()
                var s = AppSettings.default
                s.reminder.silenceAllUntil = c.at.addingTimeInterval(3600)
                let policy = CheckpointPolicy(allowsEscalation: false, mergePriority: 40,
                                              mergeWindowSeconds: 90, requiresShortfallGate: false,
                                              maxPerDay: nil, strongPopup: true,
                                              fullScreenCopy: FullScreenCopy(headline: "h", detail: "d", confirmButtonTitle: "ok"))
                let ctx = makeContext(now: c.at, settings: s, policy: policy)
                let r = ReminderStateMachine.reduce(states: notified(c.id),
                                                    event: .escalationDelayElapsed(checkpointID: c.id),
                                                    ctx: ctx)
                try expectEqual(r.states[c.id], .missed(reason: .manualPause))
                let hasFullScreen = r.effects.contains { effect in
                    if case .presentFullScreen = effect { return true }
                    return false
                }
                try expect(!hasFullScreen, "静默命中不应弹全屏")
            },

            TestCase(name: "9 类 B/C 级任务默认关闭，开启后生成检查点与文案") {
                let tasks: [any WellnessTask] = [
                    StretchTask(), PostureTask(), BreathingTask(), MicroBreakTask(),
                    PelvicFloorTask(), PomodoroTask(), BedtimeTask(), ScreenTimeTask(), SunlightTask()
                ]
                try expectEqual(tasks.count, 9)
                let context = TaskContext(now: cal.date(on: day, minuteOfDay: 600),
                                          schedule: .default, settings: .default, calendar: cal,
                                          drankMl: 0, expectedMl: 0, shortfallMl: 0, isSnoozeResume: false)
                for task in tasks {
                    let off = task.checkpoints(for: day, schedule: .default, settings: .default, calendar: cal)
                    try expectEqual(off.count, 0, "\(task.id) 默认关闭")

                    var settings = AppSettings.default
                    var cfg = try expectNotNil(settings.reminder.taskConfigs[task.id], "\(task.id) 应有默认配置")
                    cfg.enabled = true
                    settings.reminder.taskConfigs[task.id] = cfg
                    let on = task.checkpoints(for: day, schedule: .default, settings: settings, calendar: cal)
                    try expect(on.count > 0, "\(task.id) 开启后应有检查点")
                    try expect(on.allSatisfy { $0.taskID == task.id })

                    let c = on[0]
                    let copy = task.copy(for: c, context: context)
                    try expect(!copy.title.isEmpty && !copy.body.isEmpty, "\(task.id) 文案不应为空")
                    let policy = task.policy(for: c, context: context)
                    try expect(!policy.allowsEscalation)
                    try expect(!policy.strongPopup)
                    try expectNil(policy.fullScreenCopy)
                    try expectNil(task.snapshot(context: context))
                }
            },

            TestCase(name: "旧版 ReminderSettings JSON 缺少 v2 字段时向后兼容解码") {
                let json = """
                {"style":"strict","snoozeMinutes":20,"eyeRestEnabled":false,"standUpEnabled":false}
                """
                let decoder = JSONDecoder()
                let decoded = try decoder.decode(ReminderSettings.self, from: Data(json.utf8))
                try expectEqual(decoded.style, .strict)
                try expectEqual(decoded.snoozeMinutes, 20)
                try expect(!decoded.eyeRestEnabled, "显式旧值应保留")
                try expect(!decoded.standUpEnabled)
                try expect(decoded.strongPopupsEnabled, "缺失的新字段回落默认 true")
                try expectEqual(decoded.strongPopupMinIntervalMinutes, 30)
                try expectEqual(decoded.taskConfigs.count, 12)
            },
        ])
    }
}
