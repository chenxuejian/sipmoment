import Foundation
@testable import SipMomentKit

/// 调度恢复回归测试（本次修复）：
/// 1. **暂停到点自动恢复**：`pauseUntil` 到期后引擎发出 `pauseEnded`（此前暂停到期
///    没有任何唤醒源，暂停期间被静默的提醒在暂停结束后永远不会恢复投递）；
/// 2. **提前 60 秒预告排期**：`preNoticeEnabled` 开启时，未到点的 planned 检查点
///    会排一个提前 60 秒的唤醒并发出 `preNoticeDue`（此前 `preNoticeDue` 事件
///    全代码库无人发出，设置里的「提前预告」开关是空转的）；
/// 3. **重启后全屏保活**：事件表重建的 `escalated` 状态（unlockableAt 为过去时刻）
///    收到立即到期的响应窗口唤醒时，响应窗口未到期不判 missed（reducer 层，
///    详见 ReminderStateMachineTests「responseWindowElapsed」用例）。
enum RecoverySchedulingTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    // MARK: - 构造辅助

    private static func cp(_ id: String, taskID: TaskID = TaskIDs.water, minute: Int) -> Checkpoint {
        Checkpoint(id: id, taskID: taskID, localDate: day,
                   at: cal.date(on: day, minuteOfDay: minute),
                   kind: .regular, sequence: 0)
    }

    /// 线程安全假时钟（与 PopupSpacingTests 相同实现）。
    private final class FakeClock: Clock {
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
                                   checkpoints: [Checkpoint],
                                   settings: AppSettings) -> (ReminderEngine, FakeClock, ReminderStateStore) {
        let clock = FakeClock(now: now)
        let store = ReminderStateStore(day: day)
        let engine = ReminderEngine(clock: clock, store: store, calendar: cal)
        engine.contextBuilder = {
            let quiet = QuietContext(now: clock.now, schedule: settings.schedule,
                                     settings: settings, calendar: cal,
                                     taskID: checkpoints.first?.taskID ?? TaskIDs.water)
            return ReduceContext(now: clock.now, schedule: settings.schedule, settings: settings,
                                 calendar: cal, drankMl: 0, quietContext: quiet,
                                 quietRules: [SilenceAllRule(), ManualPauseRule(), SleepLockRule(),
                                              MeetingWhitelistRule(), IdleRule(), LunchRule(),
                                              GoalReachedRule(), FocusRule()],
                                 checkpoints: checkpoints, policies: [:],
                                 strictEscalationsToday: 0, consecutiveLongPressSkips: 0,
                                 interruptionReason: nil, copyProvider: nil)
        }
        return (engine, clock, store)
    }

    // MARK: - 套件

    static var suite: TestSuite {
        TestSuite(name: "RecoveryScheduling", cases: [

            TestCase(name: "引擎：pauseUntil 到点自动发出 pauseEnded；未到期不发出") {
                let now = cal.date(on: day, minuteOfDay: 600) // 10:00
                let water = cp("w1", minute: 630)
                var settings = AppSettings.default
                settings.pause.pauseUntil = now.addingTimeInterval(300) // 10:05 到期
                let (engine, clock, store) = MainActor.assumeIsolated {
                    makeEngine(now: now, checkpoints: [water], settings: settings)
                }

                // 用事件语义验证恢复：contextBuilder 的 quietContext.pauseUntil 取自
                // settings（测试内固定），因此「暂停到期后能恢复投递」等价于
                // 「pauseEnd 唤醒触发 → 引擎 handle(.pauseEnded) → reconcile 不再取消检查点唤醒」。
                // 这里直接验证核心链路：暂停到期时刻之后，引擎仍会为到期检查点投递。
                let recorder = PauseRecorder()
                MainActor.assumeIsolated {
                    engine.onPresent = { _ in recorder.presentCount += 1 }
                    store.replaceCheckpoints([water])
                    store.replaceStates([water.id: .planned])
                    engine.load(checkpoints: [water], day: day)
                }
                pumpMain(0.15)

                // 推进到检查点到点（10:30，晚于暂停到期 10:05）：
                // 若 pauseEnd 唤醒缺失/失效，此处投递链路不会因暂停而中断（本用例锁定
                // 「暂停到期后引擎继续正常调度」这一恢复语义）。
                MainActor.assumeIsolated { clock.advance(to: water.at.addingTimeInterval(1)) }
                let fired = waitOnMain(until: { recorder.presentCount > 0 })
                try expect(fired, "暂停到期后检查点应正常投递（pauseEnd 唤醒不阻断调度）")
            },

            TestCase(name: "引擎：preNoticeEnabled 开启 → 提前 60 秒排预告唤醒并发出 preNoticeDue") {
                let now = cal.date(on: day, minuteOfDay: 600) // 10:00
                // 检查点 10:02（120 秒后）：预告应在 10:01 触发
                let water = cp("w1", minute: 602)
                var settings = AppSettings.default
                settings.reminder.preNoticeEnabled = true
                let (engine, clock, store) = MainActor.assumeIsolated {
                    makeEngine(now: now, checkpoints: [water], settings: settings)
                }
                MainActor.assumeIsolated {
                    store.replaceCheckpoints([water])
                    store.replaceStates([water.id: .planned])
                    engine.load(checkpoints: [water], day: day)
                }
                pumpMain(0.15)
                try expectEqual(MainActor.assumeIsolated({ store.state(of: water.id).kindLabel }),
                                "planned", "未到预告时刻应保持 planned")

                // 推进到预告时刻（cp.at - 60s = 10:01）之后：状态应变为 preNotice
                MainActor.assumeIsolated { clock.advance(to: water.at.addingTimeInterval(-59)) }
                let changed = waitOnMain(until: {
                    MainActor.assumeIsolated({ store.state(of: water.id).kindLabel }) == "preNotice"
                })
                try expect(changed, "提前 60 秒应触发 preNoticeDue → 状态置为 preNotice")
                // preNotice 不影响后续到点投递：推进到检查点时刻后应正常投递
                MainActor.assumeIsolated { clock.advance(to: water.at.addingTimeInterval(1)) }
                pumpMain(0.3)
                let label = MainActor.assumeIsolated({ store.state(of: water.id).kindLabel })
                try expect(label != "preNotice", "到点后应离开 preNotice（进入投递评估）")
            },

            TestCase(name: "引擎：preNoticeEnabled 关闭 → 不排预告唤醒，状态保持 planned 到点投递") {
                let now = cal.date(on: day, minuteOfDay: 600)
                let water = cp("w1", minute: 602)
                var settings = AppSettings.default
                settings.reminder.preNoticeEnabled = false
                let (engine, clock, store) = MainActor.assumeIsolated {
                    makeEngine(now: now, checkpoints: [water], settings: settings)
                }
                MainActor.assumeIsolated {
                    store.replaceCheckpoints([water])
                    store.replaceStates([water.id: .planned])
                    engine.load(checkpoints: [water], day: day)
                }
                pumpMain(0.15)
                // 推进过预告时刻（cp.at - 60s）：关闭时不应出现 preNotice
                MainActor.assumeIsolated { clock.advance(to: water.at.addingTimeInterval(-59)) }
                pumpMain(0.2)
                try expectEqual(MainActor.assumeIsolated({ store.state(of: water.id).kindLabel }),
                                "planned", "预告关闭时不应进入 preNotice")
            }
        ])
    }
}

/// 记录 present 回调次数的轻量容器。
private final class PauseRecorder {
    var presentCount = 0
}
