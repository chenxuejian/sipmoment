import Foundation
import SipMomentKit

/// 集成回归：空闲 / 锁屏 / 睡眠**不得**把当天剩余提醒提前清空。
///
/// 线上事故（2026-12-25 15:23 喝水提醒未触发）的用户可见症状：
/// `ReminderCountdownService.countdowns` 返回 `secondsRemaining == nil`
/// → Popover 倒计时显示「今日已结束」→ `reconcileWakeups` 不再排期 → 当天提醒全部静默丢失。
///
/// 本套件从「状态机 → 倒计时」串起来断言用户可见结果，而不是只看状态表，
/// 因此旧语义（`expireAll` 无差别终结）一旦回归，这里会直接失败。
enum IdleRegressionTests {

    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    /// 默认工作时段全天检查点（08:30 / 09:30 / 10:30 / 11:30 / 13:30 … 18:00，共 10 个）
    private static let cps: [Checkpoint] = CheckpointGenerator.checkpoints(
        for: day, schedule: .default, interval: 60,
        taskID: TaskIDs.water, calendar: cal)

    private static let waterName: [TaskID: String] = [TaskIDs.water: "喝水"]

    // MARK: - 辅助构造

    private static func defaultQuietRules() -> [any QuietRule] {
        [ManualPauseRule(), SleepLockRule(), MeetingWhitelistRule(),
         IdleRule(), LunchRule(), GoalReachedRule()]
    }

    private static func makeCtx(now: Date, checkpoints: [Checkpoint]) -> ReduceContext {
        let settings = AppSettings()
        let schedule = WorkSchedule.default
        let quiet = QuietContext(
            now: now,
            schedule: schedule,
            settings: settings,
            calendar: cal,
            drankMl: 0,
            pauseUntil: settings.pause.pauseUntil,
            sleepState: .awake,
            frontmostBundleID: nil,
            idleSeconds: 0,
            checkpointMinute: nil,
            taskID: TaskIDs.water)
        return ReduceContext(
            now: now,
            schedule: schedule,
            settings: settings,
            calendar: cal,
            drankMl: 0,
            quietContext: quiet,
            quietRules: defaultQuietRules(),
            checkpoints: checkpoints,
            policies: [:],
            strictEscalationsToday: 0,
            consecutiveLongPressSkips: 0,
            interruptionReason: nil,
            copyProvider: nil)
    }

    /// 引擎 `load` 之后的初始状态：当天全部检查点都是 `.planned`
    private static func allPlanned(_ checkpoints: [Checkpoint]) -> [String: ReminderState] {
        var states: [String: ReminderState] = [:]
        for cp in checkpoints { states[cp.id] = .planned }
        return states
    }

    /// 走「状态机 → 倒计时」全链路，返回喝水事项的倒计时
    private static func waterCountdown(states: [String: ReminderState],
                                       event: ReminderEvent,
                                       now: Date,
                                       checkpoints: [Checkpoint]) -> ReminderCountdown? {
        let result = ReminderStateMachine.reduce(
            states: states, event: event, ctx: makeCtx(now: now, checkpoints: checkpoints))
        let counts = ReminderCountdownService.countdowns(
            now: now,
            checkpoints: checkpoints,
            terminalIDs: ReminderCountdownService.terminalIDs(from: result.states),
            taskOrder: [TaskIDs.water],
            displayNames: waterName)
        return counts.first
    }

