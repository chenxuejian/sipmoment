import Foundation

/// 唯一持有定时逻辑的组件：把事件喂给 reducer，执行 reducer 吐出的 `Effect`。
/// 不每秒轮询：只有三类唤醒源 —— ① 检查点 / 稍后到点；② dayRollover（次日 00:00）；
/// ③ 空闲检测的 30 s 循环（在 `SleepIdleMonitor` 里，不在本类）。
@MainActor
final class ReminderEngine {

    private let clock: Clock
    private let store: ReminderStateStore
    private let calendar: Calendar
    private let log = AppLog(category: "engine")

    // MARK: 由 AppContainer 注入的接线

    /// 由 Coordinator 提供：构造 reducer 上下文（含静默快照、当日已喝、检查点、策略）。
    var contextBuilder: (() -> ReduceContext)?

    var onPresent: ((Delivery) async -> Void)?
    var onDismiss: ((DeliveryID) async -> Void)?
    var onPresentFullScreen: ((FullScreenRequest) async -> Void)?
    var onDismissFullScreen: ((WindowID) async -> Void)?
    var onRefresh: (() -> Void)?
    var onPersist: ((EventRecord) -> Void)?
    var onStrictEscalation: ((TaskID) -> Void)?
    var onLongPressSkip: (() -> Void)?
    var onStrictDegraded: ((Date) -> Void)?
    /// dayRollover 之后由容器重建当日检查点
    var onDayRollover: ((LocalDate) -> Void)?
    /// 手动暂停到点（pauseUntil 过期）后由容器刷新 UI（暂停行 / 菜单栏恢复常态）
    var onPauseEnded: (() -> Void)?
    /// v3.0：限时专注会话到点（由容器收尾并发送结束摘要）
    var onFocusSessionEnd: (() async -> Void)?

    // MARK: 内部状态

    private var wakeups: [String: Task<Void, Never>] = [:]
    private var armedDeadlines: [String: Date] = [:]
    /// 记录每个检查点已经尝试过升级的 `notifiedAt`：同一次通知最多排一次升级唤醒，
    /// 避免升级被上限 / 限流 / 互斥拦下后在过期期限上反复重排（事件风暴）。
    private var escalationAttempted: [String: Date] = [:]
    private var processing = false

    init(clock: Clock, store: ReminderStateStore, calendar: Calendar) {
        self.clock = clock
        self.store = store
        self.calendar = calendar
    }

    // MARK: 事件入口

    func handle(_ event: ReminderEvent) async {
        guard let baseContext = contextBuilder?() else { return }

        var ctx = baseContext
        if case .settingsChanged(let newSettings) = event {
            ctx.settings = newSettings
        }

        let result = ReminderStateMachine.reduce(states: store.states, event: event, ctx: ctx)
        store.replaceStates(result.states)

        // 工作时段变更：检查点集合变了，同步状态仓里的检查点列表（状态由 reducer 按 B7 对齐）
        if case .settingsChanged = event {
            store.replaceCheckpoints(ctx.checkpoints)
        }

        for effect in result.effects {
            await run(effect, ctx: ctx)
        }

        if case .dayRollover(let day) = event {
            onDayRollover?(day)
        }

        reconcileWakeups()
        log.event(event.debugName)
    }

    /// 装载当日检查点（保留已有状态，缺失的补 `.planned`）。
    func load(checkpoints: [Checkpoint], day: LocalDate) {
        store.setDay(day)
        store.replaceCheckpoints(checkpoints)
        var newStates: [String: ReminderState] = [:]
        for cp in checkpoints {
            newStates[cp.id] = store.states[cp.id] ?? .planned
        }
        store.replaceStates(newStates)
        reconcileWakeups()
    }

    func cancelAllWakeups() {
        for task in wakeups.values { task.cancel() }
        wakeups.removeAll()
        armedDeadlines.removeAll()
        escalationAttempted.removeAll()
    }

    // MARK: 副作用执行

    private func run(_ effect: Effect, ctx: ReduceContext) async {
        switch effect {
        case .present(let delivery):
            await onPresent?(delivery)
        case .dismiss(let deliveryID):
            await onDismiss?(deliveryID)
        case .presentFullScreen(let request):
            await onPresentFullScreen?(request)
        case .dismissFullScreen(let windowID):
            await onDismissFullScreen?(windowID)
        case .refreshProgress, .updateMenuBar:
            onRefresh?()
        case .persist(let record):
            onPersist?(record)
        case .noteStrictEscalation(let taskID):
            onStrictEscalation?(taskID)
        case .noteLongPressSkip:
            onLongPressSkip?()
        case .setStrictDegraded(let until):
            onStrictDegraded?(until)
        case .scheduleWakeup, .cancelWakeup, .none:
            // 排期由 reconcileWakeups 从状态统一推导（幂等，避免两处排期漂移）
            break
        }
    }

