import Foundation

// MARK: - 常量

public enum ReminderConstants {
    /// Q10：响应窗口 10 分钟，作为常量而非设置项
    public static let responseWindowMinutes = 10
    /// 严格模式全屏后「我喝完了」按钮禁用时长
    public static let strictUnlockDelaySeconds: TimeInterval = 10
    /// 检查点过期容忍：now > at + tolerance 视为过期 → 不补发
    public static let lateToleranceSeconds: TimeInterval = 120
    /// 系统通知横幅动作「喝了 250 ml」的固定量（仅通知横幅使用；App 内快捷按钮统一用 `quickAddAmounts`）
    public static let quickActionAmountMl = 250
    /// App 内统一快捷饮水档位（主面板 / 全屏强弹窗 / 悬浮卡共用）
    public static let quickAddAmounts = [30, 50, 100]

    /// 快捷饮水按钮统一文案，如 `+30 ml`（主面板、全屏强弹窗、悬浮卡逐字一致）
    public static func quickAddTitle(_ ml: Int) -> String {
        "+\(ml) ml"
    }
    /// 通知动作「稍后 10 分钟」的固定间隔
    public static let notificationSnoozeMinutes = 10
    /// 长按退出连续次数达到此值 → 当日降级
    public static let longPressSkipDegradeThreshold = 2
}

// MARK: - Reducer 输入 / 输出

public struct ReduceContext {
    public var now: Date
    public var schedule: WorkSchedule
    public var settings: AppSettings
    public var calendar: Calendar
    public var drankMl: Int
    public var quietContext: QuietContext
    public var quietRules: [any QuietRule]
    public var checkpoints: [Checkpoint]
    public var policies: [TaskID: CheckpointPolicy]
    public var strictEscalationsToday: Int
    public var consecutiveLongPressSkips: Int
    /// 最近一次打断的原因（sleep / lock / idle），供 wake 时判定 Missed 原因
    public var interruptionReason: MissReason?
    /// 由 Coordinator 注入：按任务生成文案（保持 reducer 不依赖具体任务）
    public var copyProvider: ((Checkpoint, TaskContext) -> NotificationCopy)?
    /// v2：最近一次全屏强弹窗时间（用于跨任务最小间隔互斥）
    public var lastStrongPopupAt: Date?

    public init(now: Date,
                schedule: WorkSchedule,
                settings: AppSettings,
                calendar: Calendar,
                drankMl: Int,
                quietContext: QuietContext,
                quietRules: [any QuietRule],
                checkpoints: [Checkpoint],
                policies: [TaskID: CheckpointPolicy],
                strictEscalationsToday: Int,
                consecutiveLongPressSkips: Int,
                interruptionReason: MissReason?,
                copyProvider: ((Checkpoint, TaskContext) -> NotificationCopy)?,
                lastStrongPopupAt: Date? = nil) {
        self.now = now
        self.schedule = schedule
        self.settings = settings
        self.calendar = calendar
        self.drankMl = drankMl
        self.quietContext = quietContext
        self.quietRules = quietRules
        self.checkpoints = checkpoints
        self.policies = policies
        self.strictEscalationsToday = strictEscalationsToday
        self.consecutiveLongPressSkips = consecutiveLongPressSkips
        self.interruptionReason = interruptionReason
        self.copyProvider = copyProvider
        self.lastStrongPopupAt = lastStrongPopupAt
    }
}

public struct ReduceResult: Equatable, Sendable {
    public var states: [String: ReminderState]
    public var effects: [Effect]

    public init(states: [String: ReminderState] = [:], effects: [Effect] = []) {
        self.states = states
        self.effects = effects
    }
}

// MARK: - 状态机

/// 纯函数 reducer：`reduce(states, event, ctx) -> (states, [Effect])`。无副作用。
///
/// 结构性质（用测试锁定）：
/// - `Escalated` 只有一条入边（来自 `Notified`）→ C9
/// - `Completed / Skipped / Missed` 无出边 → 终态不再被唤醒
/// - **没有任何边指向 `Planned`** → 不可能「重新排回计划」，即不补发的结构保证（C7）
/// - 批量终结类事件（`sleep` / `lock` / `idleBegan` / `wake` / `unlock` / `idleEnded`）
///   **只终结已到期的检查点**，未到期的项一律保持原状态（见 `expireDue`）
public enum ReminderStateMachine {