    static var suite: TestSuite {
        TestSuite(name: "IdleRegression", cases: [

            // MARK: 用户可见症状回归（核心用例）

            TestCase(name: "回归（用户症状）：10:30 空闲后倒计时仍指向 11:30（3600s），不显示「今日已结束」") {
                try expectEqual(cps.count, 10, "默认工作时段应生成 10 个检查点")
                try expectEqual(cps[2].at, cal.date(on: day, minuteOfDay: 630), "第 3 个检查点应为 10:30")
                try expectEqual(cps[3].at, cal.date(on: day, minuteOfDay: 690), "第 4 个检查点应为 11:30")

                let now = cal.date(on: day, minuteOfDay: 630) // 10:30
                let states = allPlanned(cps)

                // idleBegan / sleep / lock 三条路径都必须保住当天剩余提醒
                for event in [ReminderEvent.idleBegan, .sleep, .lock] {
                    let countdown = waterCountdown(states: states, event: event,
                                                   now: now, checkpoints: cps)
                    try expect(countdown != nil, "\(event.debugName) 后应仍返回喝水倒计时")
                    try expect(countdown?.secondsRemaining != nil,
                               "\(event.debugName) 后 secondsRemaining 不得为 nil（否则 UI 显示「今日已结束」）")
                    try expectEqual(countdown?.secondsRemaining, 3600,
                                    "\(event.debugName) 后应指向 11:30，即 3600 秒")
                    try expectEqual(countdown?.nextFireAt, cal.date(on: day, minuteOfDay: 690),
                                    "\(event.debugName) 后 nextFireAt 应为 11:30")
                    try expectEqual(countdown?.isFinishedToday, false,
                                    "\(event.debugName) 后不应判定为「今日已结束」")
                }
            },

            TestCase(name: "回归（用户症状）：15:23 事故时刻的空闲不再清空当天剩余 15:30 之后检查点") {
                // 复现线上时刻：15:23 空闲，剩余 15:30 / 16:30 / 17:30 / 18:00 应仍在
                let now = cal.date(on: day, minuteOfDay: 923) // 15:23
                let countdown = waterCountdown(states: allPlanned(cps), event: .idleBegan,
                                               now: now, checkpoints: cps)
                try expectEqual(countdown?.secondsRemaining, 420,
                                "15:23 空闲后应指向 15:30（7 分钟 = 420 秒）")
                try expectEqual(countdown?.nextFireAt, cal.date(on: day, minuteOfDay: 930))
            },

            TestCase(name: "回归：idleBegan 只终结 08:30/09:30/10:30，未来 7 个检查点保持 planned") {
                let now = cal.date(on: day, minuteOfDay: 630) // 10:30
                let result = ReminderStateMachine.reduce(
                    states: allPlanned(cps), event: .idleBegan,
                    ctx: makeCtx(now: now, checkpoints: cps))

                let missed = ReminderCountdownService.terminalIDs(from: result.states)
                try expectEqual(missed, Set(cps.prefix(3).map { $0.id }),
                                "只应终结 3 个已到期检查点")
                for cp in cps.dropFirst(3) {
                    try expectEqual(result.states[cp.id], .planned,
                                    "未来检查点 \(cp.id) 必须保持 planned")
                }
            },

            // MARK: 断言有效性自检（证明上面的用例能捕获旧 Bug）

            TestCase(name: "断言有效性：旧语义（当天全部标 missed）会让倒计时返回 nil") {
                // 旧 `expireAll` 的行为等价于：把当天所有非终态一次性标成 missed。
                // 这里不改源码，只在数据层面复现旧语义的终态集合，
                // 断言此时 `secondsRemaining == nil` —— 说明上一条用例的
                // `secondsRemaining == 3600` 确实能区分「修复后」与「修复前」。
                let now = cal.date(on: day, minuteOfDay: 630) // 10:30
                let oldSemanticsTerminalIDs = Set(cps.map { $0.id })

                let oldCounts = ReminderCountdownService.countdowns(
                    now: now, checkpoints: cps, terminalIDs: oldSemanticsTerminalIDs,
                    taskOrder: [TaskIDs.water], displayNames: waterName)
                try expectEqual(oldCounts.count, 1)
                try expectEqual(oldCounts[0].secondsRemaining, nil,
                                "旧语义下应为 nil（即线上「今日已结束」）")
                try expectEqual(oldCounts[0].isFinishedToday, true,
                                "旧语义下应判定为今日已结束")
                try expectEqual(oldCounts[0].nextFireAt, nil)

                // 修复后的真实链路结果必须与之不同
                let newCountdown = waterCountdown(states: allPlanned(cps), event: .idleBegan,
                                                  now: now, checkpoints: cps)
                try expect(newCountdown?.secondsRemaining != oldCounts[0].secondsRemaining,
                           "修复后的倒计时必须与旧语义结果不同")
            },

            // MARK: 跨天兜底链路

            TestCase(name: "回归：跨天 dayRollover 重建后立即 idleBegan，新一天倒计时仍有值（08:30 → 1800s）") {
                let newDay = day.nextDay(in: cal)
                let newCps = CheckpointGenerator.checkpoints(
                    for: newDay, schedule: .default, interval: 60,
                    taskID: TaskIDs.water, calendar: cal)

                // ① 昨日残留状态 + 00:00 的 dayRollover → states 清空
                let yesterdayStates: [String: ReminderState] = [
                    cps[0].id: .planned,
                    cps[1].id: .notified(deliveryID: "d1",
                                         notifiedAt: cal.date(on: day, minuteOfDay: 570),
                                         snoozeCount: 0)
                ]
                let rollover = ReminderStateMachine.reduce(
                    states: yesterdayStates, event: .dayRollover(newDay),
                    ctx: makeCtx(now: cal.date(on: newDay, minuteOfDay: 0), checkpoints: cps))
                try expect(rollover.states.isEmpty, "跨零点后昨日 states 应清空")

                // ② 引擎按 newDay 重建为全 planned；08:00 立刻空闲（对应「恢复类事件跨天到达」）
                let now = cal.date(on: newDay, minuteOfDay: 480) // 08:00
                let countdown = waterCountdown(states: allPlanned(newCps), event: .idleBegan,
                                               now: now, checkpoints: newCps)
                try expectEqual(countdown?.secondsRemaining, 1800,
                                "新一天 08:00 空闲后应指向 08:30（1800 秒）")
                try expectEqual(countdown?.nextFireAt, cal.date(on: newDay, minuteOfDay: 510))
                try expectEqual(countdown?.isFinishedToday, false)
            },

            TestCase(name: "回归：idleBegan 在当天最后一个检查点之后 → 正常返回今日已结束") {
                // 反向保护：到期项该终结时仍要终结，不能「一律保留」把倒计时挂死
                let now = cal.date(on: day, minuteOfDay: 1080) // 18:00
                let countdown = waterCountdown(states: allPlanned(cps), event: .idleBegan,
                                               now: now, checkpoints: cps)
                try expectEqual(countdown?.secondsRemaining, nil,
                                "18:00 之后已无后续检查点，应返回 nil")
                try expectEqual(countdown?.isFinishedToday, true)
            },
        ])
    }
}
