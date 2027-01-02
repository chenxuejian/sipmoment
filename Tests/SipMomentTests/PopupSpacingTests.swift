import Foundation
@testable import SipMomentKit

/// v3.3 全局弹窗档期回归测试：任意两次全屏强弹窗（单项或合并）之间至少间隔
/// `mergeMinIntervalMinutes`（默认 30 分钟）。
///
/// 覆盖四层：
/// 1. **reducer 保活**：档期内等待下一个档期的强弹窗候选，响应窗口到期不判 missed；
/// 2. **reducer 边界**：非强弹窗候选 / 档期已过仍走正常 missed 路径（保活不滥用）；
/// 3. **引擎排期**：单项弹窗也占用全局档期（v3.3 前 Only 合并弹窗占档），30 分钟内
///    另一任务的升级被顺延到档期结束；等待档期的候选跨响应窗口保活后在档期结束
///    与已通知候选合并展示（不静默丢弃）；
/// 4. **不永久滞留**：档期结束仍未升级（如被每日上限拦下）→ 保活窗口到期后判 missed。
enum PopupSpacingTests {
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

    /// 普通策略（不升级、不合并）。
    private static func plainPolicy(priority: Int = 10) -> CheckpointPolicy {
        CheckpointPolicy(allowsEscalation: false, mergePriority: priority,
                         mergeWindowSeconds: 90, requiresShortfallGate: false,
                         maxPerDay: nil, strongPopup: false, fullScreenCopy: nil)
    }

    /// 档期时间戳容器：引擎测试用 onPresentFullScreen 回调模拟协调器
    /// 「任何全屏弹窗都记录档期时刻」（v3.3 全局弹窗档期）。
    private final class SlotBox {
        var value: Date?
    }