    // MARK: 排期（从状态推导，幂等）

    func reconcileWakeups() {
        guard let ctx = contextBuilder?() else { return }
        let responseWindow = TimeInterval(ReminderConstants.responseWindowMinutes * 60)
        let delay = TimeInterval(max(0, ctx.settings.reminder.escalationDelaySeconds))

        var desired: [String: Date] = [:]

        for (id, state) in store.states {
            guard let cp = store.checkpoints.first(where: { $0.id == id }) else { continue }
            switch state {
            case .planned, .preNotice:
                desired[WakeupKey.checkpoint(id)] = cp.at
                // 提前预告（默认关闭）：开启时为未到点的检查点排一个提前 60 秒的唤醒，
                // 到点发 preNoticeDue 把状态置为 preNotice（不投递、不打扰）。
                if ctx.settings.reminder.preNoticeEnabled, state == .planned,
                   cp.at > ctx.now {
                    desired[WakeupKey.preNotice(id)] = cp.at.addingTimeInterval(-60)
                }
            case .snoozed(let until, _, _):
                desired[WakeupKey.snooze(id)] = until
            case .notified(let deliveryID, let notifiedAt, _):
                desired[WakeupKey.window(id)] = notifiedAt.addingTimeInterval(responseWindow)
                // v3.0：角标降级投递（badge- 前缀）不参与全屏升级
                if deliveryID.hasPrefix(ReminderStateMachine.badgeDeliveryPrefix) { break }
                let policy = ctx.policies[cp.taskID] ?? .water
                let wantsStrong = ReminderRouter.allowsFullScreen(policyStrongPopup: policy.strongPopup,
                                                                  taskID: cp.taskID,
                                                                  settings: ctx.settings)
                let wantsLegacy = policy.allowsEscalation
                    && ReminderRouter.allowsLegacyEscalation(taskID: cp.taskID, settings: ctx.settings)
                guard (wantsStrong || wantsLegacy),
                      !ctx.settings.isStrictDegraded(at: ctx.now) else { break }
                // v3.3 弹窗档期保活：全局弹窗档期内，强弹窗候选的响应窗口唤醒顺延到
                // 档期结束之后（+90s，让升级唤醒先行），等待在下一个档期合并展示；
                // reducer 的 responseWindowElapsed 同步保活，档期后仍未升级才判 missed。
                if wantsStrong,
                   ReminderStateMachine.fullScreenPopupKeepAliveActive(
                       lastFullScreenPopupAt: ctx.lastFullScreenPopupAt, ctx: ctx) {
                    // 保活窗口 = 档期结束 + 缓冲期（升级唤醒在档期结束先行触发）
                    let alive = (ctx.lastFullScreenPopupAt ?? ctx.now)
                        .addingTimeInterval(ReminderStateMachine.fullScreenPopupSpacingSeconds(ctx.settings)
                                            + ReminderStateMachine.fullScreenPopupKeepAliveGrace)
                    let normal = notifiedAt.addingTimeInterval(responseWindow)
                    desired[WakeupKey.window(id)] = max(normal, alive)
                }
                // 同一次通知最多尝试升级一次，避免被上限 / 限流 / 互斥拦下后反复重排过期期限
                if escalationAttempted[id] == notifiedAt { break }
                var escalateAt = notifiedAt.addingTimeInterval(delay)
                if wantsStrong,
                   let last = ReminderStateMachine.lastStrongPopupDate(for: cp.taskID, ctx: ctx) {
                    let earliest = last.addingTimeInterval(ReminderStateMachine.strongPopupIntervalSeconds(ctx.settings))
                    if earliest > escalateAt { escalateAt = earliest }
                }
                // v3.3 全局弹窗档期：档期内不重复弹全屏（单项或合并都占档），顺延升级时点。
                // 若顺延后超出响应窗口，仍允许排期——响应窗口已被保活顺延（见上方 v3.3），
                // 到点时 reducer 会在档期结束后的弹窗中合并展示，不会被静默丢弃。
                if wantsStrong,
                   let remaining = ReminderStateMachine.fullScreenPopupSpacingRemaining(
                       lastFullScreenPopupAt: ctx.lastFullScreenPopupAt, ctx: ctx),
                   remaining > escalateAt.timeIntervalSince(ctx.now) {
                    escalateAt = ctx.now.addingTimeInterval(remaining)
                    desired[WakeupKey.escalate(id)] = escalateAt
                } else {
                    // 最早允许时间超出响应窗口：本轮不升级，等待响应窗口自然结束
                    guard escalateAt < notifiedAt.addingTimeInterval(responseWindow) else { break }
                    desired[WakeupKey.escalate(id)] = escalateAt
                }
            case .escalated(_, _, let unlockableAt):
                desired[WakeupKey.window(id)] = unlockableAt.addingTimeInterval(responseWindow)
            default:
                break
            }
        }

        // 清理已不再对应当前通知的升级尝试记录
        for id in Array(escalationAttempted.keys) {
            if case .notified(_, let notifiedAt, _)? = store.states[id],
               notifiedAt == escalationAttempted[id] {
                continue
            }
            escalationAttempted.removeValue(forKey: id)
        }

        // 次日 00:00 的 dayRollover
        let today = LocalDate(date: ctx.now, calendar: calendar)
        desired[WakeupKey.dayRollover] = today.nextDay(in: calendar).startOfDay(in: calendar)

        // v3.0：限时专注会话到点唤醒（持久化在 settings，重启后仍能收尾并发送摘要）
        if let focusUntil = ctx.settings.reminder.focusSessionUntil {
            desired[WakeupKey.focusEnd] = focusUntil
        }

        // 手动暂停到点唤醒：pauseUntil 到期后自动发出 pauseEnded，
        // 否则暂停期间被静默的提醒在暂停结束后永远不会恢复投递。
        if let pauseUntil = ctx.settings.pause.pauseUntil, pauseUntil > ctx.now {
            desired[WakeupKey.pauseEnd] = pauseUntil
        }

        // 取消不再需要的
        for key in wakeups.keys where desired[key] == nil {
            wakeups[key]?.cancel()
            wakeups[key] = nil
            armedDeadlines[key] = nil
        }

        // 排期 / 更新
        for (key, deadline) in desired {
            arm(at: deadline, key: key)
        }
    }

