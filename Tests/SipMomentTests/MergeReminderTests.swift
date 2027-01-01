import Foundation
@testable import SipMomentKit

/// v2.12 融合提醒（合并窗口 / 单次最多合并 / 合并最小间隔）的端到端回归测试。
///
/// 覆盖三层：
/// 1. **设置层**：`ReminderSettings` 三个新字段的默认值、Codable 往返、`SettingsValidator` 三条新校验；
/// 2. **reducer 层**：`mergeCandidates` 的窗口 / 上限 / 去重 / 开关 / 同状态判定，
///    以及升级触发时「一个聚合 FullScreenRequest + 组内全部置 escalated」与「合并关闭保持单项」；
/// 3. **节流层**：`fullScreenPopupSpacingSeconds` / `fullScreenPopupSpacingRemaining` 的钳制与剩余计算，
///    以及引擎 `reconcileWakeups` 在合并最小间隔内顺延升级排期。
enum MergeReminderTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    // MARK: - 构造辅助

    private static func cp(_ id: String, taskID: TaskID, minute: Int, second: Int = 0) -> Checkpoint {
        Checkpoint(
            id: id,
            taskID: taskID,
            localDate: day,
            at: cal.date(on: day, minuteOfDay: minute).addingTimeInterval(TimeInterval(second)),
            kind: .regular,
            sequence: 0)
    }

    /// 强弹窗策略（允许升级、可合并）。
    private static func strongPolicy(priority: Int, logWater: Bool = false) -> CheckpointPolicy {
        CheckpointPolicy(allowsEscalation: false, mergePriority: priority,
                         mergeWindowSeconds: 90, requiresShortfallGate: false,
                         maxPerDay: nil, strongPopup: true,
                         fullScreenCopy: FullScreenCopy(headline: "提醒", detail: "d",
                                                        confirmButtonTitle: "已完成，继续工作",
                                                        shouldLogWater: logWater))
    }

    /// 普通策略（不升级、不合并）：用于验证「只有允许强弹窗的候选参与合并」。
    private static func plainPolicy(priority: Int = 10) -> CheckpointPolicy {
        CheckpointPolicy(allowsEscalation: false, mergePriority: priority,
                         mergeWindowSeconds: 90, requiresShortfallGate: false,
                         maxPerDay: nil, strongPopup: false, fullScreenCopy: nil)
    }

    private static func makeContext(now: Date,
                                    settings: AppSettings = .default,
                                    checkpoints: [Checkpoint],
                                    policies: [TaskID: CheckpointPolicy],
                                    lastFullScreenPopupAt: Date? = nil) -> ReduceContext {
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
            strictEscalationsToday: 0,
            consecutiveLongPressSkips: 0,
            interruptionReason: nil,
            copyProvider: nil,
            lastStrongPopupAt: nil,
            lastStrongPopupAtByTask: [:],
            lastFullScreenPopupAt: lastFullScreenPopupAt
        )
    }

    private static func fullScreenRequests(_ effects: [Effect]) -> [FullScreenRequest] {
        effects.compactMap { effect in
            if case .presentFullScreen(let r) = effect { return r }
            return nil
        }
    }

    private static func persistedKinds(_ effects: [Effect]) -> [String] {
        effects.compactMap { effect in
            if case .persist(let record) = effect { return record.kind }
            return nil
        }
    }

    private static func escalatedIDs(_ effects: [Effect]) -> [String] {
        effects.compactMap { effect in
            if case .persist(let record) = effect, record.kind == "escalated" {
                return record.checkpointID
            }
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

    private final class Recorder {
        var persisted: [EventRecord] = []
        var fullScreen: [FullScreenRequest] = []
    }

    /// 测试运行在主线程：驱动主 RunLoop 让 @MainActor Task 得以执行。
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

    /// 构建带 contextBuilder 的引擎（不预置状态，由调用方 `load`）。
    @MainActor
    private static func makeEngine(now: Date,
                                   checkpoints: [Checkpoint],
                                   policies: [TaskID: CheckpointPolicy],
                                   settings: AppSettings,
                                   lastFullScreenPopupAt: Date? = nil) -> (ReminderEngine, EngineFakeClock, ReminderStateStore, Recorder) {
        let clock = EngineFakeClock(now: now)
        let store = ReminderStateStore(day: day)
        let engine = ReminderEngine(clock: clock, store: store, calendar: cal)
        let recorder = Recorder()
        engine.contextBuilder = {
            let quiet = QuietContext(now: clock.now, schedule: settings.schedule,
                                     settings: settings, calendar: cal,
                                     taskID: checkpoints.first?.taskID ?? TaskIDs.water)
            return ReduceContext(
                now: clock.now,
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
                copyProvider: nil,
                lastStrongPopupAt: nil,
                lastStrongPopupAtByTask: [:],
                lastFullScreenPopupAt: lastFullScreenPopupAt
            )
        }
        engine.onPersist = { record in recorder.persisted.append(record) }
        engine.onPresentFullScreen = { request in recorder.fullScreen.append(request) }
        return (engine, clock, store, recorder)
    }

    static var suite: TestSuite {
        TestSuite(name: "MergeReminder", cases: [

            // MARK: 设置层

            TestCase(name: "合并设置默认值：90 分钟窗口 / 最多 3 条 / 最小间隔 30 分钟 / 开关开启") {
                let r = AppSettings.default.reminder
                try expect(r.mergeEnabled, "默认 mergeEnabled 应为 true")
                try expectEqual(r.mergeWindowMinutes, 90, "默认合并窗口应为 90 分钟")
                try expectEqual(r.mergeMaxItems, 3, "默认单次最多合并应为 3 条")
                try expectEqual(r.mergeMinIntervalMinutes, 30, "默认合并最小间隔应为 30 分钟")
            },

            TestCase(name: "合并字段 Codable 往返保留自定义值，旧 JSON 缺字段回落默认") {
                var s = AppSettings.default
                s.reminder.mergeEnabled = false
                s.reminder.mergeWindowMinutes = 45
                s.reminder.mergeMaxItems = 5
                s.reminder.mergeMinIntervalMinutes = 60
                let data = try JSONEncoder().encode(s)
                let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
                try expectEqual(decoded, s, "编码往返后应与原值相等")

                // 旧版 JSON 无三个新字段 → 回落默认（不报错、不重置整组设置）
                let legacy = """
                {"goal":{"dailyGoalMl":2000,"cupCapacityMl":1000,"markMl":850,"quickAddMl":[30,50,100]},\
                "reminder":{"style":"gentle","snoozeMinutes":15,"snoozeLimit":2,"mergeEnabled":true},\
                "quiet":{"idleThresholdMinutes":15,"meetingWhitelist":[]},\
                "general":{"showDockIcon":false,"launchAtLogin":false,"onboardingCompleted":false,"retentionDays":0},\
                "schedule":{"startMinute":510,"lunchStartMinute":720,"afternoonStartMinute":810,"endMinute":1080,"intervalMinutes":30},\
                "pause":{"pauseUntil":null,"lastScope":null}}
                """
                let legacyDecoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacy.utf8))
                try expectEqual(legacyDecoded.reminder.mergeWindowMinutes, 90, "旧 JSON 缺字段应回落 90")
                try expectEqual(legacyDecoded.reminder.mergeMaxItems, 3, "旧 JSON 缺字段应回落 3")
                try expectEqual(legacyDecoded.reminder.mergeMinIntervalMinutes, 30, "旧 JSON 缺字段应回落 30")
            },

            TestCase(name: "SettingsValidator 三条新校验：窗口 5–180 / 条数 1–10 / 间隔 10–120") {
                // 窗口越界
                var s = AppSettings.default
                s.reminder.mergeWindowMinutes = 4
                try expect(SettingsValidator.validate(s)[.mergeWindowMinutes] != nil, "4 分钟应报错（< 5）")
                s.reminder.mergeWindowMinutes = 181
                try expect(SettingsValidator.validate(s)[.mergeWindowMinutes] != nil, "181 分钟应报错（> 180）")

                // 条数越界
                var s2 = AppSettings.default
                s2.reminder.mergeMaxItems = 0
                try expect(SettingsValidator.validate(s2)[.mergeMaxItems] != nil, "0 条应报错（< 1）")
                s2.reminder.mergeMaxItems = 11
                try expect(SettingsValidator.validate(s2)[.mergeMaxItems] != nil, "11 条应报错（> 10）")

                // 最小间隔越界
                var s3 = AppSettings.default
                s3.reminder.mergeMinIntervalMinutes = 9
                try expect(SettingsValidator.validate(s3)[.mergeMinIntervalMinutes] != nil, "9 分钟应报错（< 10）")
                s3.reminder.mergeMinIntervalMinutes = 121
                try expect(SettingsValidator.validate(s3)[.mergeMinIntervalMinutes] != nil, "121 分钟应报错（> 120）")

                // 边界值合法
                var s4 = AppSettings.default
                s4.reminder.mergeWindowMinutes = 5
                s4.reminder.mergeMaxItems = 1
                s4.reminder.mergeMinIntervalMinutes = 10
                try expect(SettingsValidator.validate(s4).isEmpty, "边界值 5/1/10 应全部合法")
                var s5 = AppSettings.default
                s5.reminder.mergeWindowMinutes = 180
                s5.reminder.mergeMaxItems = 10
                s5.reminder.mergeMinIntervalMinutes = 120
                try expect(SettingsValidator.validate(s5).isEmpty, "边界值 180/10/120 应全部合法")
            },

            // MARK: reducer 层 —— mergeCandidates

            TestCase(name: "mergeCandidates：窗口内全部 notified 候选合并为一组（按优先级降序）") {
                let now = cal.date(on: day, minuteOfDay: 631)
                var settings = AppSettings.default
                settings.reminder.mergeWindowMinutes = 30
                settings.reminder.mergeMaxItems = 3
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)          // 10:30:00
                let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 630, second: 60) // 10:31:00
                let stand = cp("s1", taskID: TaskIDs.standUp, minute: 631, second: 30) // 10:31:30
                let ctx = makeContext(now: now, settings: settings,
                                      checkpoints: [water, eye, stand],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100),
                                                 TaskIDs.eyeRest: strongPolicy(priority: 40),
                                                 TaskIDs.standUp: strongPolicy(priority: 60)])
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0),
                    eye.id: .notified(deliveryID: "de", notifiedAt: eye.at, snoozeCount: 0),
                    stand.id: .notified(deliveryID: "ds", notifiedAt: stand.at, snoozeCount: 0)
                ]
                let group = try expectNotNil(ReminderStateMachine.mergeCandidates(triggerID: water.id, states: states, ctx: ctx))
                try expectEqual(group.items.map(\.id), ["w1", "s1", "e1"],
                                "应合并 3 项并按 mergePriority 降序（water 100 > standUp 60 > eyeRest 40）")
                try expectEqual(group.primary.id, "w1", "最高优先级为 primary")
                try expectEqual(group.secondary?.id, "s1", "次项为 standUp")
            },

            TestCase(name: "mergeCandidates：超出 mergeMaxItems 的窗口内候选不进组，但窗口外候选可补齐（不静默丢弃）") {
                let now = cal.date(on: day, minuteOfDay: 631)
                var settings = AppSettings.default
                settings.reminder.mergeWindowMinutes = 30
                settings.reminder.mergeMaxItems = 2
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 630, second: 30)
                let stand = cp("s1", taskID: TaskIDs.standUp, minute: 631, second: 30)
                let ctx = makeContext(now: now, settings: settings,
                                      checkpoints: [water, eye, stand],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100),
                                                 TaskIDs.eyeRest: strongPolicy(priority: 40),
                                                 TaskIDs.standUp: strongPolicy(priority: 60)])
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0),
                    eye.id: .notified(deliveryID: "de", notifiedAt: eye.at, snoozeCount: 0),
                    stand.id: .notified(deliveryID: "ds", notifiedAt: stand.at, snoozeCount: 0)
                ]
                let group = try expectNotNil(ReminderStateMachine.mergeCandidates(triggerID: water.id, states: states, ctx: ctx))
                // 窗口内 3 项 ≥ maxItems=2 → 取优先级前 2，溢出项 eye 不进组（窗口内已满，不丢弃也不超量）
                try expectEqual(group.items.count, 2, "maxItems=2 时组内最多 2 项")
                try expectEqual(group.items.map(\.id), ["w1", "s1"], "取优先级前 2（water 100 > standUp 60）")
            },

            TestCase(name: "mergeCandidates：mergeEnabled=false 时只返回触发项本身（保持单项升级）") {
                let now = cal.date(on: day, minuteOfDay: 631)
                var settings = AppSettings.default
                settings.reminder.mergeEnabled = false
                settings.reminder.mergeWindowMinutes = 30
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 630, second: 30)
                let ctx = makeContext(now: now, settings: settings,
                                      checkpoints: [water, eye],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100),
                                                 TaskIDs.eyeRest: strongPolicy(priority: 40)])
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0),
                    eye.id: .notified(deliveryID: "de", notifiedAt: eye.at, snoozeCount: 0)
                ]
                let group = try expectNotNil(ReminderStateMachine.mergeCandidates(triggerID: water.id, states: states, ctx: ctx))
                try expectEqual(group.items.map(\.id), ["w1"], "合并关闭时只升级触发项")
                try expectNil(group.secondary)
            },

            TestCase(name: "mergeCandidates：非强弹窗候选不参与合并；窗口外候选仅在不足 maxItems 时补齐") {
                let now = cal.date(on: day, minuteOfDay: 631)
                var settings = AppSettings.default
                settings.reminder.mergeWindowMinutes = 5   // 300 秒窗口
                settings.reminder.mergeMaxItems = 3
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)          // 触发项
                let near = cp("n1", taskID: TaskIDs.eyeRest, minute: 630, second: 30)  // +30s 窗口内
                let far = cp("f1", taskID: TaskIDs.standUp, minute: 636)          // +6 分钟 窗口外
                let plain = cp("p1", taskID: TaskIDs.stretch, minute: 630, second: 10) // 窗口内但不升级
                let ctx = makeContext(now: now, settings: settings,
                                      checkpoints: [water, near, far, plain],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100),
                                                 TaskIDs.eyeRest: strongPolicy(priority: 40),
                                                 TaskIDs.standUp: strongPolicy(priority: 60),
                                                 TaskIDs.stretch: plainPolicy(priority: 10)])
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0),
                    near.id: .notified(deliveryID: "dn", notifiedAt: near.at, snoozeCount: 0),
                    far.id: .notified(deliveryID: "df", notifiedAt: far.at, snoozeCount: 0),
                    plain.id: .notified(deliveryID: "dp", notifiedAt: plain.at, snoozeCount: 0)
                ]
                let group = try expectNotNil(ReminderStateMachine.mergeCandidates(triggerID: water.id, states: states, ctx: ctx))
                // 窗口内只有 w1/n1（plain 非强弹窗不参与），maxItems=3 不足 → 从窗口外补齐 far（优先级 60 > plain 不参与）
                try expectEqual(group.items.map(\.id), ["w1", "n1", "f1"],
                                "窗口内不足 maxItems 时应从窗口外按优先级补齐（far 60 优先于非强弹窗 plain）")
                try expect(!group.items.contains(where: { $0.id == "p1" }),
                            "非强弹窗候选（plain）任何情况下都不参与合并")
            },

            TestCase(name: "mergeCandidates：窗口内候选已满 maxItems 时窗口外候选不参与（不超量合并）") {
                let now = cal.date(on: day, minuteOfDay: 631)
                var settings = AppSettings.default
                settings.reminder.mergeWindowMinutes = 5
                settings.reminder.mergeMaxItems = 2
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let near = cp("n1", taskID: TaskIDs.eyeRest, minute: 630, second: 30)
                let far = cp("f1", taskID: TaskIDs.standUp, minute: 636) // 窗口外，优先级更高
                let ctx = makeContext(now: now, settings: settings,
                                      checkpoints: [water, near, far],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100),
                                                 TaskIDs.eyeRest: strongPolicy(priority: 40),
                                                 TaskIDs.standUp: strongPolicy(priority: 60)])
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0),
                    near.id: .notified(deliveryID: "dn", notifiedAt: near.at, snoozeCount: 0),
                    far.id: .notified(deliveryID: "df", notifiedAt: far.at, snoozeCount: 0)
                ]
                let group = try expectNotNil(ReminderStateMachine.mergeCandidates(triggerID: water.id, states: states, ctx: ctx))
                try expectEqual(group.items.map(\.id), ["w1", "n1"],
                                "窗口内已满 maxItems=2，窗口外 far 不参与（不超量合并）")
            },

            TestCase(name: "mergeCandidates：不同状态（planned）候选不参与合并") {
                let now = cal.date(on: day, minuteOfDay: 631)
                var settings = AppSettings.default
                settings.reminder.mergeWindowMinutes = 30
                settings.reminder.mergeMaxItems = 3
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let plannedEye = cp("e1", taskID: TaskIDs.eyeRest, minute: 630, second: 30)
                let ctx = makeContext(now: now, settings: settings,
                                      checkpoints: [water, plannedEye],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100),
                                                 TaskIDs.eyeRest: strongPolicy(priority: 40)])
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0),
                    plannedEye.id: .planned
                ]
                let group = try expectNotNil(ReminderStateMachine.mergeCandidates(triggerID: water.id, states: states, ctx: ctx))
                try expectEqual(group.items.map(\.id), ["w1"], "planned 候选不参与合并")
            },

            TestCase(name: "mergeCandidates：触发项非 notified（如已 escalated）返回 nil") {
                let now = cal.date(on: day, minuteOfDay: 631)
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let ctx = makeContext(now: now, checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100)])
                let states: [String: ReminderState] = [
                    water.id: .escalated(windowID: "w", shownAt: now, unlockableAt: now)
                ]
                try expectNil(ReminderStateMachine.mergeCandidates(triggerID: water.id, states: states, ctx: ctx),
                              "触发项已升级时不应再产生合并组")
            },

            // MARK: reducer 层 —— 升级触发聚合

            TestCase(name: "升级触发：窗口内多条 notified 合并为一个聚合 FullScreenRequest，组内全部置 escalated") {
                let now = cal.date(on: day, minuteOfDay: 631)
                var settings = AppSettings.default
                settings.reminder.mergeWindowMinutes = 30
                settings.reminder.mergeMaxItems = 3
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 630, second: 30)
                let stand = cp("s1", taskID: TaskIDs.standUp, minute: 631, second: 30)
                let ctx = makeContext(now: now, settings: settings,
                                      checkpoints: [water, eye, stand],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100, logWater: true),
                                                 TaskIDs.eyeRest: strongPolicy(priority: 40),
                                                 TaskIDs.standUp: strongPolicy(priority: 60)])
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0),
                    eye.id: .notified(deliveryID: "de", notifiedAt: eye.at, snoozeCount: 0),
                    stand.id: .notified(deliveryID: "ds", notifiedAt: stand.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .escalationDelayElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                let reqs = fullScreenRequests(result.effects)
                try expectEqual(reqs.count, 1, "应只产生一个聚合全屏请求")
                let req = try expectNotNil(reqs.first)
                try expect(req.isMerged, "聚合请求 isMerged 应为 true")
                try expectEqual(req.mergedItems.count, 3, "聚合列表应含 3 项")
                try expectEqual(req.mergedItems.map(\.checkpointID), ["w1", "s1", "e1"],
                                "聚合列表按 mergePriority 降序")
                try expectEqual(req.mergedSummaryText, "3 项待办", "摘要应为「3 项待办」")
                try expectEqual(req.mergedConfirmTitle, "全部完成", "主按钮文案应为「全部完成」")
                try expectEqual(req.taskID, TaskIDs.water, "主任务为最高优先级的 water")

                // 组内全部置 escalated，且各自登记事件
                try expectEqual(result.states[water.id]?.kindLabel, "escalated")
                try expectEqual(result.states[eye.id]?.kindLabel, "escalated")
                try expectEqual(result.states[stand.id]?.kindLabel, "escalated")
                try expectEqual(escalatedIDs(result.effects), ["w1", "s1", "e1"],
                                "组内 3 个检查点各自登记 escalated 事件")
                let hasRefresh = result.effects.contains { effect in
                    if case .refreshProgress = effect { return true }
                    return false
                }
                try expect(hasRefresh, "应刷新进度")
            },

            TestCase(name: "升级触发：mergeEnabled=false 时保持单项升级（无聚合列表）") {
                let now = cal.date(on: day, minuteOfDay: 631)
                var settings = AppSettings.default
                settings.reminder.mergeEnabled = false
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 630, second: 30)
                let ctx = makeContext(now: now, settings: settings,
                                      checkpoints: [water, eye],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100, logWater: true),
                                                 TaskIDs.eyeRest: strongPolicy(priority: 40)])
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0),
                    eye.id: .notified(deliveryID: "de", notifiedAt: eye.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .escalationDelayElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                let reqs = fullScreenRequests(result.effects)
                try expectEqual(reqs.count, 1)
                let req = try expectNotNil(reqs.first)
                try expect(!req.isMerged, "合并关闭时不应产生聚合列表")
                try expectEqual(result.states[water.id]?.kindLabel, "escalated")
                try expectEqual(result.states[eye.id]?.kindLabel, "notified", "其他提醒保持 notified，由响应窗口兜底")
            },

            TestCase(name: "聚合列表「全部完成」：userLogged 逐个终结组内 escalated 检查点") {
                let now = cal.date(on: day, minuteOfDay: 631)
                var settings = AppSettings.default
                settings.reminder.mergeWindowMinutes = 30
                settings.reminder.mergeMaxItems = 3
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 630, second: 30)
                let ctx = makeContext(now: now, settings: settings,
                                      checkpoints: [water, eye],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100, logWater: true),
                                                 TaskIDs.eyeRest: strongPolicy(priority: 40)])
                var states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0),
                    eye.id: .notified(deliveryID: "de", notifiedAt: eye.at, snoozeCount: 0)
                ]
                // 先升级成聚合全屏
                let escalated = ReminderStateMachine.reduce(states: states,
                                                            event: .escalationDelayElapsed(checkpointID: water.id),
                                                            ctx: ctx)
                states = escalated.states
                // 再逐个「全部完成」：每个检查点独立 userLogged（amountMl=0）
                for (i, id) in ["w1", "e1"].enumerated() {
                    let r = ReminderStateMachine.reduce(
                        states: states,
                        event: .userLogged(entryID: "wellness-complete-\(id)", amountMl: 0, checkpointID: id),
                        ctx: ctx)
                    states = r.states
                    if i == 0 {
                        try expectEqual(states["w1"]?.kindLabel, "completed", "第一个应完成")
                        try expectEqual(states["e1"]?.kindLabel, "escalated", "第二个仍在展示")
                    }
                }
                try expectEqual(states["w1"]?.kindLabel, "completed")
                try expectEqual(states["e1"]?.kindLabel, "completed", "第二个完成后也应终结")
            },

            // MARK: 节流层

            TestCase(name: "fullScreenPopupSpacingSeconds：钳制到 10–120 分钟") {
                var s = AppSettings.default
                s.reminder.mergeMinIntervalMinutes = 30
                try expectEqual(ReminderStateMachine.fullScreenPopupSpacingSeconds(s), 1800, "30 分钟 = 1800 秒")
                s.reminder.mergeMinIntervalMinutes = 5
                try expectEqual(ReminderStateMachine.fullScreenPopupSpacingSeconds(s), 600, "5 分钟钳制为 10 分钟 = 600 秒")
                s.reminder.mergeMinIntervalMinutes = 300
                try expectEqual(ReminderStateMachine.fullScreenPopupSpacingSeconds(s), 7200, "300 分钟钳制为 120 分钟 = 7200 秒")
            },

            TestCase(name: "fullScreenPopupSpacingRemaining：从未合并 / 间隔内剩余 / 已过间隔返回 nil") {
                let now = cal.date(on: day, minuteOfDay: 631)
                var settings = AppSettings.default
                settings.reminder.mergeMinIntervalMinutes = 30
                let ctx = makeContext(now: now, settings: settings, checkpoints: [], policies: [:])

                try expectNil(ReminderStateMachine.fullScreenPopupSpacingRemaining(lastFullScreenPopupAt: nil, ctx: ctx),
                              "从未合并过应返回 nil（不节流）")
                let recent = now.addingTimeInterval(-600) // 10 分钟前合并过
                let remaining = try expectNotNil(ReminderStateMachine.fullScreenPopupSpacingRemaining(lastFullScreenPopupAt: recent, ctx: ctx))
                try expect(abs(remaining - 1200) < 0.001, "30 分钟间隔内已过 10 分钟，剩余应约 1200 秒")
                let old = now.addingTimeInterval(-1900) // 31 分 40 秒前
                try expectNil(ReminderStateMachine.fullScreenPopupSpacingRemaining(lastFullScreenPopupAt: old, ctx: ctx),
                              "已过间隔应返回 nil")
            },

            // MARK: 引擎层 —— reconcileWakeups 顺延

            TestCase(name: "引擎排期：合并最小间隔内不弹聚合全屏，升级唤醒顺延到间隔结束") {
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                var settings = AppSettings.default
                settings.reminder.strongPopupMinIntervalMinutes = 20
                settings.reminder.escalationDelaySeconds = 60
                settings.reminder.mergeMinIntervalMinutes = 15
                let now = cal.date(on: day, minuteOfDay: 631) // 10:31
                let policies: [TaskID: CheckpointPolicy] = [TaskIDs.water: strongPolicy(priority: 100, logWater: true)]
                // 10 分钟前刚做过聚合展示 → 15 分钟合并最小间隔还剩 300 秒
                let lastMerged = now.addingTimeInterval(-600)
                let (engine, clock, store, recorder) = MainActor.assumeIsolated {
                    makeEngine(now: now, checkpoints: [water], policies: policies,
                               settings: settings, lastFullScreenPopupAt: lastMerged)
                }
                MainActor.assumeIsolated {
                    store.replaceCheckpoints([water])
                    store.replaceStates([water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0)])
                    engine.load(checkpoints: [water], day: day)
                }
                pumpMain(0.2)
                // 升级时刻 = notifiedAt(10:30) + 60s + 剩余 300s = 10:36:00，
                // 仍在响应窗口（10:40 前）内 → 应排期升级唤醒而非直接 missed
                let expected = water.at.addingTimeInterval(360)
                try expect(recorder.fullScreen.isEmpty, "合并间隔内不应弹全屏")
                try expectEqual(MainActor.assumeIsolated { store.state(of: water.id).kindLabel }, "notified",
                                "合并间隔内状态应保持 notified（顺延而非取消）")
                // 快进到顺延后的升级时刻，唤醒应已排期并触发全屏
                MainActor.assumeIsolated { clock.advance(to: expected) }
                let fired = waitOnMain(until: { !recorder.fullScreen.isEmpty })
                try expect(fired, "到达顺延后的升级时刻应弹全屏")
                pumpMain(0.2)
                try expectEqual(recorder.fullScreen.count, 1, "只弹一次全屏")
                try expectEqual(recorder.fullScreen.first?.taskID, TaskIDs.water, "弹的是 water 提醒")
                try expectEqual(MainActor.assumeIsolated { store.state(of: water.id).kindLabel }, "escalated",
                                "升级后状态应为 escalated")
            },

            TestCase(name: "引擎排期：合并节流期内升级唤醒到点 → 不弹全屏、保持 notified，节流结束后重排再弹") {
                // 场景：升级唤醒在节流期内被 reducer 合并节流检查拦下（保持 notified），
                // 引擎应重置升级尝试标记并重排到节流结束时刻，到点后再弹。
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                var settings = AppSettings.default
                settings.reminder.strongPopupMinIntervalMinutes = 20
                settings.reminder.escalationDelaySeconds = 60
                settings.reminder.mergeMinIntervalMinutes = 15
                let now = cal.date(on: day, minuteOfDay: 631) // 10:31
                let policies: [TaskID: CheckpointPolicy] = [TaskIDs.water: strongPolicy(priority: 100, logWater: true)]
                // 14 分钟前刚做过聚合展示 → 15 分钟合并最小间隔还剩 60 秒
                // 升级时刻 = notifiedAt(10:30) + 60s = 10:31:00，节流剩余 60s > 0 → 到点被拦下
                let lastMerged = now.addingTimeInterval(-840)
                let (engine, clock, store, recorder) = MainActor.assumeIsolated {
                    makeEngine(now: now, checkpoints: [water], policies: policies,
                               settings: settings, lastFullScreenPopupAt: lastMerged)
                }
                MainActor.assumeIsolated {
                    store.replaceCheckpoints([water])
                    store.replaceStates([water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0)])
                    engine.load(checkpoints: [water], day: day)
                }
                pumpMain(0.2)
                // 升级时刻 10:31:00 已到（now=10:31:00），但合并节流剩余 60s → 不应弹全屏
                try expect(recorder.fullScreen.isEmpty, "合并节流期内不应弹全屏")
                try expectEqual(MainActor.assumeIsolated { store.state(of: water.id).kindLabel }, "notified",
                                "节流期内状态应保持 notified")
                // 节流剩余 60s → 重排升级唤醒到 10:32:00（节流结束）
                let throttleEnd = now.addingTimeInterval(60)
                MainActor.assumeIsolated { clock.advance(to: throttleEnd) }
                let fired = waitOnMain(until: { !recorder.fullScreen.isEmpty })
                try expect(fired, "节流结束后的重排时刻应弹全屏")
                pumpMain(0.2)
                try expectEqual(recorder.fullScreen.count, 1, "只弹一次全屏")
                try expectEqual(recorder.fullScreen.first?.taskID, TaskIDs.water)
                try expectEqual(MainActor.assumeIsolated { store.state(of: water.id).kindLabel }, "escalated",
                                "升级后状态应为 escalated")
            },
        ])
    }
}