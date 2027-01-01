import Foundation
@testable import SipMomentKit

/// v3.0 专注优先策略（全局预算 / 分级投递 / 定时免打扰 / 限时专注会话）回归测试。
///
/// 覆盖四层：
/// 1. 领域层：DND 窗口（普通 / 跨午夜 / 星期）、预设、路由层级、注意力预算；
/// 2. 设置层：默认值、Codable 往返、旧 JSON 兼容、校验边界；
/// 3. reducer 层：T0 仅记录、T1 角标降级、通知预算降级、全屏冷却 / 日上限、软/硬 DND；
/// 4. 引擎层：focusEnd 唤醒、角标降级投递不排升级。
enum FocusPolicyTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15) // 周一（weekday = 2）
    private static let sunday = LocalDate(year: 2024, month: 1, day: 14)

    // MARK: - 构造辅助

    private static func cp(_ id: String, taskID: TaskID, minute: Int) -> Checkpoint {
        Checkpoint(id: id, taskID: taskID, localDate: day,
                   at: cal.date(on: day, minuteOfDay: minute),
                   kind: .regular, sequence: 0)
    }

    private static func strongPolicy(logWater: Bool = false) -> CheckpointPolicy {
        CheckpointPolicy(allowsEscalation: false, mergePriority: 100,
                         mergeWindowSeconds: 90, requiresShortfallGate: false,
                         maxPerDay: nil, strongPopup: true,
                         fullScreenCopy: FullScreenCopy(headline: "提醒", detail: "d",
                                                        confirmButtonTitle: "已完成，继续工作",
                                                        shouldLogWater: logWater))
    }

    private static func focusSettings(enabled: Bool = true) -> AppSettings {
        var s = AppSettings.default
        s.reminder.focusPolicy.enabled = enabled
        return s
    }

    private static func lateEditorialRules() -> [any QuietRule] {
        [SilenceAllRule(), ScheduledDNDRule(), ManualPauseRule(), SleepLockRule(),
         MeetingWhitelistRule(), IdleRule(), LunchRule(), GoalReachedRule(), FocusRule()]
    }

    private static func makeContext(now: Date,
                                    settings: AppSettings,
                                    checkpoints: [Checkpoint],
                                    policies: [TaskID: CheckpointPolicy],
                                    strictEscalationsToday: Int = 0,
                                    budget: AttentionBudget = AttentionBudget(),
                                    lastStrongPopupAtByTask: [TaskID: Date] = [:],
                                    lastFullScreenPopupAt: Date? = nil,
                                    rules: [any QuietRule]? = nil) -> ReduceContext {
        let quiet = QuietContext(now: now,
                                 schedule: settings.schedule,
                                 settings: settings,
                                 calendar: cal,
                                 checkpointMinute: checkpoints.first.map { $0.minuteOfDay(in: cal) },
                                 taskID: checkpoints.first?.taskID ?? TaskIDs.water)
        return ReduceContext(
            now: now,
            schedule: settings.schedule,
            settings: settings,
            calendar: cal,
            drankMl: 0,
            quietContext: quiet,
            quietRules: rules ?? lateEditorialRules(),
            checkpoints: checkpoints,
            policies: policies,
            strictEscalationsToday: strictEscalationsToday,
            consecutiveLongPressSkips: 0,
            interruptionReason: nil,
            copyProvider: nil,
            lastStrongPopupAt: budget.lastFullScreenAt,
            lastStrongPopupAtByTask: lastStrongPopupAtByTask,
            lastFullScreenPopupAt: lastFullScreenPopupAt,
            attentionBudget: budget
        )
    }

    private static func deliveries(_ effects: [Effect]) -> [Delivery] {
        effects.compactMap { effect in
            if case .present(let d) = effect { return d }
            return nil
        }
    }

    private static func fullScreenRequests(_ effects: [Effect]) -> [FullScreenRequest] {
        effects.compactMap { effect in
            if case .presentFullScreen(let r) = effect { return r }
            return nil
        }
    }

    private static func persisted(_ effects: [Effect]) -> [EventRecord] {
        effects.compactMap { effect in
            if case .persist(let r) = effect { return r }
            return nil
        }
    }

    private static func escalateWakeups(_ effects: [Effect]) -> [String] {
        effects.compactMap { effect in
            if case .scheduleWakeup(_, let key) = effect, key.hasPrefix("escalate:") { return key }
            return nil
        }
    }

    // MARK: - 引擎测试辅助

    /// 线程安全的假时钟：引擎的 sleep 在协作线程注册等待者、测试在主线程推进时间，
    /// 必须加锁并在「注册时已到点」立即 resume，避免两者竞态导致唤醒偶发丢失。
    private final class EngineFakeClock: Clock {
        private let lock = NSLock()
        private var storage: Date
        private var waiters: [(deadline: Date, continuation: CheckedContinuation<Void, Error>)] = []

        var now: Date {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }

        init(now: Date) { self.storage = now }

        func monotonicNow() -> ContinuousClock.Instant { ContinuousClock().now }

        func sleep(until deadline: Date) async throws {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if deadline <= storage {
                    lock.unlock()
                    continuation.resume()
                    return
                }
                waiters.append((deadline, continuation))
                lock.unlock()
            }
        }

        func advance(to date: Date) {
            lock.lock()
            storage = date
            let due = waiters.filter { $0.deadline <= storage }
            waiters.removeAll { $0.deadline <= storage }
            lock.unlock()
            for item in due { item.continuation.resume() }
        }
    }

    private final class EngineRecorder {
        var fullScreen: [FullScreenRequest] = []
        var focusEndCount = 0
    }

    private static func waitOnMain(until condition: () -> Bool, timeout: TimeInterval = 3.0) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.005))
        }
        return true
    }

    private static func pumpMain(_ seconds: TimeInterval = 0.15) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
    }

    // MARK: - 套件

    static var suite: TestSuite {
        TestSuite(name: "FocusPolicy", cases: [

            // MARK: 领域层：DND 窗口

            TestCase(name: "DNDWindow：普通窗口左闭右开 + 星期过滤") {
                // 每天 09:00–11:00
                let w = DNDWindow(id: "w", weekdays: [], startMinute: 540, endMinute: 660, mode: .hard)
                try expect(!w.isActive(at: cal.date(on: day, minuteOfDay: 539), calendar: cal), "开始前 1 分钟不命中")
                try expect(w.isActive(at: cal.date(on: day, minuteOfDay: 540), calendar: cal), "开始时刻命中（左闭）")
                try expect(w.isActive(at: cal.date(on: day, minuteOfDay: 659), calendar: cal), "结束前 1 分钟命中")
                try expect(!w.isActive(at: cal.date(on: day, minuteOfDay: 660), calendar: cal), "结束时刻不命中（右开）")

                // 仅周一（weekday = 2）：周一命中，周日不命中
                let mondayOnly = DNDWindow(id: "m", weekdays: [2], startMinute: 540, endMinute: 660, mode: .soft)
                try expect(mondayOnly.isActive(at: cal.date(on: day, minuteOfDay: 600), calendar: cal), "周一应命中")
                try expect(!mondayOnly.isActive(at: cal.date(on: sunday, minuteOfDay: 600), calendar: cal), "周日不应命中")
            },

            TestCase(name: "DNDWindow：跨午夜窗口 + 午夜后归属前一天星期") {
                // 周日（weekday=1）22:00–02:00
                let w = DNDWindow(id: "night", weekdays: [1], startMinute: 22 * 60, endMinute: 2 * 60, mode: .hard)
                try expect(w.isActive(at: cal.date(on: sunday, minuteOfDay: 23 * 60), calendar: cal), "周日 23:00 应命中")
                try expect(w.isActive(at: cal.date(on: sunday.nextDay(in: cal), minuteOfDay: 60), calendar: cal),
                           "周一 01:00 属于周日窗口应命中")
                try expect(!w.isActive(at: cal.date(on: day, minuteOfDay: 23 * 60), calendar: cal), "周一 23:00 不属于周日窗口")
                try expect(!w.isActive(at: cal.date(on: day, minuteOfDay: 12 * 60), calendar: cal), "中午不命中")
                try expect(w.isValid, "跨午夜窗口合法")
                try expect(!DNDWindow(id: "bad", startMinute: 600, endMinute: 600).isValid, "起止相同应判非法")
                try expect(!DNDWindow(id: "bad2", weekdays: [8], startMinute: 600, endMinute: 660).isValid, "星期越界应判非法")
            },

            TestCase(name: "ScheduledDNDRule：hard 命中静默 / soft 不进入静默链 / 策略关闭不生效") {
                let noon = cal.date(on: day, minuteOfDay: 765) // 12:45
                var s = focusSettings()
                s.reminder.focusPolicy.dndWindows = [.lunchPreset(mode: .hard)]
                let hard = QuietContext(now: noon, settings: s, calendar: cal)
                try expectEqual(ScheduledDNDRule().evaluate(hard), .suppress(.scheduledDND))

                s.reminder.focusPolicy.dndWindows = [.lunchPreset(mode: .soft)]
                try expectEqual(ScheduledDNDRule().evaluate(QuietContext(now: noon, settings: s, calendar: cal)), .allow,
                                "soft 仅屏蔽全屏，不应进入静默链")

                s.reminder.focusPolicy.enabled = false
                s.reminder.focusPolicy.dndWindows = [.lunchPreset(mode: .hard)]
                try expectEqual(ScheduledDNDRule().evaluate(QuietContext(now: noon, settings: s, calendar: cal)), .allow,
                                "专注策略关闭时定时免打扰不生效")

                // 窗口外放行（10:00）
                s.reminder.focusPolicy.enabled = true
                try expectEqual(ScheduledDNDRule().evaluate(QuietContext(now: cal.date(on: day, minuteOfDay: 600), settings: s, calendar: cal)),
                                .allow, "窗口外应放行")
            },

            // MARK: 领域层：预设 / 路由 / 预算

            TestCase(name: "FocusPreset：专注优先 / 均衡 / 严格自律 写入预算与任务开关且通过校验") {
                var s = AppSettings.default
                try expect(!s.reminder.focusPolicy.enabled, "默认关闭专注策略，保持既有节奏")
                try expectEqual(s.reminder.focusPolicy.preset, FocusPreset.custom)

                FocusPreset.focusFirst.apply(to: &s)
                try expect(s.reminder.focusPolicy.enabled)
                try expectEqual(s.reminder.focusPolicy.fullScreenDailyCap, 3)
                try expectEqual(s.reminder.focusPolicy.fullScreenCooldownMinutes, 60)
                try expectEqual(s.reminder.focusPolicy.dndWindows.first?.id, DNDWindow.lunchPresetID)
                try expectEqual(s.reminder.strongPopupTaskIDs, [TaskIDs.water], "专注优先仅保留喝水可全屏")
                try expect(SettingsValidator.validate(s).isEmpty, "预设结果应通过校验：\(SettingsValidator.validate(s))")

                FocusPreset.balanced.apply(to: &s)
                try expectEqual(s.reminder.focusPolicy.fullScreenDailyCap, 4)
                try expectEqual(s.reminder.focusPolicy.fullScreenCooldownMinutes, 45)
                try expectEqual(Set(s.reminder.strongPopupTaskIDs), Set([TaskIDs.water, TaskIDs.standUp]))
                try expect(SettingsValidator.validate(s).isEmpty)

                FocusPreset.strictSelf.apply(to: &s)
                try expect(!s.reminder.focusPolicy.enabled, "严格自律回退旧行为（不做全局预算）")
                try expectEqual(s.reminder.strictDailyCap, 8)
                try expectEqual(s.reminder.strongPopupTaskIDs.count, 4)
                try expect(SettingsValidator.validate(s).isEmpty)

                // custom 不应改动设置
                let before = s
                FocusPreset.custom.apply(to: &s)
                try expectEqual(s, before, "custom 预设不应修改任何字段")
            },

            TestCase(name: "ReminderRouter.tier：旧行为不变 + 专注策略显式投递方式覆盖") {
                var s = AppSettings.default
                s.reminder.taskConfigs[TaskIDs.pelvicFloor]?.strongPopup = true
                try expectEqual(ReminderRouter.tier(for: TaskIDs.water, settings: s), .fullScreen)
                try expectEqual(ReminderRouter.tier(for: TaskIDs.pelvicFloor, settings: s), .fullScreen)
                s.reminder.taskConfigs[TaskIDs.pelvicFloor]?.strongPopup = false
                try expectEqual(ReminderRouter.tier(for: TaskIDs.pelvicFloor, settings: s), .notification)

                s.reminder.focusPolicy.enabled = true
                s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .notification
                try expectEqual(ReminderRouter.tier(for: TaskIDs.water, settings: s), .notification,
                                "显式轻提示应覆盖 strongPopup")
                s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .silent
                try expectEqual(ReminderRouter.tier(for: TaskIDs.water, settings: s), .silent)
                s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .badge
                try expectEqual(ReminderRouter.tier(for: TaskIDs.water, settings: s), .badge)
                s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .fullScreen
                try expectEqual(ReminderRouter.tier(for: TaskIDs.water, settings: s), .fullScreen)
                s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .auto
                s.reminder.taskConfigs[TaskIDs.water]?.strongPopup = false
                try expectEqual(ReminderRouter.tier(for: TaskIDs.water, settings: s), .notification)

                // allowsFullScreen：auto 沿用任务策略层结论；显式 notification 禁止升级；显式 fullScreen 即使策略不支持也允许
                s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .auto
                s.reminder.taskConfigs[TaskIDs.water]?.strongPopup = false
                try expect(!ReminderRouter.allowsFullScreen(policyStrongPopup: false, taskID: TaskIDs.water, settings: s),
                           "auto 沿用任务策略层结论 false")
                s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .notification
                try expect(!ReminderRouter.allowsFullScreen(policyStrongPopup: true, taskID: TaskIDs.water, settings: s),
                           "显式轻提示不允许升级全屏")
                s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .fullScreen
                try expect(ReminderRouter.allowsFullScreen(policyStrongPopup: false, taskID: TaskIDs.water, settings: s),
                           "显式全屏即使任务策略不支持也允许")
                s.reminder.focusPolicy.enabled = false
                try expect(ReminderRouter.allowsFullScreen(policyStrongPopup: true, taskID: TaskIDs.water, settings: s),
                           "专注策略关闭时沿用旧语义")
                var masterOff = s
                masterOff.reminder.strongPopupsEnabled = false
                try expect(!ReminderRouter.allowsFullScreen(policyStrongPopup: true, taskID: TaskIDs.water, settings: masterOff),
                           "总开关关闭时始终不允许")
            },

            TestCase(name: "AttentionBudget：全屏日上限取小 + 全局冷却 + 通知上限与最小间隔") {
                let now = cal.date(on: day, minuteOfDay: 600)
                var s = focusSettings()
                let cap = AttentionBudget(fullScreenCount: 3, lastFullScreenAt: nil)
                try expectEqual(cap.fullScreenDecision(settings: s, now: now), .denied(.dailyCap), "达到日上限 3 次应拒绝")
                try expectEqual(AttentionBudget(fullScreenCount: 2, lastFullScreenAt: nil).fullScreenDecision(settings: s, now: now),
                                .allowed)
                // strictDailyCap 更小时取较小值
                s.reminder.strictDailyCap = 2
                try expectEqual(AttentionBudget(fullScreenCount: 2, lastFullScreenAt: nil).fullScreenDecision(settings: s, now: now),
                                .denied(.dailyCap), "应与 strictDailyCap 取较小值")
                s.reminder.strictDailyCap = 8
                // 全局冷却 60 分钟：10 分钟前弹过 → 拒绝并给出剩余秒数
                let cooling = AttentionBudget(fullScreenCount: 1, lastFullScreenAt: now.addingTimeInterval(-600))
                guard case .denied(.cooldown(let remaining)) = cooling.fullScreenDecision(settings: s, now: now) else {
                    throw TestError.assertionFailed("冷却期内应拒绝全屏")
                }
                try expect(abs(remaining - 3000) < 1, "冷却剩余应约 3000 秒，实际 \(remaining)")
                try expect(AttentionBudget(fullScreenCount: 1, lastFullScreenAt: now.addingTimeInterval(-3600))
                            .fullScreenDecision(settings: s, now: now) == .allowed, "冷却结束应允许")

                // 专注策略关闭 → 始终允许（由旧逻辑控制）
                s.reminder.focusPolicy.enabled = false
                try expectEqual(cap.fullScreenDecision(settings: s, now: now), .allowed)

                // 通知预算
                var f = focusSettings()
                try expectEqual(AttentionBudget(notificationCount: 12, lastNotificationAt: nil)
                                    .notificationDecision(settings: f, now: now), .denied(.dailyCap))
                try expectEqual(AttentionBudget(notificationCount: 1, lastNotificationAt: now.addingTimeInterval(-300))
                                    .notificationDecision(settings: f, now: now),
                                .denied(.cooldown(remainingSeconds: 600)), "15 分钟最小间隔内已过 5 分钟 → 剩 600 秒")
                try expect(AttentionBudget(notificationCount: 1, lastNotificationAt: now.addingTimeInterval(-900))
                            .notificationDecision(settings: f, now: now) == .allowed, "间隔已到应允许")
                f.reminder.focusPolicy.enabled = false
                try expectEqual(AttentionBudget(notificationCount: 99, lastNotificationAt: now)
                                    .notificationDecision(settings: f, now: now), .allowed)
            },

            // MARK: 设置层

            TestCase(name: "设置默认值 / Codable 往返 / 旧 JSON 缺字段回落") {
                let d = AppSettings.default.reminder
                try expect(!d.focusPolicy.enabled)
                try expectEqual(d.focusPolicy.fullScreenDailyCap, 3)
                try expectEqual(d.focusPolicy.fullScreenCooldownMinutes, 60)
                try expectEqual(d.focusPolicy.notificationDailyCap, 12)
                try expectEqual(d.focusPolicy.notificationMinGapMinutes, 15)
                try expectEqual(d.focusPolicy.focusSessionMinutes, 50)
                try expect(d.focusPolicy.dndWindows.isEmpty)
                try expectNil(d.focusSessionUntil)
                try expectEqual(d.taskConfigs[TaskIDs.water]?.deliveryMode, .auto)
                try expectEqual(d.taskConfigs[TaskIDs.water]?.importance, 2)

                var s = AppSettings.default
                s.reminder.focusPolicy.enabled = true
                s.reminder.focusPolicy.preset = .balanced
                s.reminder.focusPolicy.fullScreenDailyCap = 4
                s.reminder.focusPolicy.fullScreenCooldownMinutes = 45
                s.reminder.focusPolicy.notificationDailyCap = 16
                s.reminder.focusPolicy.notificationMinGapMinutes = 20
                s.reminder.focusPolicy.focusSessionMinutes = 90
                s.reminder.focusPolicy.dndWindows = [.lunchPreset(mode: .soft),
                                                     DNDWindow(id: "night", weekdays: [1, 2], startMinute: 1320,
                                                               endMinute: 360, mode: .hard)]
                s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .notification
                s.reminder.taskConfigs[TaskIDs.water]?.importance = 3
                let start = cal.date(on: day, minuteOfDay: 600)
                s.reminder.focusSessionStartedAt = start
                s.reminder.focusSessionUntil = start.addingTimeInterval(3000)

                let data = try JSONEncoder().encode(s)
                let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
                try expectEqual(decoded, s, "编码往返应保持一致")

                // 旧 JSON：无 focusPolicy / focusSession* / deliveryMode
                let legacy = """
                {"goal":{"dailyGoalMl":2000,"cupCapacityMl":1000,"markMl":850,"quickAddMl":[30,50,100]},\
                "reminder":{"style":"gentle","snoozeMinutes":15,"snoozeLimit":2,"mergeEnabled":true,\
                "taskConfigs":{"water":{"enabled":true,"intervalMinutes":30,"tier":"strong","strongPopup":true}}},\
                "quiet":{"idleThresholdMinutes":15,"meetingWhitelist":[]},\
                "general":{"showDockIcon":false,"launchAtLogin":false,"onboardingCompleted":false,"retentionDays":0},\
                "schedule":{"startMinute":510,"lunchStartMinute":720,"afternoonStartMinute":810,"endMinute":1080,"intervalMinutes":30},\
                "pause":{"pauseUntil":null,"lastScope":null}}
                """
                let legacyDecoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacy.utf8))
                try expect(!legacyDecoded.reminder.focusPolicy.enabled, "旧 JSON 缺 focusPolicy 回落关闭")
                try expectNil(legacyDecoded.reminder.focusSessionUntil)
                try expectEqual(legacyDecoded.reminder.taskConfigs[TaskIDs.water]?.strongPopup, true, "旧字段保留")
                try expectEqual(legacyDecoded.reminder.taskConfigs[TaskIDs.water]?.deliveryMode, .auto, "缺 deliveryMode 回落 auto")
                try expectEqual(legacyDecoded.reminder.taskConfigs[TaskIDs.water]?.importance, 2)
            },

            TestCase(name: "SettingsValidator：专注策略字段边界与非法 DND 窗口") {
                var s = focusSettings()
                s.reminder.focusPolicy.fullScreenDailyCap = 11
                try expect(SettingsValidator.validate(s)[.focusFullScreenDailyCap] != nil)
                s = focusSettings(); s.reminder.focusPolicy.fullScreenCooldownMinutes = 10
                try expect(SettingsValidator.validate(s)[.focusFullScreenCooldown] != nil)
                s = focusSettings(); s.reminder.focusPolicy.notificationDailyCap = 0
                try expect(SettingsValidator.validate(s)[.focusNotificationDailyCap] != nil)
                s = focusSettings(); s.reminder.focusPolicy.notificationMinGapMinutes = 121
                try expect(SettingsValidator.validate(s)[.focusNotificationMinGap] != nil)
                s = focusSettings(); s.reminder.focusPolicy.focusSessionMinutes = 4
                try expect(SettingsValidator.validate(s)[.focusSessionMinutes] != nil)
                s = focusSettings(); s.reminder.focusPolicy.dndWindows = [DNDWindow(id: "bad", startMinute: 600, endMinute: 600)]
                try expect(SettingsValidator.validate(s)[.focusDNDWindow] != nil, "起止相同的 DND 窗口应校验失败")
                s = focusSettings(); s.reminder.focusPolicy.dndWindows = [.lunchPreset(mode: .hard)]
                try expect(SettingsValidator.validate(s).isEmpty, "合法 DND 窗口不应报错")
                s = focusSettings(); s.reminder.taskConfigs[TaskIDs.water]?.importance = 4
                try expect(SettingsValidator.validate(s)[.taskImportance] != nil)
                s = focusSettings(); s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .silent
                try expect(SettingsValidator.validate(s).isEmpty, "仅记录是合法投递方式")
            },

            // MARK: reducer 层

            TestCase(name: "reducer T0：仅记录层级不投递 UI、不排升级，状态记 missed(.focusSilent)") {
                let now = cal.date(on: day, minuteOfDay: 630)
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                var s = focusSettings()
                s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .silent
                let ctx = makeContext(now: now, settings: s, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(logWater: true)])
                let result = ReminderStateMachine.reduce(states: [water.id: .planned],
                                                         event: .checkpointReached(water), ctx: ctx)
                try expect(deliveries(result.effects).isEmpty, "T0 不应投递任何通知")
                try expect(escalateWakeups(result.effects).isEmpty, "T0 不应排升级唤醒")
                try expectEqual(result.states[water.id], .missed(reason: .focusSilent))
                try expect(persisted(result.effects).contains { $0.kind == "missed" && $0.reason == MissReason.focusSilent.rawValue },
                           "应写入 missed(.focusSilent) 事件")
            },

            TestCase(name: "reducer T1：角标层级投递 badge + badge- 前缀，不排升级，升级事件也不弹全屏") {
                let now = cal.date(on: day, minuteOfDay: 630)
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                var s = focusSettings()
                s.reminder.taskConfigs[TaskIDs.water]?.deliveryMode = .badge
                let ctx = makeContext(now: now, settings: s, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(logWater: true)])
                let result = ReminderStateMachine.reduce(states: [water.id: .planned],
                                                         event: .checkpointReached(water), ctx: ctx)
                let delivery = try expectNotNil(deliveries(result.effects).first)
                try expectEqual(delivery.kind, .badge)
                try expect(delivery.id.hasPrefix(ReminderStateMachine.badgeDeliveryPrefix), "角标 deliveryID 应带 badge- 前缀")
                try expect(!delivery.soundEnabled)
                try expect(delivery.actions.isEmpty)
                try expect(escalateWakeups(result.effects).isEmpty, "T1 不应排升级唤醒")
                guard let notifiedState = result.states[water.id],
                      case .notified(let deliveryID, _, _) = notifiedState else {
                    throw TestError.assertionFailed("状态应为 notified")
                }
                try expect(deliveryID.hasPrefix("badge-"))

                // 即使收到升级事件也不弹全屏
                let escalated = ReminderStateMachine.reduce(states: result.states,
                                                            event: .escalationDelayElapsed(checkpointID: water.id),
                                                            ctx: ctx)
                try expect(fullScreenRequests(escalated.effects).isEmpty, "角标降级投递的检查点不参与全屏升级")
                try expectEqual(escalated.states[water.id]?.kindLabel, "notified")
            },

            TestCase(name: "reducer 通知预算耗尽：降级为角标并记录 focusBudget，不排升级") {
                let now = cal.date(on: day, minuteOfDay: 630)
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let s = focusSettings()
                let budget = AttentionBudget(notificationCount: 12, lastNotificationAt: nil)
                let ctx = makeContext(now: now, settings: s, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(logWater: true)], budget: budget)
                let result = ReminderStateMachine.reduce(states: [water.id: .planned],
                                                         event: .checkpointReached(water), ctx: ctx)
                let delivery = try expectNotNil(deliveries(result.effects).first)
                try expectEqual(delivery.kind, .badge, "超出通知日上限应降级为角标而不是丢弃")
                try expect(escalateWakeups(result.effects).isEmpty, "降级为角标后不应排升级")
                try expect(persisted(result.effects).contains { $0.kind == "focusBudget" && $0.reason == "dailyCap" },
                           "应记录 focusBudget(dailyCap)")
                guard let notifiedState = result.states[water.id],
                      case .notified(let deliveryID, _, _) = notifiedState else {
                    throw TestError.assertionFailed("应保持 notified 状态")
                }
                try expect(deliveryID.hasPrefix("badge-"))
            },

            TestCase(name: "reducer 通知最小间隔内：第二次通知降级为角标") {
                let now = cal.date(on: day, minuteOfDay: 630)
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let s = focusSettings()
                let budget = AttentionBudget(notificationCount: 1, lastNotificationAt: now.addingTimeInterval(-300))
                let ctx = makeContext(now: now, settings: s, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(logWater: true)], budget: budget)
                let result = ReminderStateMachine.reduce(states: [water.id: .planned],
                                                         event: .checkpointReached(water), ctx: ctx)
                let delivery = try expectNotNil(deliveries(result.effects).first)
                try expectEqual(delivery.kind, .badge)
                try expect(persisted(result.effects).contains { $0.kind == "focusBudget" && $0.reason == "cooldown" })
            },

            TestCase(name: "reducer 全屏全局冷却：到点升级被拦，保持 notified 并记录 focusBudget(cooldown)") {
                let now = cal.date(on: day, minuteOfDay: 631)
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let s = focusSettings()
                let budget = AttentionBudget(fullScreenCount: 1, lastFullScreenAt: now.addingTimeInterval(-600))
                // 10 分钟前全屏来自其他任务（眼休息）：同任务限流不拦截，仅全局冷却生效
                let ctx = makeContext(now: now, settings: s, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(logWater: true)],
                                      budget: budget,
                                      lastStrongPopupAtByTask: [TaskIDs.eyeRest: now.addingTimeInterval(-600)])
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dlv-w1", notifiedAt: water.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .escalationDelayElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                try expect(fullScreenRequests(result.effects).isEmpty, "全局冷却期内不应弹全屏")
                try expectEqual(result.states[water.id]?.kindLabel, "notified", "应保持 notified（由响应窗口兜底）")
                try expect(persisted(result.effects).contains { $0.kind == "focusBudget" && $0.reason == "cooldown" })
            },

            TestCase(name: "reducer 全屏日上限：达到上限后不再升级并记录 focusBudget(dailyCap)") {
                let now = cal.date(on: day, minuteOfDay: 631)
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let s = focusSettings()
                let budget = AttentionBudget(fullScreenCount: 3, lastFullScreenAt: nil)
                let ctx = makeContext(now: now, settings: s, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(logWater: true)], budget: budget)
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dlv-w1", notifiedAt: water.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .escalationDelayElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                try expect(fullScreenRequests(result.effects).isEmpty, "达到全屏日上限不应弹全屏")
                try expectEqual(result.states[water.id]?.kindLabel, "notified")
                try expect(persisted(result.effects).contains { $0.kind == "focusBudget" && $0.reason == "dailyCap" })
            },

            TestCase(name: "reducer 软 DND：轻提示照发，升级被拦并记录 scheduledDND(soft)") {
                let now = cal.date(on: day, minuteOfDay: 630) // 10:30
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                var s = focusSettings()
                s.reminder.focusPolicy.dndWindows = [DNDWindow(id: "soft", weekdays: [], startMinute: 600, endMinute: 660, mode: .soft)]
                let ctx = makeContext(now: now, settings: s, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(logWater: true)])
                let reached = ReminderStateMachine.reduce(states: [water.id: .planned],
                                                          event: .checkpointReached(water), ctx: ctx)
                let delivery = try expectNotNil(deliveries(reached.effects).first)
                try expectEqual(delivery.kind, .systemNotification, "soft DND 应保留轻提示")
                let escalated = ReminderStateMachine.reduce(states: reached.states,
                                                            event: .escalationDelayElapsed(checkpointID: water.id),
                                                            ctx: ctx)
                try expect(fullScreenRequests(escalated.effects).isEmpty, "soft DND 应屏蔽全屏")
                try expectEqual(escalated.states[water.id]?.kindLabel, "notified")
                try expect(persisted(escalated.effects).contains { $0.kind == "scheduledDND" && $0.reason == "soft" })
            },

            TestCase(name: "reducer 硬 DND：到点命中定时免打扰直接静默（missed(.scheduledDND)），不投递") {
                let noon = cal.date(on: day, minuteOfDay: 765) // 12:45
                let water = cp("w1", taskID: TaskIDs.water, minute: 765)
                var s = focusSettings()
                s.reminder.focusPolicy.dndWindows = [.lunchPreset(mode: .hard)]
                let ctx = makeContext(now: noon, settings: s, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(logWater: true)])
                let result = ReminderStateMachine.reduce(states: [water.id: .planned],
                                                         event: .checkpointReached(water), ctx: ctx)
                try expect(deliveries(result.effects).isEmpty, "硬 DND 期间不应投递任何提醒")
                try expectEqual(result.states[water.id], .missed(reason: .scheduledDND))
                try expect(persisted(result.effects).contains { $0.kind == "missed" && $0.reason == MissReason.scheduledDND.rawValue })
            },

            TestCase(name: "reducer 专注策略开启且预算允许：正常升级全屏（冒烟）") {
                let now = cal.date(on: day, minuteOfDay: 631)
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let s = focusSettings()
                let ctx = makeContext(now: now, settings: s, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(logWater: true)])
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dlv-w1", notifiedAt: water.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .escalationDelayElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                let requests = fullScreenRequests(result.effects)
                try expectEqual(requests.count, 1, "预算允许时应正常弹全屏")
                try expectEqual(requests.first?.taskID, TaskIDs.water)
                try expectEqual(result.states[water.id]?.kindLabel, "escalated")
            },

            // MARK: 引擎层

            TestCase(name: "引擎：focusSessionUntil 到点触发一次 onFocusSessionEnd，未到点不触发") {
                let now = cal.date(on: day, minuteOfDay: 630)
                let until = now.addingTimeInterval(1500) // 25 分钟后
                var settings = focusSettings()
                settings.reminder.focusSessionStartedAt = now
                settings.reminder.focusSessionUntil = until
                let (engine, clock, _, recorder) = MainActor.assumeIsolated {
                    () -> (ReminderEngine, EngineFakeClock, ReminderStateStore, EngineRecorder) in
                    let clock = EngineFakeClock(now: now)
                    let store = ReminderStateStore(day: day)
                    let engine = ReminderEngine(clock: clock, store: store, calendar: cal)
                    let recorder = EngineRecorder()
                    engine.contextBuilder = {
                        let quiet = QuietContext(now: clock.now, schedule: settings.schedule,
                                                 settings: settings, calendar: cal)
                        return ReduceContext(now: clock.now, schedule: settings.schedule, settings: settings,
                                             calendar: cal, drankMl: 0, quietContext: quiet,
                                             quietRules: [SilenceAllRule(), ScheduledDNDRule()],
                                             checkpoints: [], policies: [:],
                                             strictEscalationsToday: 0, consecutiveLongPressSkips: 0,
                                             interruptionReason: nil, copyProvider: nil)
                    }
                    engine.onFocusSessionEnd = {
                        recorder.focusEndCount += 1
                        settings.reminder.focusSessionUntil = nil
                        settings.reminder.focusSessionStartedAt = nil
                    }
                    return (engine, clock, store, recorder)
                }
                MainActor.assumeIsolated { engine.load(checkpoints: [], day: day) }
                pumpMain(0.15)
                try expectEqual(recorder.focusEndCount, 0, "未到点不应触发")

                MainActor.assumeIsolated { clock.advance(to: until.addingTimeInterval(-1)) }
                pumpMain(0.1)
                try expectEqual(recorder.focusEndCount, 0, "到点前 1 秒不应触发")

                MainActor.assumeIsolated { clock.advance(to: until) }
                let fired = waitOnMain(until: { recorder.focusEndCount == 1 })
                try expect(fired, "到点应触发专注结束回调")
                pumpMain(0.2)
                try expectEqual(recorder.focusEndCount, 1, "只应触发一次（清除 until 后不再重排）")
            },

            TestCase(name: "引擎：角标降级投递不排升级唤醒，到升级时刻也不弹全屏") {
                let now = cal.date(on: day, minuteOfDay: 630)
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                var settings = focusSettings()
                settings.reminder.escalationDelaySeconds = 60
                let (engine, clock, store, recorder) = MainActor.assumeIsolated {
                    () -> (ReminderEngine, EngineFakeClock, ReminderStateStore, EngineRecorder) in
                    let clock = EngineFakeClock(now: now)
                    let store = ReminderStateStore(day: day)
                    let engine = ReminderEngine(clock: clock, store: store, calendar: cal)
                    let recorder = EngineRecorder()
                    let policies: [TaskID: CheckpointPolicy] = [TaskIDs.water: strongPolicy(logWater: true)]
                    engine.contextBuilder = {
                        let quiet = QuietContext(now: clock.now, schedule: settings.schedule,
                                                 settings: settings, calendar: cal)
                        return ReduceContext(now: clock.now, schedule: settings.schedule, settings: settings,
                                             calendar: cal, drankMl: 0, quietContext: quiet,
                                             quietRules: [SilenceAllRule(), ScheduledDNDRule()],
                                             checkpoints: [water], policies: policies,
                                             strictEscalationsToday: 0, consecutiveLongPressSkips: 0,
                                             interruptionReason: nil, copyProvider: nil)
                    }
                    engine.onPresentFullScreen = { request in recorder.fullScreen.append(request) }
                    return (engine, clock, store, recorder)
                }
                MainActor.assumeIsolated {
                    store.replaceCheckpoints([water])
                    store.replaceStates([water.id: .notified(deliveryID: "badge-\(water.id)-1",
                                                            notifiedAt: water.at, snoozeCount: 0)])
                    engine.load(checkpoints: [water], day: day)
                }
                pumpMain(0.2)
                try expect(recorder.fullScreen.isEmpty)
                MainActor.assumeIsolated { clock.advance(to: now.addingTimeInterval(120)) }
                pumpMain(0.25)
                try expect(recorder.fullScreen.isEmpty, "角标降级投递不应被升级为全屏")
                try expectEqual(MainActor.assumeIsolated { store.state(of: water.id).kindLabel }, "notified")
            },
        ])
    }
}