    private func arm(at deadline: Date, key: String) {
        if let existing = armedDeadlines[key],
           wakeups[key] != nil,
           abs(existing.timeIntervalSince(deadline)) < 0.5 {
            return
        }
        wakeups[key]?.cancel()
        armedDeadlines[key] = deadline

        wakeups[key] = Task { [weak self] in
            guard let self = self else { return }
            do {
                try await self.clock.sleep(until: deadline)
            } catch {
                return
            }
            if Task.isCancelled { return }
            await self.fire(key: key)
        }
    }

    private func fire(key: String) async {
        wakeups[key] = nil
        armedDeadlines[key] = nil

        if key == WakeupKey.dayRollover {
            let day = LocalDate(date: clock.now, calendar: calendar)
            await handle(.dayRollover(day))
            return
        }

        if key == WakeupKey.focusEnd {
            // 到点收尾：回调由容器执行（清除持久化的专注时段 + 发送结束摘要），随后重排唤醒源
            await onFocusSessionEnd?()
            reconcileWakeups()
            return
        }

        if key == WakeupKey.pauseEnd {
            // 暂停到点：pauseUntil 已过期，静默链自然放行；这里显式发 pauseEnded
            // 让计数侧同步恢复语义（reducer 对 pauseEnded 不做状态变化），
            // 并回调容器刷新 UI（否则「已暂停到 HH:MM」会一直显示到下次交互）。
            await handle(.pauseEnded)
            onPauseEnded?()
            reconcileWakeups()
            return
        }

        guard let separator = key.firstIndex(of: ":") else { return }
        let prefix = String(key[key.startIndex..<separator])
        let identifier = String(key[key.index(after: separator)...])

        switch prefix {
        case "cp":
            if let cp = store.checkpoints.first(where: { $0.id == identifier }) {
                await handle(.checkpointReached(cp))
            }
        case "preNotice":
            if let cp = store.checkpoints.first(where: { $0.id == identifier }) {
                await handle(.preNoticeDue(cp))
            }
        case "snooze":
            await handle(.snoozeDue(checkpointID: identifier, at: clock.now))
        case "window":
            await handle(.responseWindowElapsed(checkpointID: identifier))
        case "escalate":
            // 标记本次通知已尝试升级：无论成功还是被门控拦下，本次通知都不再重排升级唤醒
            if case .notified(_, let notifiedAt, _) = store.state(of: identifier) {
                escalationAttempted[identifier] = notifiedAt
            }
            await handle(.escalationDelayElapsed(checkpointID: identifier))
            // v3.3 全局弹窗档期：若升级被弹窗档期拦下（状态仍为 notified 且档期剩余 > 0），
            // 重置升级尝试标记，让 reconcileWakeups 把升级唤醒重排到档期结束后。
            if case .notified = store.state(of: identifier),
               let ctx = contextBuilder?(),
               ReminderStateMachine.fullScreenPopupSpacingRemaining(lastFullScreenPopupAt: ctx.lastFullScreenPopupAt, ctx: ctx) != nil {
                escalationAttempted.removeValue(forKey: identifier)
            }
        default:
            break
        }
    }
}