    public static func reduce(states: [String: ReminderState],
                              event: ReminderEvent,
                              ctx: ReduceContext) -> ReduceResult {

        var s = states
        var fx: [Effect] = []

        switch event {

        // MARK: 检查点到点
        case .checkpointReached(let cp):
            let current = s[cp.id] ?? .planned
            switch current {
            case .planned, .preNotice:
                let result = evaluate(cp: cp,
                                      ctx: ctx,
                                      dueAt: cp.at,
                                      snoozeCount: 0,
                                      gateFailure: .gateSuppressed,
                                      previousLabel: current.kindLabel)
                s[cp.id] = result.state
                fx += result.effects
            default:
                // 已通知 / 已终结：幂等忽略
                break
            }

        // MARK: 预告（默认关闭）
        case .preNoticeDue(let cp):
            guard s[cp.id] == .planned, ctx.settings.reminder.preNoticeEnabled else { break }
            s[cp.id] = .preNotice
            fx.append(.persist(record(cp: cp, kind: "preNotice",
                                      before: "planned", after: "preNotice",
                                      ctx: ctx)))

        // MARK: 响应窗口到期
        case .responseWindowElapsed(let id):
            guard let cp = checkpoint(id: id, ctx: ctx) else { break }
            switch s[id] {
            case .notified(let deliveryID, _, let count):
                s[id] = .missed(reason: .responseWindow)
                fx.append(.dismiss(deliveryID: deliveryID))
                fx.append(.cancelWakeup(key: WakeupKey.escalate(id)))
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: "notified", after: "missed",
                                          reason: MissReason.responseWindow.rawValue,
                                          ctx: ctx, snoozeCount: count)))
                fx.append(.refreshProgress)
            case .escalated(let windowID, _, _):
                s[id] = .missed(reason: .responseWindow)
                fx.append(.dismissFullScreen(windowID: windowID))
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: "escalated", after: "missed",
                                          reason: MissReason.responseWindow.rawValue,
                                          ctx: ctx)))
                fx.append(.refreshProgress)
            default:
                break
            }

        // MARK: 稍后到点（重新评估，不累加缺口）
        case .snoozeDue(let id, _):
            guard case .snoozed(_, let count, let origin) = s[id],
                  let cp = checkpoint(id: origin, ctx: ctx) else { break }
            let result = evaluate(cp: cp,
                                  ctx: ctx,
                                  dueAt: ctx.now,
                                  snoozeCount: count,
                                  gateFailure: .snoozeGate,
                                  previousLabel: "snoozed",
                                  forceResume: true)
            s[id] = result.state
            fx += result.effects

        // MARK: 升级延迟到点 → 全屏严格模式（唯一入边：Notified）
        case .escalationDelayElapsed(let id):
            guard case .notified(let deliveryID, _, let count) = s[id],
                  let cp = checkpoint(id: id, ctx: ctx) else { break }
            let policy = self.policy(for: cp, ctx: ctx)

            // 全屏门控：已降级 / 既非 A 级强弹窗也非严格模式 / 该任务不允许升级 → 保持普通通知
            let strongAllowed = policy.strongPopup && ctx.settings.reminder.strongPopupsEnabled
            let legacyAllowed = ctx.settings.strictMode && policy.allowsEscalation
            guard !ctx.settings.isStrictDegraded(at: ctx.now),
                  strongAllowed || legacyAllowed else { break }

            // A 级强弹窗跨任务最小间隔互斥（20–45 分钟）：避免多个任务连续轰炸
            if strongAllowed, let last = ctx.lastStrongPopupAt {
                let minutes = max(20, min(45, ctx.settings.reminder.strongPopupMinIntervalMinutes))
                if ctx.now.timeIntervalSince(last) < TimeInterval(minutes * 60) { break }
            }

            // 每日上限：达到后降级为普通通知（不记 Missed，因为它确实被通知了）
            if ctx.strictEscalationsToday >= ctx.settings.reminder.strictDailyCap {
                fx.append(.persist(record(cp: cp, kind: "strictDailyCap",
                                          before: "notified", after: "notified",
                                          reason: MissReason.strictDailyCap.rawValue,
                                          ctx: ctx, snoozeCount: count)))
                break
            }

            // 升级前重新过一遍静默链：会议 / 暂停 / 锁屏 / 睡眠 / 午休 / 空闲 / 达标一律不升级
            var quiet = ctx.quietContext
            quiet.taskID = cp.taskID
            quiet.checkpointMinute = cp.minuteOfDay(in: ctx.calendar)
            if let reason = QuietPolicy(rules: ctx.quietRules).firstSuppress(quiet) {
                s[id] = .missed(reason: reason)
                fx.append(.dismiss(deliveryID: deliveryID))
                fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: "notified", after: "missed",
                                          reason: reason.rawValue, ctx: ctx,
                                          snoozeCount: count)))
                fx.append(.refreshProgress)
                break
            }

            let windowID = "win-\(id)-\(Int(ctx.now.timeIntervalSince1970))"
            let copy = policy.fullScreenCopy
            let countdown = max(0, copy?.countdownSeconds ?? Int(ReminderConstants.strictUnlockDelaySeconds))
            let unlockableAt = ctx.now.addingTimeInterval(TimeInterval(countdown))
            s[id] = .escalated(windowID: windowID, shownAt: ctx.now, unlockableAt: unlockableAt)

            let goal = ctx.settings.goal.dailyGoalMl
            let expected = ExpectedIntakeCalculator.expected(at: ctx.now, goalMl: goal,
                                                             schedule: ctx.schedule, calendar: ctx.calendar)
            // 喝水全屏强弹窗的状态数字必须以当前 ctx.drankMl（当日实际记录）为准，
            // 不用构造提醒时的旧文案；confirmButtonTitle 仍是动作文案，不改成已喝总量。
            let liveDetail = WaterCopy.statusLine(drankMl: ctx.drankMl,
                                                  expectedMl: expected,
                                                  goalMl: goal)

            let isWater = cp.taskID == TaskIDs.water
            let quickOptions = isWater ? ReminderConstants.quickAddAmounts : []
            let request: FullScreenRequest
            if let copy = copy {
                request = FullScreenRequest(
                    windowID: windowID,
                    checkpointID: id,
                    taskID: cp.taskID,
                    headline: copy.headline,
                    detail: isWater ? liveDetail : copy.detail,
                    countdownSeconds: countdown,
                    unlockableAt: unlockableAt,
                    confirmAmountMl: isWater ? ReminderConstants.quickAddAmounts[0] : ReminderConstants.quickActionAmountMl,
                    snoozeMinutes: ReminderConstants.notificationSnoozeMinutes,
                    confirmButtonTitle: copy.confirmButtonTitle,
                    snoozeButtonTitle: copy.snoozeButtonTitle,
                    allowsLongPressSkip: copy.allowsLongPressSkip,
                    allowsExitStrictMode: copy.allowsExitStrictMode,
                    shouldLogWater: copy.shouldLogWater,
                    quickAddMlOptions: quickOptions
                )
            } else {
                request = FullScreenRequest(
                    windowID: windowID,
                    checkpointID: id,
                    taskID: cp.taskID,
                    headline: "喝口水，休息 10 秒",
                    detail: isWater ? liveDetail : "",
                    countdownSeconds: countdown,
                    unlockableAt: unlockableAt,
                    confirmAmountMl: isWater ? ReminderConstants.quickAddAmounts[0] : ReminderConstants.quickActionAmountMl,
                    snoozeMinutes: ReminderConstants.notificationSnoozeMinutes,
                    quickAddMlOptions: quickOptions
                )
            }
            fx.append(.presentFullScreen(request))
            fx.append(.noteStrictEscalation)
            fx.append(.cancelWakeup(key: WakeupKey.window(id)))
            // 全屏也需要一个响应窗口（解锁后 10 分钟）
            fx.append(.scheduleWakeup(
                at: unlockableAt.addingTimeInterval(TimeInterval(ReminderConstants.responseWindowMinutes * 60)),
                key: WakeupKey.window(id)
            ))
            fx.append(.persist(record(cp: cp, kind: "escalated",
                                      before: "notified", after: "escalated",
                                      ctx: ctx, snoozeCount: count)))
            fx.append(.refreshProgress)

        // MARK: 用户记录（喝了）
        case .userLogged(let entryID, let amountMl, let checkpointID):
            var targets: [String] = []
            if let checkpointID = checkpointID {
                targets = [checkpointID]
            } else {
                targets = s.compactMap { key, value in
                    switch value {
                    case .notified, .escalated: return key
                    default: return nil
                    }
                }.sorted()
            }
            for id in targets {
                guard let state = s[id] else { continue }
                switch state {
                case .notified(let deliveryID, _, let count):
                    s[id] = .completed(entryID: entryID, amountMl: amountMl)
                    fx.append(.dismiss(deliveryID: deliveryID))
                    fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                    fx.append(.cancelWakeup(key: WakeupKey.escalate(id)))
                    fx.append(.persist(record(cp: checkpoint(id: id, ctx: ctx), kind: "completed",
                                              before: "notified", after: "completed",
                                              reason: entryID, ctx: ctx, snoozeCount: count)))
                case .escalated(let windowID, _, _):
                    s[id] = .completed(entryID: entryID, amountMl: amountMl)
                    fx.append(.dismissFullScreen(windowID: windowID))
                    fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                    fx.append(.persist(record(cp: checkpoint(id: id, ctx: ctx), kind: "completed",
                                              before: "escalated", after: "completed",
                                              reason: entryID, ctx: ctx)))
                case .snoozed(_, let count, _):
                    s[id] = .completed(entryID: entryID, amountMl: amountMl)
                    fx.append(.cancelWakeup(key: WakeupKey.snooze(id)))
                    fx.append(.persist(record(cp: checkpoint(id: id, ctx: ctx), kind: "completed",
                                              before: "snoozed", after: "completed",
                                              reason: entryID, ctx: ctx, snoozeCount: count)))
                default:
                    break
                }
            }
            fx.append(.refreshProgress)

        // MARK: 稍后
        case .snooze(let id, let minutes):
            guard case .notified(let deliveryID, _, let count) = s[id],
                  let cp = checkpoint(id: id, ctx: ctx) else { break }

            let plan = SnoozePlanner.planSnooze(
                checkpoint: cp,
                now: ctx.now,
                minutes: minutes,
                count: count,
                limit: ctx.settings.reminder.snoozeLimit,
                schedule: ctx.schedule,
                checkpoints: ctx.checkpoints,
                calendar: ctx.calendar
            )

            switch plan.outcome {
            case .exhausted:
                s[id] = .missed(reason: .snoozeLimit)
                fx.append(.dismiss(deliveryID: deliveryID))
                fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                fx.append(.cancelWakeup(key: WakeupKey.escalate(id)))
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: "notified", after: "missed",
                                          reason: MissReason.snoozeLimit.rawValue,
                                          ctx: ctx, snoozeCount: count)))

            case .pastWorkHours:
                s[id] = .missed(reason: .pastWorkHours)
                fx.append(.dismiss(deliveryID: deliveryID))
                fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                fx.append(.cancelWakeup(key: WakeupKey.escalate(id)))
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: "notified", after: "missed",
                                          reason: MissReason.pastWorkHours.rawValue,
                                          ctx: ctx, snoozeCount: count)))

            case .mergeIntoNext(let next):
                s[id] = .missed(reason: .mergedIntoPrimary)
                fx.append(.dismiss(deliveryID: deliveryID))
                fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                fx.append(.cancelWakeup(key: WakeupKey.escalate(id)))
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: "notified", after: "missed",
                                          reason: MissReason.mergedIntoPrimary.rawValue,
                                          ctx: ctx, snoozeCount: count)))
                _ = next // 下一检查点独立触发，不额外排期

            case .reschedule(let at, let newCount):
                s[id] = .snoozed(until: at, count: newCount, originCheckpointID: id)
                fx.append(.dismiss(deliveryID: deliveryID))
                fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                fx.append(.cancelWakeup(key: WakeupKey.escalate(id)))
                fx.append(.scheduleWakeup(at: at, key: WakeupKey.snooze(id)))
                fx.append(.persist(record(cp: cp, kind: "snoozed",
                                          before: "notified", after: "snoozed",
                                          reason: ISODate.string(from: at),
                                          ctx: ctx, snoozeCount: newCount)))
            }
            fx.append(.refreshProgress)

        // MARK: 跳过
        case .skip(let id):
            guard let state = s[id], let cp = checkpoint(id: id, ctx: ctx) else { break }
            switch state {
            case .notified(let deliveryID, _, let count):
                s[id] = .skipped(reason: .userAction)
                fx.append(.dismiss(deliveryID: deliveryID))
                fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                fx.append(.cancelWakeup(key: WakeupKey.escalate(id)))
                fx.append(.persist(record(cp: cp, kind: "skipped",
                                          before: "notified", after: "skipped",
                                          reason: SkipReason.userAction.rawValue,
                                          ctx: ctx, snoozeCount: count)))
            case .escalated(let windowID, _, _):
                s[id] = .skipped(reason: .longPressExit)
                fx.append(.dismissFullScreen(windowID: windowID))
                fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                fx.append(.persist(record(cp: cp, kind: "skipped",
                                          before: "escalated", after: "skipped",
                                          reason: SkipReason.longPressExit.rawValue,
                                          ctx: ctx)))
                fx.append(.noteLongPressSkip)
                if ctx.consecutiveLongPressSkips + 1 >= ReminderConstants.longPressSkipDegradeThreshold {
                    let until = cp.localDate.nextDay(in: ctx.calendar).startOfDay(in: ctx.calendar)
                    fx.append(.setStrictDegraded(until: until))
                }
            case .snoozed:
                s[id] = .skipped(reason: .userAction)
                fx.append(.cancelWakeup(key: WakeupKey.snooze(id)))
                fx.append(.persist(record(cp: cp, kind: "skipped",
                                          before: "snoozed", after: "skipped",
                                          reason: SkipReason.userAction.rawValue, ctx: ctx)))
            default:
                break
            }
            fx.append(.refreshProgress)

        // MARK: 睡眠 / 锁屏 / 空闲 → 只终结「已到期」的非终态检查点，未来项保持不变
        //
        // 注意：**绝不能**把「当天所有非终态」一次性标成 missed。
        // 引擎在 `load` 时把当天剩余检查点全部初始化为 `.planned`，若空闲 / 锁屏 / 睡眠
        // 无差别终结，一次 15 分钟空闲就会把 08:30–18:00 全天提醒提前杀光，
        // 倒计时随即返回「今日已结束」（线上事故根因）。
        case .sleep:
            fx += expireDue(&s, reason: .sleep, ctx: ctx)
        case .lock:
            fx += expireDue(&s, reason: .lock, ctx: ctx)
        case .idleBegan:
            fx += expireDue(&s, reason: .idle, ctx: ctx)
        case .idleEnded:
            fx += expireDue(&s, reason: .idle, ctx: ctx)

        // MARK: 唤醒 / 解锁 → 同样只清理已到期项，不补发
        case .wake:
            fx += expireDue(&s, reason: ctx.interruptionReason ?? .sleep, ctx: ctx)
        case .unlock:
            fx += expireDue(&s, reason: ctx.interruptionReason ?? .lock, ctx: ctx)

        // MARK: 前台应用变化（会议白名单命中 → 撤下全屏）
        case .frontmostAppChanged(let bundleID):
            guard let bundleID = bundleID,
                  ctx.settings.quiet.meetingWhitelist.contains(bundleID) else { break }
            for (id, state) in s.sorted(by: { $0.key < $1.key }) {
                guard case .escalated(let windowID, _, _) = state else { continue }
                s[id] = .missed(reason: .meetingWhitelist)
                fx.append(.dismissFullScreen(windowID: windowID))
                fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                fx.append(.persist(record(cp: checkpoint(id: id, ctx: ctx), kind: "missed",
                                          before: "escalated", after: "missed",
                                          reason: MissReason.meetingWhitelist.rawValue, ctx: ctx)))
                fx.append(.refreshProgress)
            }

        // MARK: 暂停
        case .pauseBegan:
            for (id, state) in s.sorted(by: { $0.key < $1.key }) {
                switch state {
                case .notified(let deliveryID, _, let count):
                    s[id] = .missed(reason: .manualPause)
                    fx.append(.dismiss(deliveryID: deliveryID))
                    fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                    fx.append(.cancelWakeup(key: WakeupKey.escalate(id)))
                    fx.append(.persist(record(cp: checkpoint(id: id, ctx: ctx), kind: "missed",
                                              before: "notified", after: "missed",
                                              reason: MissReason.manualPause.rawValue,
                                              ctx: ctx, snoozeCount: count)))
                case .escalated(let windowID, _, _):
                    s[id] = .missed(reason: .manualPause)
                    fx.append(.dismissFullScreen(windowID: windowID))
                    fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                    fx.append(.persist(record(cp: checkpoint(id: id, ctx: ctx), kind: "missed",
                                              before: "escalated", after: "missed",
                                              reason: MissReason.manualPause.rawValue, ctx: ctx)))
                case .snoozed:
                    s[id] = .missed(reason: .manualPause)
                    fx.append(.cancelWakeup(key: WakeupKey.snooze(id)))
                    fx.append(.persist(record(cp: checkpoint(id: id, ctx: ctx), kind: "missed",
                                              before: "snoozed", after: "missed",
                                              reason: MissReason.manualPause.rawValue, ctx: ctx)))
                default:
                    break
                }
            }
            fx.append(.refreshProgress)

        case .pauseEnded:
            // 暂停结束不补发暂停期间的检查点（它们已由静默链记为 Missed）
            break

        // MARK: 严格模式开关
        case .strictModeChanged(let enabled):
            if !enabled {
                for (id, state) in s.sorted(by: { $0.key < $1.key }) {
                    guard case .escalated(let windowID, _, _) = state else { continue }
                    s[id] = .skipped(reason: .strictDegraded)
                    fx.append(.dismissFullScreen(windowID: windowID))
                    fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                    fx.append(.persist(record(cp: checkpoint(id: id, ctx: ctx), kind: "skipped",
                                              before: "escalated", after: "skipped",
                                              reason: SkipReason.strictDegraded.rawValue, ctx: ctx)))
                }
            }
            fx.append(.refreshProgress)

        // MARK: 设置变更（B7 / T45）
        case .settingsChanged:
            fx += realignCheckpoints(&s, ctx: ctx)

        // MARK: 通知权限变化（状态不变，由通道降级链处理）
        case .notificationAuthorizationChanged:
            fx.append(.refreshProgress)

        // MARK: 跨零点（B1）
        case .dayRollover(let newDay):
            for (id, state) in s.sorted(by: { $0.key < $1.key }) where !state.isTerminal {
                fx.append(.persist(record(cp: checkpoint(id: id, ctx: ctx), kind: "missed",
                                          before: state.kindLabel, after: "missed",
                                          reason: MissReason.dayRollover.rawValue,
                                          ctx: ctx, localDateOverride: newDay.previousDay(in: ctx.calendar))))
                switch state {
                case .notified(let deliveryID, _, _):
                    fx.append(.dismiss(deliveryID: deliveryID))
                case .escalated(let windowID, _, _):
                    fx.append(.dismissFullScreen(windowID: windowID))
                default:
                    break
                }
            }
            // 昨日状态全部清空，由 Engine 按 newDay 重建检查点
            s = [:]
            fx.append(.refreshProgress)

        // MARK: 时钟跳变（B4 / T30 / T31）
        case .clockJumped:
            fx += handleClockJump(&s, ctx: ctx)
        }

        return ReduceResult(states: s, effects: fx)
    }

    // MARK: - 单点评估（静默链 → 门控 → 投递）

    private struct Evaluation {
        let state: ReminderState
        let effects: [Effect]
    }

    private static func evaluate(cp: Checkpoint,
                                 ctx: ReduceContext,
                                 dueAt: Date,
                                 snoozeCount: Int,
                                 gateFailure: MissReason,
                                 previousLabel: String,
                                 forceResume: Bool = false) -> Evaluation {

        var fx: [Effect] = []

        // 1) 过期不补发：now > dueAt + tolerance
        if ctx.now.timeIntervalSince(dueAt) > ReminderConstants.lateToleranceSeconds {
            let reason: MissReason = ctx.interruptionReason ?? .clockJumped
            fx.append(.persist(record(cp: cp, kind: "missed",
                                      before: previousLabel, after: "missed",
                                      reason: reason.rawValue, ctx: ctx, snoozeCount: snoozeCount)))
            fx.append(.refreshProgress)
            return Evaluation(state: .missed(reason: reason), effects: fx)
        }

        // 2) 静默链（先命中先返回）
        var quiet = ctx.quietContext
        quiet.taskID = cp.taskID
        quiet.checkpointMinute = cp.minuteOfDay(in: ctx.calendar)
        if let reason = QuietPolicy(rules: ctx.quietRules).firstSuppress(quiet) {
            fx.append(.persist(record(cp: cp, kind: "missed",
                                      before: previousLabel, after: "missed",
                                      reason: reason.rawValue, ctx: ctx, snoozeCount: snoozeCount)))
            fx.append(.refreshProgress)
            return Evaluation(state: .missed(reason: reason), effects: fx)
        }

        // 3) 进度门控
        let policy = self.policy(for: cp, ctx: ctx)
        let goal = ctx.settings.goal.dailyGoalMl
        var expectedMl: Int? = nil
        var shortfallMl: Int? = nil

        if policy.requiresShortfallGate {
            let expected = ExpectedIntakeCalculator.expected(at: ctx.now, goalMl: goal,
                                                             schedule: ctx.schedule, calendar: ctx.calendar)
            let shortfall = ExpectedIntakeCalculator.shortfall(expectedMl: expected, drankMl: ctx.drankMl)
            expectedMl = expected
            shortfallMl = shortfall
            if ShortfallGate.evaluate(shortfallMl: shortfall, goalMl: goal) == .suppressed {
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: previousLabel, after: "missed",
                                          reason: gateFailure.rawValue,
                                          ctx: ctx,
                                          expected: expected, shortfall: shortfall,
                                          snoozeCount: snoozeCount)))
                fx.append(.refreshProgress)
                return Evaluation(state: .missed(reason: gateFailure), effects: fx)
            }
        }

        // 4) 投递
        let taskContext = TaskContext(
            now: ctx.now,
            schedule: ctx.schedule,
            settings: ctx.settings,
            calendar: ctx.calendar,
            drankMl: ctx.drankMl,
            expectedMl: expectedMl ?? 0,
            shortfallMl: shortfallMl ?? 0,
            isSnoozeResume: snoozeCount > 0 || forceResume
        )

        let copy: NotificationCopy
        if let provider = ctx.copyProvider {
            copy = provider(cp, taskContext)
        } else {
            copy = WaterCopy.make(kind: cp.kind,
                                  expectedMl: expectedMl ?? 0,
                                  drankMl: ctx.drankMl,
                                  shortfallMl: shortfallMl ?? 0,
                                  goalMl: goal,
                                  isSnoozeResume: taskContext.isSnoozeResume)
        }

        let deliveryID = "dlv-\(cp.id)-\(Int(ctx.now.timeIntervalSince1970))"
        let actions: [DeliveryAction] = cp.taskID == TaskIDs.water ? [.log250, .snooze, .skip] : [.snooze, .skip]

        let delivery = Delivery(
            id: deliveryID,
            kind: .systemNotification,
            taskID: cp.taskID,
            checkpointID: cp.id,
            title: copy.title,
            body: copy.body,
            secondaryLine: copy.secondaryLine,
            expectedMl: expectedMl,
            drankMl: cp.taskID == TaskIDs.water ? ctx.drankMl : nil,
            shortfallMl: shortfallMl,
            goalMl: cp.taskID == TaskIDs.water ? goal : nil,
            soundEnabled: ctx.settings.reminder.soundEnabled,
            actions: actions,
            createdAt: ctx.now,
            isSnoozeResume: taskContext.isSnoozeResume
        )

        fx.append(.present(delivery))
        fx.append(.scheduleWakeup(
            at: ctx.now.addingTimeInterval(TimeInterval(ReminderConstants.responseWindowMinutes * 60)),
            key: WakeupKey.window(cp.id)
        ))
        let wantsStrongPopup = policy.strongPopup && ctx.settings.reminder.strongPopupsEnabled
        let wantsLegacyEscalation = ctx.settings.strictMode && policy.allowsEscalation
        var strongThrottled = false
        if wantsStrongPopup, let last = ctx.lastStrongPopupAt {
            let minutes = max(20, min(45, ctx.settings.reminder.strongPopupMinIntervalMinutes))
            strongThrottled = ctx.now.timeIntervalSince(last) < TimeInterval(minutes * 60)
        }
        if (wantsStrongPopup && !strongThrottled) || wantsLegacyEscalation,
           !ctx.settings.isStrictDegraded(at: ctx.now) {
            fx.append(.scheduleWakeup(
                at: ctx.now.addingTimeInterval(TimeInterval(max(0, ctx.settings.reminder.escalationDelaySeconds))),
                key: WakeupKey.escalate(cp.id)
            ))
        }
        fx.append(.persist(record(cp: cp, kind: "notified",
                                  before: previousLabel, after: "notified",
                                  ctx: ctx, expected: expectedMl, shortfall: shortfallMl,
                                  snoozeCount: snoozeCount)))
        fx.append(.refreshProgress)

        return Evaluation(
            state: .notified(deliveryID: deliveryID, notifiedAt: ctx.now, snoozeCount: snoozeCount),
            effects: fx
        )
    }

    // MARK: - 批量终结（只终结已到期项）

    /// 终结「已到期且尚未终结」的检查点（`due <= ctx.now`），供
    /// `.sleep` / `.lock` / `.idleBegan` / `.idleEnded` / `.wake` / `.unlock` 共用。
    ///
    /// 到期时刻的判定：
    /// - `.planned` / `.preNotice` → `cp.at`（尚未到点 → **保持原状态**）
    /// - `.notified` / `.escalated` → `cp.at`（这两个状态只可能在到点后被投递，必然已到期）
    /// - `.snoozed` → `until`（`until > ctx.now` 的未来稍后 → **保持 `.snoozed`**）
    ///
    /// 这是「空闲 / 锁屏 / 睡眠不会把当天剩余提醒提前清空」的结构保证：
    /// 未来检查点保持原状态，由 `reconcileWakeups` 继续排期。
    ///
    /// - Parameters:
    ///   - s: 待更新的状态表（原地修改）
    ///   - reason: 记入 `missed(reason:)` 与事件日志的原因
    ///   - ctx: reducer 上下文（提供 `now` 与检查点表）
    /// - Returns: 需要执行的副作用（dismiss / cancelWakeup / persist / refreshProgress）
    private static func expireDue(_ s: inout [String: ReminderState],
                                 reason: MissReason,
                                 ctx: ReduceContext) -> [Effect] {
        var fx: [Effect] = []
        for (id, state) in s.sorted(by: { $0.key < $1.key }) where !state.isTerminal {
            guard let cp = checkpoint(id: id, ctx: ctx) else { continue }
            let due: Date
            switch state {
            case .snoozed(let until, _, _): due = until
            default: due = cp.at
            }
            // 尚未到期：保持原状态（这是本函数与旧 `expireAll` 的关键差异）
            guard due <= ctx.now else { continue }

            s[id] = .missed(reason: reason)
            switch state {
            case .notified(let deliveryID, _, let count):
                fx.append(.dismiss(deliveryID: deliveryID))
                fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                fx.append(.cancelWakeup(key: WakeupKey.escalate(id)))
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: state.kindLabel, after: "missed",
                                          reason: reason.rawValue, ctx: ctx, snoozeCount: count)))
            case .escalated(let windowID, _, _):
                fx.append(.dismissFullScreen(windowID: windowID))
                fx.append(.cancelWakeup(key: WakeupKey.window(id)))
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: state.kindLabel, after: "missed",
                                          reason: reason.rawValue, ctx: ctx)))
            case .snoozed(_, let count, _):
                fx.append(.cancelWakeup(key: WakeupKey.snooze(id)))
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: state.kindLabel, after: "missed",
                                          reason: reason.rawValue, ctx: ctx, snoozeCount: count)))
            default:
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: state.kindLabel, after: "missed",
                                          reason: reason.rawValue, ctx: ctx)))
            }
        }
        if !fx.isEmpty { fx.append(.refreshProgress) }
        return fx
    }

    // MARK: - 设置变更后重排当日检查点（B7）

    private static func realignCheckpoints(_ s: inout [String: ReminderState],
                                           ctx: ReduceContext) -> [Effect] {
        var fx: [Effect] = []
        let newIDs = Set(ctx.checkpoints.map { $0.id })

        // ① 已终结的保留；消失的非终态 → missed(.scheduleChanged)
        for (id, state) in s.sorted(by: { $0.key < $1.key }) where !newIDs.contains(id) {
            if state.isTerminal { continue }
            s[id] = .missed(reason: .scheduleChanged)
            switch state {
            case .notified(let deliveryID, _, _):
                fx.append(.dismiss(deliveryID: deliveryID))
            case .escalated(let windowID, _, _):
                fx.append(.dismissFullScreen(windowID: windowID))
            default:
                break
            }
            fx.append(.persist(record(cp: checkpoint(id: id, ctx: ctx), kind: "missed",
                                      before: state.kindLabel, after: "missed",
                                      reason: MissReason.scheduleChanged.rawValue, ctx: ctx)))
        }

        // ② 新增：at > now → planned；at ≤ now → 直接 missed(.gateSuppressed)（不追溯补发）
        for cp in ctx.checkpoints where s[cp.id] == nil {
            if cp.at > ctx.now {
                s[cp.id] = .planned
            } else {
                s[cp.id] = .missed(reason: .gateSuppressed)
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: "planned", after: "missed",
                                          reason: MissReason.gateSuppressed.rawValue, ctx: ctx)))
            }
        }

        fx.append(.refreshProgress)
        return fx
    }

    // MARK: - 时钟跳变（B4）

    private static func handleClockJump(_ s: inout [String: ReminderState],
                                        ctx: ReduceContext) -> [Effect] {
        var fx: [Effect] = []

        // 收集「已到期但尚未终结」的检查点（回拨不会命中这里，因此已终结项天然幂等）
        var due: [(id: String, cp: Checkpoint, at: Date, state: ReminderState)] = []
        for (id, state) in s {
            guard !state.isTerminal, let cp = checkpoint(id: id, ctx: ctx) else { continue }
            let at: Date
            switch state {
            case .snoozed(let until, _, _): at = until
            default: at = cp.at
            }
            if at <= ctx.now {
                due.append((id, cp, at, state))
            }
        }
        due.sort { $0.at < $1.at }
        guard !due.isEmpty else { return [] }

        // 只对「最近一个」正常评估，其余记 missed(.clockJumped)
        let latest = due.last!
        for item in due.dropLast() {
            s[item.id] = .missed(reason: .clockJumped)
            switch item.state {
            case .notified(let deliveryID, _, _):
                fx.append(.dismiss(deliveryID: deliveryID))
            case .escalated(let windowID, _, _):
                fx.append(.dismissFullScreen(windowID: windowID))
            default:
                break
            }
            fx.append(.persist(record(cp: item.cp, kind: "missed",
                                      before: item.state.kindLabel, after: "missed",
                                      reason: MissReason.clockJumped.rawValue, ctx: ctx)))
        }

        switch latest.state {
        case .snoozed(_, let count, _):
            let result = evaluate(cp: latest.cp, ctx: ctx, dueAt: ctx.now,
                                  snoozeCount: count, gateFailure: .snoozeGate,
                                  previousLabel: "snoozed", forceResume: true)
            s[latest.id] = result.state
            fx += result.effects
        case .planned, .preNotice:
            let result = evaluate(cp: latest.cp, ctx: ctx, dueAt: ctx.now,
                                  snoozeCount: 0, gateFailure: .gateSuppressed,
                                  previousLabel: latest.state.kindLabel)
            s[latest.id] = result.state
            fx += result.effects
        default:
            // 已通知/已升级：不做任何事（幂等，T31）
            break
        }

        fx.append(.refreshProgress)
        return fx
    }

    // MARK: - 辅助

    private static func checkpoint(id: String, ctx: ReduceContext) -> Checkpoint? {
        ctx.checkpoints.first { $0.id == id }
    }

    private static func policy(for cp: Checkpoint, ctx: ReduceContext) -> CheckpointPolicy {
        ctx.policies[cp.taskID] ?? .water
    }

    private static func record(cp: Checkpoint?,
                               kind: String,
                               before: String?,
                               after: String?,
                               reason: String? = nil,
                               ctx: ReduceContext,
                               expected: Int? = nil,
                               shortfall: Int? = nil,
                               snoozeCount: Int? = nil,
                               localDateOverride: LocalDate? = nil) -> EventRecord {
        let localDate = localDateOverride
            ?? cp?.localDate
            ?? LocalDate(date: ctx.now, calendar: ctx.calendar)
        return EventRecord(
            checkpointID: cp?.id,
            taskID: cp?.taskID ?? TaskIDs.system,
            kind: kind,
            stateBefore: before,
            stateAfter: after,
            reason: reason,
            localDate: localDate,
            occurredAtUTC: ctx.now,
            expectedMl: expected,
            drankMl: cp?.taskID == TaskIDs.water ? ctx.drankMl : nil,
            shortfallMl: shortfall,
            snoozeCount: snoozeCount
        )
    }
}
