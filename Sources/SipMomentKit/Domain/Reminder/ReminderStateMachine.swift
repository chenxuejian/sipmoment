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
    /// v2：最近一次全屏强弹窗时间（兼容字段；当 `lastStrongPopupAtByTask` 为空时作为全局兜底）
    public var lastStrongPopupAt: Date?
    /// 每个任务最近一次全屏强弹窗时间：最小间隔按任务独立计算，避免喝水提醒长期独占
    public var lastStrongPopupAtByTask: [TaskID: Date]
    /// v2.12：最近一次合并展示（聚合全屏）时间，用于合并提醒最小间隔
    public var lastFullScreenPopupAt: Date?
    /// v3.0：当日已消耗的注意力预算（专注策略开启时用于全局全屏冷却 / 日上限 / 通知降级）
    public var attentionBudget: AttentionBudget
    /// 开发 / 测试预览：强弹窗不计入每日配额（不受 `strictDailyCap` 拦截），
    /// 写入的 `escalated` 事件带 `DevPreview.escalatedEventReason` 标记。正式环境恒为 false。
    public var devPreview: Bool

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
                lastStrongPopupAt: Date? = nil,
                lastStrongPopupAtByTask: [TaskID: Date] = [:],
                lastFullScreenPopupAt: Date? = nil,
                attentionBudget: AttentionBudget = AttentionBudget(),
                devPreview: Bool = false) {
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
        self.lastStrongPopupAtByTask = lastStrongPopupAtByTask
        self.lastFullScreenPopupAt = lastFullScreenPopupAt
        self.attentionBudget = attentionBudget
        self.devPreview = devPreview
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
                // v3.3 弹窗档期保活：等待下一个全局弹窗档期的强弹窗候选不判 missed，
                // 保持 notified 到档期结束（由升级路径合并展示）。若到档期结束仍未升级
                // （如被每日上限拦下），窗口唤醒会再次触发并走正常 missed 路径。
                if !deliveryID.hasPrefix(Self.badgeDeliveryPrefix),
                   strongPopupAllowed(for: cp, ctx: ctx),
                   ReminderStateMachine.fullScreenPopupKeepAliveActive(
                       lastFullScreenPopupAt: ctx.lastFullScreenPopupAt, ctx: ctx) {
                    break
                }
                s[id] = .missed(reason: .responseWindow)
                fx.append(.dismiss(deliveryID: deliveryID))
                fx.append(.cancelWakeup(key: WakeupKey.escalate(id)))
                fx.append(.persist(record(cp: cp, kind: "missed",
                                          before: "notified", after: "missed",
                                          reason: MissReason.responseWindow.rawValue,
                                          ctx: ctx, snoozeCount: count)))
                fx.append(.refreshProgress)
            case .escalated(let windowID, _, let unlockableAt):
                // 保活：全屏响应窗口 = 解锁时刻 + 10 分钟。进程重启后状态从事件表重建，
                // unlockableAt 可能是过去的时刻（重建值 = 事件时间 + 10 秒），此时唤醒
                // 立即到期；若用户仍在全屏前，不能把「正在展示的提醒」误判为错过。
                // 未到响应窗口 → 保持 escalated（引擎会按 unlockableAt 重排窗口唤醒）。
                let deadline = unlockableAt.addingTimeInterval(
                    TimeInterval(ReminderConstants.responseWindowMinutes * 60))
                if ctx.now < deadline { break }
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
                  // v3.0：角标降级投递（deliveryID 以 badge- 开头）不参与全屏升级
                  !deliveryID.hasPrefix(Self.badgeDeliveryPrefix),
                  let cp = checkpoint(id: id, ctx: ctx) else { break }

            // v3.3 全局弹窗档期：任意全屏弹窗（单项或合并）之后的最小间隔内不弹（与引擎 reconcileWakeups 顺延语义一致）。
            // 到点但仍在节流期内 → 保持 notified，由引擎重排升级唤醒到节流结束（不弹、不丢弃）。
            if strongPopupAllowed(for: cp, ctx: ctx),
               ReminderStateMachine.fullScreenPopupSpacingRemaining(lastFullScreenPopupAt: ctx.lastFullScreenPopupAt, ctx: ctx) != nil {
                break
            }

            // 已有其他提醒正在全屏展示：不抢占（保持 notified，由响应窗口兜底），
            // 避免第二条提醒把用户正在看的全屏直接替换掉。
            let hasActiveFullScreen = s.values.contains { state in
                if case .escalated = state { return true }
                return false
            }
            if hasActiveFullScreen { break }

            // 公平仲裁：同一时刻多条提醒都已到升级期限时，优先给「最久没有弹过全屏」的任务；
            // 避免每 30 分钟一次的喝水提醒长期占满同任务最小间隔，护眼/起身/提肛等永远弹不出来。
            guard escalationWinner(triggerID: id, states: s, ctx: ctx) == id else { break }

            let policy = self.policy(for: cp, ctx: ctx)
            let strongAllowed = strongPopupAllowed(for: cp, ctx: ctx)
            let legacyAllowed = policy.allowsEscalation && ReminderRouter.allowsLegacyEscalation(taskID: cp.taskID, settings: ctx.settings)
            guard strongAllowed || legacyAllowed else { break }

            // v3.0 专注策略：软免打扰只屏蔽全屏、保留轻提示；硬免打扰已由静默链在评估入口拦截。
            if ctx.settings.reminder.focusPolicy.enabled {
                if ReminderRouter.activeDNDWindow(at: ctx.now, settings: ctx.settings, calendar: ctx.calendar)?.mode == .soft {
                    fx.append(.persist(record(cp: cp, kind: "scheduledDND",
                                              before: "notified", after: "notified",
                                              reason: "soft", ctx: ctx, snoozeCount: count)))
                    break
                }
                // 全局注意力预算：跨任务全屏冷却 + 全屏日上限（与 strictDailyCap 取小）
                var budget = ctx.attentionBudget
                // 协调器会按「弹窗次数」注入（聚合组只计 1 次）；未注入预算的测试上下文回落旧计数
                if budget.fullScreenCount == 0 { budget.fullScreenCount = ctx.strictEscalationsToday }
                if budget.lastFullScreenAt == nil { budget.lastFullScreenAt = ctx.lastStrongPopupAt }
                if case .denied(let denial) = budget.fullScreenDecision(settings: ctx.settings, now: ctx.now) {
                    fx.append(.persist(record(cp: cp, kind: "focusBudget",
                                              before: "notified", after: "notified",
                                              reason: denial.eventReason, ctx: ctx, snoozeCount: count)))
                    break
                }
            }

            // 每日上限：达到后降级为普通通知（不记 Missed，因为它确实被通知了）
            // 开发预览（ctx.devPreview）下测试弹窗不计入每日配额，不受上限拦截。
            if !ctx.devPreview, ctx.strictEscalationsToday >= ctx.settings.reminder.strictDailyCap {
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

            // v2.12 融合提醒：收集同窗口、同状态、允许强弹窗的已通知候选，合并为一组。
            // 组内全部置为 escalated，只发一个聚合 FullScreenRequest（避免每隔几分钟弹一次全屏）。
            // v3.5 汇总弹窗模式：忽略合并窗口，把全部「已通知 + 允许强弹窗」的候选集中为一组，
            // 一次弹窗逐项呈现标题、内容与操作按钮；单独提醒模式保持原有合并窗口语义。
            let group: MergeGroup
            if ctx.settings.reminder.presentationMode == .digest {
                group = Self.digestCandidates(triggerID: id, states: s, ctx: ctx)
                    ?? MergeGroup(items: [cp])
            } else {
                group = Self.mergeCandidates(triggerID: id, states: s, ctx: ctx)
                    ?? MergeGroup(items: [cp])
            }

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
            // 聚合列表条目（仅合并组含多项时非空；单项组保持原有单提醒 UI）
            let mergedItems = group.items.count > 1 ? Self.mergedItems(for: group, ctx: ctx) : []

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
                    quickAddMlOptions: quickOptions,
                    mergedItems: mergedItems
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
                    quickAddMlOptions: quickOptions,
                    mergedItems: mergedItems
                )
            }
            fx.append(.presentFullScreen(request))
            fx.append(.noteStrictEscalation(taskID: cp.taskID))

            // 组内全部检查点置为 escalated，并各自登记事件（主任务用 trigger 的 snoozeCount）
            for member in group.items {
                s[member.id] = .escalated(windowID: windowID, shownAt: ctx.now, unlockableAt: unlockableAt)
                fx.append(.persist(record(cp: member, kind: "escalated",
                                          before: "notified", after: "escalated",
                                          reason: ctx.devPreview ? DevPreview.escalatedEventReason : nil,
                                          ctx: ctx,
                                          snoozeCount: member.id == id ? count : nil)))
            }

            fx.append(.cancelWakeup(key: WakeupKey.window(id)))
            // 全屏也需要一个响应窗口（解锁后 10 分钟）
            fx.append(.scheduleWakeup(
                at: unlockableAt.addingTimeInterval(TimeInterval(ReminderConstants.responseWindowMinutes * 60)),
                key: WakeupKey.window(id)
            ))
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

        // 2.5) v3.0 专注策略：T0「仅记录」层级不投递任何界面，直接记事件（不计入 missed 打扰）
        let focusEnabled = ctx.settings.reminder.focusPolicy.enabled
        let requestedTier = ReminderRouter.tier(for: cp.taskID, settings: ctx.settings)
        if focusEnabled && requestedTier == .silent {
            fx.append(.persist(record(cp: cp, kind: "missed",
                                      before: previousLabel, after: "missed",
                                      reason: MissReason.focusSilent.rawValue,
                                      ctx: ctx, snoozeCount: snoozeCount)))
            fx.append(.refreshProgress)
            return Evaluation(state: .missed(reason: .focusSilent), effects: fx)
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

        // v3.0：专注策略开启时按分层投递；通知预算不足 / T1 角标层级 → 降级为角标（不丢弃）
        var deliveryKind: DeliveryKind = .systemNotification
        var notifiedReason: String? = nil
        var allowEscalationPath = true
        if focusEnabled {
            switch requestedTier {
            case .badge:
                deliveryKind = .badge
                notifiedReason = "badge"
                allowEscalationPath = false
            case .notification, .fullScreen:
                var budget = ctx.attentionBudget
                if case .denied(let denial) = budget.notificationDecision(settings: ctx.settings, now: ctx.now) {
                    deliveryKind = .badge
                    notifiedReason = "badge"
                    allowEscalationPath = false
                    fx.append(.persist(record(cp: cp, kind: "focusBudget",
                                              before: previousLabel, after: previousLabel,
                                              reason: denial.eventReason, ctx: ctx, snoozeCount: snoozeCount)))
                }
            case .silent:
                break // 已在 2.5 提前返回
            }
        }

        let deliveryID = deliveryKind == .badge
            ? "\(Self.badgeDeliveryPrefix)\(cp.id)-\(Int(ctx.now.timeIntervalSince1970))"
            : "dlv-\(cp.id)-\(Int(ctx.now.timeIntervalSince1970))"
        let actions: [DeliveryAction] = cp.taskID == TaskIDs.water ? [.log250, .snooze, .skip] : [.snooze, .skip]
        let isBadge = deliveryKind == .badge

        let delivery = Delivery(
            id: deliveryID,
            kind: deliveryKind,
            taskID: cp.taskID,
            checkpointID: cp.id,
            title: copy.title,
            body: copy.body,
            secondaryLine: isBadge ? nil : copy.secondaryLine,
            expectedMl: expectedMl,
            drankMl: cp.taskID == TaskIDs.water ? ctx.drankMl : nil,
            shortfallMl: shortfallMl,
            goalMl: cp.taskID == TaskIDs.water ? goal : nil,
            soundEnabled: isBadge ? false : ctx.settings.reminder.soundEnabled,
            actions: isBadge ? [] : actions,
            createdAt: ctx.now,
            isSnoozeResume: taskContext.isSnoozeResume
        )

        fx.append(.present(delivery))
        fx.append(.scheduleWakeup(
            at: ctx.now.addingTimeInterval(TimeInterval(ReminderConstants.responseWindowMinutes * 60)),
            key: WakeupKey.window(cp.id)
        ))
        let wantsStrongPopup = strongPopupAllowed(for: cp, ctx: ctx)
        let wantsLegacyEscalation = policy.allowsEscalation && ReminderRouter.allowsLegacyEscalation(taskID: cp.taskID, settings: ctx.settings)
        if allowEscalationPath,
           (wantsStrongPopup || wantsLegacyEscalation),
           !ctx.settings.isStrictDegraded(at: ctx.now) {
            // 升级时刻：默认「通知 + 升级延迟」；若该任务仍在最小间隔内，则顺延到间隔结束，
            // 但必须落在响应窗口（通知后 10 分钟）内，否则本轮不排升级（避免过期期限空转）。
            let delay = TimeInterval(max(0, ctx.settings.reminder.escalationDelaySeconds))
            let throttleRemaining = wantsStrongPopup
                ? (strongPopupThrottleRemaining(for: cp.taskID, ctx: ctx) ?? 0)
                : 0
            let escalateAt = ctx.now.addingTimeInterval(delay + throttleRemaining)
            let responseDeadline = ctx.now.addingTimeInterval(TimeInterval(ReminderConstants.responseWindowMinutes * 60))
            if escalateAt < responseDeadline {
                fx.append(.scheduleWakeup(at: escalateAt, key: WakeupKey.escalate(cp.id)))
            }
        }
        fx.append(.persist(record(cp: cp, kind: "notified",
                                  before: previousLabel, after: "notified",
                                  reason: notifiedReason,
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

    // MARK: - 强弹窗最小间隔与公平仲裁

    /// 同一任务两次全屏强弹窗之间的最小间隔（秒）。
    public static func strongPopupIntervalSeconds(_ settings: AppSettings) -> TimeInterval {
        TimeInterval(max(20, min(45, settings.reminder.strongPopupMinIntervalMinutes)) * 60)
    }

    /// 该任务最近一次全屏强弹窗时间。
    /// 生产路径使用按任务统计的 `lastStrongPopupAtByTask`；当映射为空（测试 / 兼容）时回落全局 `lastStrongPopupAt`。
    public static func lastStrongPopupDate(for taskID: TaskID, ctx: ReduceContext) -> Date? {
        if let perTask = ctx.lastStrongPopupAtByTask[taskID] { return perTask }
        if ctx.lastStrongPopupAtByTask.isEmpty { return ctx.lastStrongPopupAt }
        return nil
    }

    /// 该任务距离下一次允许全屏强弹窗还需等待的秒数；已允许或从未弹过返回 nil。
    public static func strongPopupThrottleRemaining(for taskID: TaskID, ctx: ReduceContext) -> TimeInterval? {
        guard let last = lastStrongPopupDate(for: taskID, ctx: ctx) else { return nil }
        let interval = strongPopupIntervalSeconds(ctx.settings)
        let remaining = interval - ctx.now.timeIntervalSince(last)
        // 允许 1 秒时钟误差，避免排期刚好到点时被误判为仍在限流窗口内
        return remaining > 1.0 ? remaining : nil
    }

    // MARK: - 全局弹窗档期（v3.3）

    /// 任意两次全屏强弹窗（单项或合并）之间的最小间隔（秒）。
    public static func fullScreenPopupSpacingSeconds(_ settings: AppSettings) -> TimeInterval {
        TimeInterval(max(10, min(120, settings.reminder.mergeMinIntervalMinutes)) * 60)
    }

    /// 距离下一个允许全屏弹窗的档期还需等待的秒数；已到档期或从未弹过返回 nil。
    public static func fullScreenPopupSpacingRemaining(lastFullScreenPopupAt: Date?, ctx: ReduceContext) -> TimeInterval? {
        guard let last = lastFullScreenPopupAt else { return nil }
        let interval = fullScreenPopupSpacingSeconds(ctx.settings)
        let remaining = interval - ctx.now.timeIntervalSince(last)
        return remaining > 1.0 ? remaining : nil
    }

    /// v3.3 档期保活缓冲（秒）：档期结束后短暂宽限，保证「档期结束的升级唤醒」
    /// 先于「保活窗口唤醒」执行（进程休眠唤醒两者同批触发时也不会误判 missed）。
    public static let fullScreenPopupKeepAliveGrace: TimeInterval = 120

    /// 强弹窗候选是否处于「档期保活」窗口内（档期内 + 档期后缓冲期）。
    public static func fullScreenPopupKeepAliveActive(lastFullScreenPopupAt: Date?, ctx: ReduceContext) -> Bool {
        guard let last = lastFullScreenPopupAt else { return false }
        let horizon = fullScreenPopupSpacingSeconds(ctx.settings) + fullScreenPopupKeepAliveGrace
        return ctx.now.timeIntervalSince(last) < horizon
    }

    /// 收集与 `triggerID` 同窗口、同状态、允许强弹窗的已通知候选，合并为一组。
    ///
    /// 返回的 `MergeGroup` 已按 `mergePriority` 降序、`at` 升序排列，`items[0]` 为主任务。
    /// 窗口为 `settings.reminder.mergeWindowMinutes` 分钟；`mergeEnabled` 关闭或窗口内
    /// 只有触发项本身时返回单元素组（保持原有单项升级行为）。
    ///
    /// 窗口内候选不足 `mergeMaxItems` 时，从窗口外补齐（同状态、允许强弹窗、按优先级降序）：
    /// 对齐 `MergePlanner`「超量降级不丢弃」的设计——宁可多合并展示，
    /// 也不让溢出提醒滞留 notified 后被响应窗口静默判 missed。
    public static func mergeCandidates(triggerID: String,
                                       states: [String: ReminderState],
                                       ctx: ReduceContext) -> MergeGroup? {
        guard let triggerCP = checkpoint(id: triggerID, ctx: ctx),
              case .notified = states[triggerID] ?? .planned else { return nil }
        let reminder = ctx.settings.reminder
        guard reminder.mergeEnabled else {
            // 合并关闭：只升级触发项本身（保持原有行为）
            return MergeGroup(items: [triggerCP])
        }

        let window = TimeInterval(max(0, reminder.mergeWindowMinutes) * 60)
        let limit = max(1, reminder.mergeMaxItems)

        // 收集所有「允许强弹窗」的已通知候选（先不看窗口）
        var allCandidates: [MergeCandidate] = []
        var seen = Set<String>()
        for (cid, state) in states {
            guard case .notified = state,
                  let cp = checkpoint(id: cid, ctx: ctx) else { continue }
            guard seen.insert(cid).inserted else { continue }
            let pol = policy(for: cp, ctx: ctx)
            let strong = strongPopupAllowed(for: cp, ctx: ctx)
            let legacy = pol.allowsEscalation && ReminderRouter.allowsLegacyEscalation(taskID: cp.taskID, settings: ctx.settings)
            guard strong || legacy else { continue }
            allCandidates.append(MergeCandidate(checkpoint: cp, state: state, mergePriority: pol.mergePriority))
        }
        guard !allCandidates.isEmpty else { return nil }

        // 窗口内候选（与触发项 |Δat| ≤ window 且同状态）
        var inWindow: [MergeCandidate] = []
        var outWindow: [MergeCandidate] = []
        for cand in allCandidates {
            let delta = abs(cand.checkpoint.at.timeIntervalSince(triggerCP.at))
            if delta <= window && cand.state.mergeKind == (states[triggerID]!.mergeKind) {
                inWindow.append(cand)
            } else {
                outWindow.append(cand)
            }
        }
        guard !inWindow.isEmpty else { return nil }

        // 组内按 mergePriority 降序、at 升序排列
        inWindow.sort {
            if $0.mergePriority != $1.mergePriority { return $0.mergePriority > $1.mergePriority }
            if $0.checkpoint.at != $1.checkpoint.at { return $0.checkpoint.at < $1.checkpoint.at }
            return $0.checkpoint.id < $1.checkpoint.id
        }

        // 窗口内候选不足 mergeMaxItems 时，从窗口外补齐（同状态、允许强弹窗、按优先级降序）
        if inWindow.count < limit {
            outWindow.sort {
                if $0.mergePriority != $1.mergePriority { return $0.mergePriority > $1.mergePriority }
                if $0.checkpoint.at != $1.checkpoint.at { return $0.checkpoint.at < $1.checkpoint.at }
                return $0.checkpoint.id < $1.checkpoint.id
            }
            for cand in outWindow {
                if inWindow.count >= limit { break }
                inWindow.append(cand)
            }
        }

        let chosen = Array(inWindow.prefix(limit))
        return MergeGroup(items: chosen.map(\.checkpoint))
    }

    /// v3.5 汇总弹窗候选：全部「已通知且允许强弹窗」的检查点（不受合并窗口限制），
    /// 按 mergePriority 降序、at 升序排列，最多 `mergeMaxItems` 项；触发项必定在组内。
    /// 用于「汇总弹窗提醒」模式：一次弹窗集中展示所有待处理提醒。
    public static func digestCandidates(triggerID: String,
                                        states: [String: ReminderState],
                                        ctx: ReduceContext) -> MergeGroup? {
        guard let triggerCP = checkpoint(id: triggerID, ctx: ctx),
              case .notified = states[triggerID] ?? .planned else { return nil }
        let limit = max(1, ctx.settings.reminder.mergeMaxItems)

        var candidates: [MergeCandidate] = []
        for (cid, state) in states {
            guard case .notified = state,
                  let cp = checkpoint(id: cid, ctx: ctx) else { continue }
            let pol = policy(for: cp, ctx: ctx)
            let strong = strongPopupAllowed(for: cp, ctx: ctx)
            let legacy = pol.allowsEscalation && ReminderRouter.allowsLegacyEscalation(taskID: cp.taskID, settings: ctx.settings)
            guard strong || legacy else { continue }
            candidates.append(MergeCandidate(checkpoint: cp, state: state, mergePriority: pol.mergePriority))
        }
        guard !candidates.isEmpty else { return nil }

        candidates.sort {
            if $0.mergePriority != $1.mergePriority { return $0.mergePriority > $1.mergePriority }
            if $0.checkpoint.at != $1.checkpoint.at { return $0.checkpoint.at < $1.checkpoint.at }
            return $0.checkpoint.id < $1.checkpoint.id
        }
        // 触发项优先保证在组内（排序可能把它挤出 limit）
        var chosen = Array(candidates.prefix(limit))
        if !chosen.contains(where: { $0.checkpoint.id == triggerID }),
           let trigger = candidates.first(where: { $0.checkpoint.id == triggerID }) {
            chosen[chosen.count - 1] = trigger
        }
        return MergeGroup(items: chosen.map(\.checkpoint))
    }

    /// 聚合列表条目：为合并组内每个检查点构造一个 `MergedReminderItem`。
    public static func mergedItems(for group: MergeGroup, ctx: ReduceContext) -> [MergedReminderItem] {
        group.items.compactMap { cp in
            guard let pol = ctx.policies[cp.taskID] else { return nil }
            let copy = pol.fullScreenCopy
            return MergedReminderItem(
                checkpointID: cp.id,
                taskID: cp.taskID,
                allowsStrongPopup: pol.strongPopup && ctx.settings.reminder.strongPopupsEnabled,
                shouldLogWater: copy?.shouldLogWater ?? (cp.taskID == TaskIDs.water),
                confirmButtonTitle: copy?.confirmButtonTitle ?? "已完成，继续工作")
        }
    }

    /// 在同时到期的 `notified` 提醒中选出应升级的一条：
    /// 1) 最久没有弹过全屏的任务优先（从未弹过最早）→ 保证各类型提醒都能轮到；
    /// 2) 并列时按 `mergePriority` 高者优先；
    /// 3) 再按检查点 ID 稳定排序。
    /// 返回 nil 表示没有满足条件的候选（未开启 / 已降级 / 同任务限流中 / 未到期）。
    private static func escalationWinner(triggerID: String,
                                         states: [String: ReminderState],
                                         ctx: ReduceContext) -> String? {
        guard !ctx.settings.isStrictDegraded(at: ctx.now) else { return nil }
        let delay = TimeInterval(max(0, ctx.settings.reminder.escalationDelaySeconds))
        let dueTolerance: TimeInterval = 1.0
        var candidates: [(id: String, lastShown: Date, priority: Int)] = []
        for (cid, state) in states {
            guard case .notified(_, let notifiedAt, _) = state,
                  let c = checkpoint(id: cid, ctx: ctx) else { continue }
            let pol = policy(for: c, ctx: ctx)
            let strong = strongPopupAllowed(for: c, ctx: ctx)
            let legacy = pol.allowsEscalation && ReminderRouter.allowsLegacyEscalation(taskID: c.taskID, settings: ctx.settings)
            guard strong || legacy else { continue }
            // 触发本次事件的检查点视为已到期（事件语义即「升级延迟到点」）；
            // 其余候选也必须已到升级期限，避免提前抢跑。
            if cid != triggerID {
                let deadline = notifiedAt.addingTimeInterval(delay)
                guard deadline <= ctx.now.addingTimeInterval(dueTolerance) else { continue }
            }
            if strong, strongPopupThrottleRemaining(for: c.taskID, ctx: ctx) != nil { continue }
            // v2.12 融合提醒：合并最小间隔内不弹聚合全屏，节流期内所有强弹窗候选均不参与仲裁
            if strong, ReminderStateMachine.fullScreenPopupSpacingRemaining(lastFullScreenPopupAt: ctx.lastFullScreenPopupAt, ctx: ctx) != nil { continue }
            let lastShown = lastStrongPopupDate(for: c.taskID, ctx: ctx) ?? .distantPast
            candidates.append((cid, lastShown, pol.mergePriority))
        }
        return candidates.sorted { a, b in
            if a.lastShown != b.lastShown { return a.lastShown < b.lastShown }
            if a.priority != b.priority { return a.priority > b.priority }
            return a.id < b.id
        }.first?.id
    }

    // MARK: - 辅助

    /// 角标降级投递的 deliveryID 前缀：此类检查点不参与全屏升级（专注策略通知预算 / T1 层级）。
    public static let badgeDeliveryPrefix = "badge-"

    /// 该检查点当前是否允许升级为全屏强弹窗（总开关 + 专注策略的分级投递方式）。
    /// 专注策略关闭时与旧逻辑 `policy.strongPopup && strongPopupsEnabled` 完全等价。
    private static func strongPopupAllowed(for cp: Checkpoint, ctx: ReduceContext) -> Bool {
        let pol = policy(for: cp, ctx: ctx)
        return ReminderRouter.allowsFullScreen(policyStrongPopup: pol.strongPopup,
                                               taskID: cp.taskID,
                                               settings: ctx.settings)
    }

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