    private static func makeContext(now: Date,
                                    settings: AppSettings = .default,
                                    checkpoints: [Checkpoint],
                                    policies: [TaskID: CheckpointPolicy],
                                    strictEscalationsToday: Int = 0,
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
            strictEscalationsToday: strictEscalationsToday,
            consecutiveLongPressSkips: 0,
            interruptionReason: nil,
            copyProvider: nil,
            lastStrongPopupAt: nil,
            lastStrongPopupAtByTask: [:],
            lastFullScreenPopupAt: lastFullScreenPopupAt
        )
    }

    /// 线程安全的假时钟（与 MergeReminderTests 相同实现）。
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

        func missedIDs(reason: String) -> [String] {
            persisted.filter { $0.kind == "missed" && $0.reason == reason }.compactMap { $0.checkpointID }
        }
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

    /// 构建带 contextBuilder 的引擎；`slot` 非空时，每次全屏弹窗都会更新档期时间戳
    /// （模拟协调器的全局弹窗档期记录），contextBuilder 每次读取最新值。
    @MainActor
    private static func makeEngine(now: Date,
                                   checkpoints: [Checkpoint],
                                   policies: [TaskID: CheckpointPolicy],
                                   settings: AppSettings,
                                   strictEscalationsToday: Int = 0,
                                   lastFullScreenPopupAt: Date? = nil,
                                   slot: SlotBox? = nil) -> (ReminderEngine, EngineFakeClock, ReminderStateStore, Recorder) {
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
                strictEscalationsToday: strictEscalationsToday,
                consecutiveLongPressSkips: 0,
                interruptionReason: nil,
                copyProvider: nil,
                lastStrongPopupAt: nil,
                lastStrongPopupAtByTask: [:],
                lastFullScreenPopupAt: slot?.value ?? lastFullScreenPopupAt
            )
        }
        engine.onPersist = { record in recorder.persisted.append(record) }
        engine.onPresentFullScreen = { request in
            recorder.fullScreen.append(request)
            // 模拟协调器：v3.3 起任何全屏弹窗（单项或合并）都占用全局档期
            slot?.value = clock.now
        }
        return (engine, clock, store, recorder)
    }

    private static func spacingSettings(spacingMinutes: Int = 30, delaySeconds: Int = 60) -> AppSettings {
        var settings = AppSettings.default
        settings.reminder.escalationDelaySeconds = delaySeconds
        settings.reminder.mergeMinIntervalMinutes = spacingMinutes
        settings.reminder.strongPopupMinIntervalMinutes = 20
        return settings
    }

    // MARK: - reducer 层：档期保活

    static var suite: TestSuite {
        TestSuite(name: "PopupSpacing", cases: [

            TestCase(name: "响应窗口到期 × 档期内强弹窗候选 → 保活保持 notified，不判 missed") {
                let now = cal.date(on: day, minuteOfDay: 640) // 10:40
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let ctx = makeContext(now: now, settings: spacingSettings(),
                                      checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100)],
                                      // 5 分钟前刚弹过全屏 → 档期还剩 25 分钟
                                      lastFullScreenPopupAt: now.addingTimeInterval(-300))
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .responseWindowElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                try expectEqual(result.states[water.id]?.kindLabel, "notified",
                                "档期内等待合并展示的候选应保活为 notified")
                try expect(!result.effects.contains { if case .persist(let r) = $0 { return r.kind == "missed" } else { return false } },
                           "档期内不应写入 missed 事件")
            },

            TestCase(name: "响应窗口到期 × 非强弹窗候选 → 正常 missed（保活不适用）") {
                let now = cal.date(on: day, minuteOfDay: 640)
                let stretch = cp("s1", taskID: TaskIDs.stretch, minute: 630)
                let ctx = makeContext(now: now, settings: spacingSettings(),
                                      checkpoints: [stretch],
                                      policies: [TaskIDs.stretch: plainPolicy()],
                                      lastFullScreenPopupAt: now.addingTimeInterval(-300))
                let states: [String: ReminderState] = [
                    stretch.id: .notified(deliveryID: "ds", notifiedAt: stretch.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .responseWindowElapsed(checkpointID: stretch.id),
                                                         ctx: ctx)
                try expectEqual(result.states[stretch.id]?.kindLabel, "missed",
                                "非强弹窗候选不在档期保活范围，应正常 missed")
            },

            TestCase(name: "响应窗口到期 × 档期已过 → 正常 missed（保活有界）") {
                let now = cal.date(on: day, minuteOfDay: 640)
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let ctx = makeContext(now: now, settings: spacingSettings(),
                                      checkpoints: [water],
                                      policies: [TaskIDs.water: strongPolicy(priority: 100)],
                                      // 40 分钟前弹过 → 30 分钟档期已过
                                      lastFullScreenPopupAt: now.addingTimeInterval(-2400))
                let states: [String: ReminderState] = [
                    water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0)
                ]
                let result = ReminderStateMachine.reduce(states: states,
                                                         event: .responseWindowElapsed(checkpointID: water.id),
                                                         ctx: ctx)
                try expectEqual(result.states[water.id]?.kindLabel, "missed",
                                "档期已过应走正常 missed 路径，避免候选永久滞留")
            },

            // MARK: 引擎层：单项弹窗占用全局档期

            TestCase(name: "引擎：单项弹窗占用全局档期，30 分钟内另一任务升级被顺延到档期结束") {
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)       // 10:30
                let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 636)       // 10:36
                let settings = spacingSettings() // 档期 30 分钟，升级延迟 60s
                let slot = SlotBox()
                let start = cal.date(on: day, minuteOfDay: 630)
                let (engine, clock, store, recorder) = MainActor.assumeIsolated {
                    makeEngine(now: start, checkpoints: [water, eye],
                               policies: [TaskIDs.water: strongPolicy(priority: 100, logWater: true),
                                          TaskIDs.eyeRest: strongPolicy(priority: 40)],
                               settings: settings, slot: slot)
                }
                MainActor.assumeIsolated {
                    store.replaceCheckpoints([water, eye])
                    store.replaceStates([water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0)])
                    engine.load(checkpoints: [water, eye], day: day)
                }
                pumpMain(0.2)
                // 10:31 water 升级 → 单项弹窗 #1（v3.3 起也占用全局档期）
                MainActor.assumeIsolated { clock.advance(to: water.at.addingTimeInterval(65)) }
                _ = waitOnMain(until: { !recorder.fullScreen.isEmpty })
                pumpMain(0.2)
                try expectEqual(recorder.fullScreen.count, 1, "第一次升级应弹单项全屏")
                try expect(MainActor.assumeIsolated { slot.value } != nil, "单项弹窗应记录全局档期")

                // 10:37 eyeRest 升级 → 在档期内（还剩 24 分钟）→ 不弹、保持 notified
                MainActor.assumeIsolated { clock.advance(to: eye.at.addingTimeInterval(65)) }
                pumpMain(0.4)
                try expectEqual(recorder.fullScreen.count, 1, "档期内另一任务的升级不应弹全屏")
                try expectEqual(MainActor.assumeIsolated { store.state(of: eye.id).kindLabel }, "notified",
                                "档期内应保持 notified 顺延（保活）")
                try expect(recorder.missedIDs(reason: MissReason.responseWindow.rawValue).isEmpty,
                           "等待档期的候选不应被响应窗口判 missed")

                // 逐段推进避免同批唤醒竞态：10:45 先让 water 的 escalated 响应窗口自然到期
                MainActor.assumeIsolated { clock.advance(to: water.at.addingTimeInterval(15 * 60 + 30)) }
                pumpMain(0.3)
                // 11:01 档期结束 → eyeRest 升级弹出（距上一弹 ≥ 30 分钟）
                MainActor.assumeIsolated { clock.advance(to: water.at.addingTimeInterval(31 * 60 + 5)) }
                let fired = waitOnMain(until: { recorder.fullScreen.count >= 2 })
                try expect(fired, "档期结束应弹出顺延的提醒")
                pumpMain(0.2)
                try expectEqual(recorder.fullScreen.count, 2, "顺延后只弹一次")
                try expectEqual(MainActor.assumeIsolated { store.state(of: eye.id).kindLabel }, "escalated",
                                "顺延的提醒档期结束应升级")
            },

            TestCase(name: "引擎：等待档期的候选跨响应窗口保活，档期结束与已通知候选合并展示") {
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)       // 10:30
                let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 638)       // 10:38
                let water2 = cp("w2", taskID: TaskIDs.water, minute: 660)      // 11:00
                let settings = spacingSettings()
                let slot = SlotBox()
                let start = cal.date(on: day, minuteOfDay: 630)
                let (engine, clock, store, recorder) = MainActor.assumeIsolated {
                    makeEngine(now: start, checkpoints: [water, eye, water2],
                               policies: [TaskIDs.water: strongPolicy(priority: 100, logWater: true),
                                          TaskIDs.eyeRest: strongPolicy(priority: 40)],
                               settings: settings, slot: slot)
                }
                MainActor.assumeIsolated {
                    store.replaceCheckpoints([water, eye, water2])
                    store.replaceStates([water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0)])
                    engine.load(checkpoints: [water, eye, water2], day: day)
                }
                pumpMain(0.2)
                // 10:31 water 弹窗 #1（占档至 11:01）
                MainActor.assumeIsolated { clock.advance(to: water.at.addingTimeInterval(65)) }
                _ = waitOnMain(until: { !recorder.fullScreen.isEmpty })
                pumpMain(0.2)

                // 10:39 eyeRest 通知并尝试升级 → 档期内顺延到 11:01，响应窗口（10:49 到期）被保活
                MainActor.assumeIsolated { clock.advance(to: eye.at.addingTimeInterval(65)) }
                pumpMain(0.4)
                try expectEqual(MainActor.assumeIsolated { store.state(of: eye.id).kindLabel }, "notified",
                                "eyeRest 应保持 notified 等待档期")

                // 逐段推进（与真实环境一致：各唤醒点按各自到点时间触发）：
                // 10:45 w1 的 escalated 响应窗口到期 → missed（正常路径）
                MainActor.assumeIsolated { clock.advance(to: water.at.addingTimeInterval(15 * 60 + 30)) }
                pumpMain(0.3)
                // 11:00 water2 检查点 → 通知
                MainActor.assumeIsolated { clock.advance(to: water2.at.addingTimeInterval(5)) }
                pumpMain(0.3)
                try expectEqual(MainActor.assumeIsolated { store.state(of: water2.id).kindLabel }, "notified",
                                "water2 应已通知（等待合并）")
                // 11:01 档期结束：eyeRest 升级，water2（已通知）被合并进同一次弹窗
                MainActor.assumeIsolated { clock.advance(to: water.at.addingTimeInterval(31 * 60 + 5)) }
                let fired = waitOnMain(until: { recorder.fullScreen.count >= 2 })
                try expect(fired, "档期结束应弹出合并全屏")
                pumpMain(0.4)
                let req = recorder.fullScreen.last
                try expect(req?.isMerged == true, "档期结束应合并展示（isMerged）")
                try expectEqual(req?.mergedItems.count, 2, "合并列表应含主项 + water2 共 2 项")
                try expectEqual(MainActor.assumeIsolated { store.state(of: eye.id).kindLabel }, "escalated")
                try expectEqual(MainActor.assumeIsolated { store.state(of: water2.id).kindLabel }, "escalated",
                                "相近时间的已通知候选应并入同一次弹窗")
                let missed = recorder.missedIDs(reason: MissReason.responseWindow.rawValue)
                try expect(!missed.contains("e1"), "保活候选不应被响应窗口判 missed")
                try expect(!missed.contains("w2"), "合并候选不应被响应窗口判 missed")
            },

            TestCase(name: "引擎：档期结束仍未升级（每日上限拦下）→ 保活窗口到期后判 missed，不永久滞留") {
                let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 638) // 10:38
                let settings = spacingSettings()
                // 10:31 刚弹过全屏（占档至 11:01），且当日配额已用完（默认 8）
                let slotTime = cal.date(on: day, minuteOfDay: 631)
                let start = cal.date(on: day, minuteOfDay: 639)
                let (engine, clock, store, recorder) = MainActor.assumeIsolated {
                    makeEngine(now: start, checkpoints: [eye],
                               policies: [TaskIDs.eyeRest: strongPolicy(priority: 40)],
                               settings: settings,
                               strictEscalationsToday: 8,
                               lastFullScreenPopupAt: slotTime)
                }
                MainActor.assumeIsolated {
                    store.replaceCheckpoints([eye])
                    store.replaceStates([eye.id: .notified(deliveryID: "de", notifiedAt: eye.at, snoozeCount: 0)])
                    engine.load(checkpoints: [eye], day: day)
                }
                pumpMain(0.2)
                // 11:01 档期结束升级 → 被每日上限拦下（strictDailyCap），不再有下一个档期，
                // 响应窗口（10:48）早已过期 → 保活窗口到期后立即判 missed，不永久滞留
                MainActor.assumeIsolated { clock.advance(to: slotTime.addingTimeInterval(30 * 60 + 5)) }
                pumpMain(0.4)
                try expect(recorder.fullScreen.isEmpty, "配额用完不应弹全屏")
                try expect(recorder.persisted.contains { $0.kind == "strictDailyCap" },
                           "应写入 strictDailyCap 事件")
                // 保活缓冲期（120s）内不判 missed
                try expectEqual(MainActor.assumeIsolated { store.state(of: eye.id).kindLabel }, "notified",
                                "缓冲期内应保持 notified")
                // 缓冲期结束 → 判 missed，不永久滞留
                MainActor.assumeIsolated { clock.advance(to: slotTime.addingTimeInterval(30 * 60 + 130)) }
                let missed = waitOnMain(until: { !recorder.missedIDs(reason: MissReason.responseWindow.rawValue).isEmpty })
                try expect(missed, "缓冲期结束后应判 missed（不永久滞留）")
                pumpMain(0.2)
                try expect(recorder.fullScreen.isEmpty, "配额用完不应弹全屏")
                try expect(recorder.persisted.contains { $0.kind == "strictDailyCap" },
                           "应写入 strictDailyCap 事件")
                try expectEqual(MainActor.assumeIsolated { store.state(of: eye.id).kindLabel }, "missed",
                                "滞留候选最终应终结为 missed")
            },
        ])
    }
}
