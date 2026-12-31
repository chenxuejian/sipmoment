import Foundation
@testable import SipMomentKit

/// 强弹窗公平轮转 / 按任务最小间隔 / 已升级互斥 / 每日上限不循环的回归测试。
///
/// 背景（用户症状）：全屏强弹窗里只出现喝水提醒，护眼 / 起身 / 提肛从不弹出；
/// 同时事件表被 `strictDailyCap` 垃圾事件撑到千万级。根因都在调度层：
/// 1) 最小间隔是全局唯一时间戳，被每 30 分钟的喝水长期占满；
/// 2) 多条同时到期没有公平仲裁，先到先抢；
/// 3) 已有全屏展示时第二条仍会替换当前窗口；
/// 4) 达每日上限后引擎反复重排已过期的升级期限 → 事件风暴。
enum StrongPopupFairnessTests {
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
                                    lastStrongPopupAtByTask: [TaskID: Date] = [:]) -> ReduceContext {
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
            lastStrongPopupAtByTask: lastStrongPopupAtByTask
        )
    }

    private static func fullScreenRequests(_ effects: [Effect]) -> [FullScreenRequest] {
        effects.compactMap { effect in
            if case .presentFullScreen(let r) = effect { return r }
            return nil
        }
    }

    private static func escalatedTaskIDs(_ effects: [Effect]) -> [TaskID] {
        effects.compactMap { effect in
            if case .noteStrictEscalation(let taskID) = effect { return taskID }
            return nil
        }
    }

    private static func scheduledWakeups(_ effects: [Effect]) -> [(at: Date, key: String)] {
        effects.compactMap { effect in
            if case .scheduleWakeup(let at, let key) = effect { return (at, key) }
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
        var strictEscalationTasks: [TaskID] = []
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

    @MainActor
    private static func makeEngine(now: Date,
                                   cp: Checkpoint,
                                   state: ReminderState,
                                   strictEscalationsToday: Int,
                                   settings: AppSettings) -> (ReminderEngine, EngineFakeClock, ReminderStateStore, Recorder) {
        let clock = EngineFakeClock(now: now)
        let store = ReminderStateStore(day: day)
        store.replaceCheckpoints([cp])
        store.replaceStates([cp.id: state])
        let engine = ReminderEngine(clock: clock, store: store, calendar: cal)
        let recorder = Recorder()
        let policy = strongPolicy()
        engine.contextBuilder = {
            let quiet = QuietContext(now: clock.now, schedule: settings.schedule,
                                     settings: settings, calendar: cal, taskID: cp.taskID)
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
                checkpoints: [cp],
                policies: [cp.taskID: policy],
                strictEscalationsToday: strictEscalationsToday,
                consecutiveLongPressSkips: 0,
                interruptionReason: nil,
                copyProvider: nil,
                lastStrongPopupAt: nil,
                lastStrongPopupAtByTask: [:]
            )
        }
        engine.onPersist = { record in recorder.persisted.append(record) }
        engine.onPresentFullScreen = { request in recorder.fullScreen.append(request) }
        engine.onStrictEscalation = { taskID in recorder.strictEscalationTasks.append(taskID) }
        return (engine, clock, store, recorder)
    }

    static var suite: TestSuite {
        TestSuite(name: "StrongPopupFairness", cases: [

            TestCase(name: "按任务独立最小间隔：喝水刚弹过不再弹，其他任务不受限") {
                let now = cal.date(on: day, minuteOfDay: 631)
                let water = cp(taskID: TaskIDs.water)
                let eye = cp(taskID: TaskIDs.eyeRest)
                let policies: [TaskID: CheckpointPolicy] = [
                    TaskIDs.water: strongPolicy(priority: 100),
                    TaskIDs.eyeRest: strongPolicy(priority: 40)
                ]
                // 喝水 10 分钟前刚弹过（仍在 30 分钟最小间隔内），护眼从未弹过
                let ctx = makeContext(now: now, checkpoints: [water, eye], policies: policies,
                                      lastStrongPopupAtByTask: [TaskIDs.water: now.addingTimeInterval(-600)])
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "d-water", notifiedAt: water.at, snoozeCount: 0),
                    eye.id: .notified(deliveryID: "d-eye", notifiedAt: eye.at, snoozeCount: 0)
                ]

                // 触发喝水升级：它在自己的最小间隔内 → 不弹，且不能挡住其他任务
                let rWater = ReminderStateMachine.reduce(states: states,
                                                         event: .escalationDelayElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                try expect(fullScreenRequests(rWater.effects).isEmpty, "喝水仍在最小间隔内不应再弹全屏")
                try expectEqual(rWater.states[water.id], states[water.id], "应保持 notified")

                // 触发护眼升级：从未弹过，不受喝水限流影响 → 正常弹全屏
                let rEye = ReminderStateMachine.reduce(states: states,
                                                       event: .escalationDelayElapsed(checkpointID: eye.id),
                                                       ctx: ctx)
                let reqs = fullScreenRequests(rEye.effects)
                try expectEqual(reqs.count, 1)
                try expectEqual(reqs[0].taskID, TaskIDs.eyeRest)
                try expectEqual(escalatedTaskIDs(rEye.effects), [TaskIDs.eyeRest])
            },

            TestCase(name: "公平仲裁：多条同时到期时最久未弹的任务优先，而不是触发者先抢") {
                let now = cal.date(on: day, minuteOfDay: 631)
                let water = cp(taskID: TaskIDs.water)
                let pelvic = cp(taskID: TaskIDs.pelvicFloor)
                let eye = cp(taskID: TaskIDs.eyeRest)
                let policies: [TaskID: CheckpointPolicy] = [
                    TaskIDs.water: strongPolicy(priority: 100),
                    TaskIDs.pelvicFloor: strongPolicy(priority: 30),
                    TaskIDs.eyeRest: strongPolicy(priority: 40)
                ]
                // 喝水刚弹过（限流中）；提肛 50000 秒前弹过；护眼最久（100000 秒前）
                let ctx = makeContext(
                    now: now, checkpoints: [water, pelvic, eye], policies: policies,
                    lastStrongPopupAtByTask: [
                        TaskIDs.water: now.addingTimeInterval(-300),
                        TaskIDs.pelvicFloor: now.addingTimeInterval(-50_000),
                        TaskIDs.eyeRest: now.addingTimeInterval(-100_000)
                    ]
                )
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "d-water", notifiedAt: water.at, snoozeCount: 0),
                    pelvic.id: .notified(deliveryID: "d-pelvic", notifiedAt: pelvic.at, snoozeCount: 0),
                    eye.id: .notified(deliveryID: "d-eye", notifiedAt: eye.at, snoozeCount: 0)
                ]

                // 触发者提肛并不是最久未弹的（护眼更久）→ 本轮让位，保持 notified
                let rTrigger = ReminderStateMachine.reduce(states: states,
                                                           event: .escalationDelayElapsed(checkpointID: pelvic.id),
                                                           ctx: ctx)
                try expect(fullScreenRequests(rTrigger.effects).isEmpty, "应让位给最久未弹的护眼")
                try expectEqual(rTrigger.states[pelvic.id], states[pelvic.id])

                // 护眼自己到期时，它是最久未弹者 → 胜出并弹全屏
                let rEye = ReminderStateMachine.reduce(states: states,
                                                       event: .escalationDelayElapsed(checkpointID: eye.id),
                                                       ctx: ctx)
                let reqs = fullScreenRequests(rEye.effects)
                try expectEqual(reqs.count, 1)
                try expectEqual(reqs[0].taskID, TaskIDs.eyeRest)
                try expectEqual(escalatedTaskIDs(rEye.effects), [TaskIDs.eyeRest])
            },

            TestCase(name: "已升级互斥：已有全屏展示时第二条提醒不抢占") {
                let now = cal.date(on: day, minuteOfDay: 631)
                let water = cp(taskID: TaskIDs.water)
                let pelvic = cp(taskID: TaskIDs.pelvicFloor)
                let policies: [TaskID: CheckpointPolicy] = [
                    TaskIDs.water: strongPolicy(priority: 100),
                    TaskIDs.pelvicFloor: strongPolicy(priority: 30)
                ]
                let ctx = makeContext(
                    now: now, checkpoints: [water, pelvic], policies: policies,
                    lastStrongPopupAtByTask: [
                        TaskIDs.water: now.addingTimeInterval(-5),
                        TaskIDs.pelvicFloor: now.addingTimeInterval(-100_000)
                    ]
                )
                let states: [String: ReminderState] = [
                    water.id: .escalated(windowID: "win-water", shownAt: now.addingTimeInterval(-5),
                                         unlockableAt: now.addingTimeInterval(5)),
                    pelvic.id: .notified(deliveryID: "d-pelvic", notifiedAt: pelvic.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .escalationDelayElapsed(checkpointID: pelvic.id),
                                                         ctx: ctx)
                try expect(result.effects.isEmpty, "不应替换正在展示的全屏，也不应产生副作用")
                try expectEqual(result.states, states)
            },

            TestCase(name: "升级排期顺延：任务仍在最小间隔内时推迟到间隔结束，超出响应窗口则不排") {
                var settings = AppSettings.default
                settings.reminder.strongPopupMinIntervalMinutes = 30
                settings.reminder.escalationDelaySeconds = 60
                let water = cp(taskID: TaskIDs.water)
                let now = water.at
                let policies: [TaskID: CheckpointPolicy] = [TaskIDs.water: strongPolicy(priority: 100)]

                // 21 分 40 秒前弹过 → 还剩 500 秒最小间隔 → 升级时刻 = now + 60 + 500 = now + 560（仍在 10 分钟响应窗口内）
                let ctx1 = makeContext(now: now, settings: settings, checkpoints: [water], policies: policies,
                                       lastStrongPopupAtByTask: [TaskIDs.water: now.addingTimeInterval(-1300)])
                let r1 = ReminderStateMachine.reduce(states: [:], event: .checkpointReached(water), ctx: ctx1)
                let esc1 = scheduledWakeups(r1.effects).first { $0.key == WakeupKey.escalate(water.id) }
                let wake1 = try expectNotNil(esc1, "间隔内应顺延排期而不是不排")
                try expect(abs(wake1.at.timeIntervalSince(now.addingTimeInterval(560))) < 0.001,
                           "升级时刻应为 now + 60 + 剩余间隔 500")

                // 1 分钟前刚弹过 → 顺延后 1800 秒 > 响应窗口 600 秒 → 本轮不排升级
                let ctx2 = makeContext(now: now, settings: settings, checkpoints: [water], policies: policies,
                                       lastStrongPopupAtByTask: [TaskIDs.water: now.addingTimeInterval(-60)])
                let r2 = ReminderStateMachine.reduce(states: [:], event: .checkpointReached(water), ctx: ctx2)
                let esc2 = scheduledWakeups(r2.effects).first { $0.key == WakeupKey.escalate(water.id) }
                try expectNil(esc2, "顺延超出响应窗口时不应排升级唤醒")
                try expectEqual(r2.states[water.id]?.kindLabel, "notified")
            },

            TestCase(name: "达每日上限后升级只记一次 strictDailyCap，不反复重排（事件风暴回归）") {
                let water = cp(taskID: TaskIDs.water)
                let settings = AppSettings.default
                let cap = settings.reminder.strictDailyCap
                let now = water.at.addingTimeInterval(61) // 升级延迟 60 秒已到
                let (engine, _, store, recorder) = MainActor.assumeIsolated {
                    makeEngine(now: now, cp: water,
                               state: .notified(deliveryID: "d1", notifiedAt: water.at, snoozeCount: 0),
                               strictEscalationsToday: cap, settings: settings)
                }
                MainActor.assumeIsolated { engine.load(checkpoints: [water], day: day) }
                try expect(waitOnMain(until: { recorder.persisted.contains { $0.kind == "strictDailyCap" } }),
                           "应触发一次 strictDailyCap 记录")
                pumpMain(0.2)
                try expectEqual(recorder.persisted.filter { $0.kind == "strictDailyCap" }.count, 1,
                                "同一次通知最多记录一次每日上限")
                try expect(recorder.fullScreen.isEmpty, "达上限不应弹全屏")
                try expectEqual(MainActor.assumeIsolated { store.state(of: water.id).kindLabel }, "notified")

                // 再次对账排期也不应重排已尝试过的升级
                MainActor.assumeIsolated { engine.reconcileWakeups() }
                pumpMain(0.2)
                try expectEqual(recorder.persisted.filter { $0.kind == "strictDailyCap" }.count, 1,
                                "对账排期后不应再次写入 strictDailyCap")
            },

            TestCase(name: "升级成功后同一次通知只弹一次全屏，且上报来源任务") {
                let water = cp(taskID: TaskIDs.water)
                let settings = AppSettings.default
                let now = water.at.addingTimeInterval(61)
                let (engine, _, store, recorder) = MainActor.assumeIsolated {
                    makeEngine(now: now, cp: water,
                               state: .notified(deliveryID: "d1", notifiedAt: water.at, snoozeCount: 0),
                               strictEscalationsToday: 0, settings: settings)
                }
                MainActor.assumeIsolated { engine.load(checkpoints: [water], day: day) }
                try expect(waitOnMain(until: { !recorder.fullScreen.isEmpty }), "应弹一次全屏")
                pumpMain(0.2)
                try expectEqual(recorder.fullScreen.count, 1, "同一次通知不应重复弹全屏")
                try expectEqual(recorder.fullScreen[0].taskID, TaskIDs.water)
                try expectEqual(recorder.strictEscalationTasks, [TaskIDs.water])
                try expectEqual(recorder.persisted.filter { $0.kind == "escalated" }.count, 1)
                try expectEqual(MainActor.assumeIsolated { store.state(of: water.id).kindLabel }, "escalated")
            },
        ])
    }
}
