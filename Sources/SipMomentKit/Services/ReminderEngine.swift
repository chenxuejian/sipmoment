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
    var onStrictEscalation: (() -> Void)?
    var onLongPressSkip: (() -> Void)?
    var onStrictDegraded: ((Date) -> Void)?
    /// dayRollover 之后由容器重建当日检查点
    var onDayRollover: ((LocalDate) -> Void)?

    // MARK: 内部状态

    private var wakeups: [String: Task<Void, Never>] = [:]
    private var armedDeadlines: [String: Date] = [:]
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
        case .noteStrictEscalation:
            onStrictEscalation?()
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

        var desired: [String: Date] = [:]

        for (id, state) in store.states {
            guard let cp = store.checkpoints.first(where: { $0.id == id }) else { continue }
            switch state {
            case .planned, .preNotice:
                desired[WakeupKey.checkpoint(id)] = cp.at
            case .snoozed(let until, _, _):
                desired[WakeupKey.snooze(id)] = until
            case .notified(_, let notifiedAt, _):
                desired[WakeupKey.window(id)] = notifiedAt.addingTimeInterval(
                    TimeInterval(ReminderConstants.responseWindowMinutes * 60)
                )
                let policy = ctx.policies[cp.taskID] ?? .water
                let wantsStrong = policy.strongPopup && ctx.settings.reminder.strongPopupsEnabled
                let wantsLegacy = ctx.settings.strictMode && policy.allowsEscalation
                if wantsStrong || wantsLegacy,
                   !ctx.settings.isStrictDegraded(at: ctx.now) {
                    var throttled = false
                    if wantsStrong, let last = ctx.lastStrongPopupAt {
                        let minutes = max(20, min(45, ctx.settings.reminder.strongPopupMinIntervalMinutes))
                        throttled = ctx.now.timeIntervalSince(last) < TimeInterval(minutes * 60)
                    }
                    if !throttled {
                        desired[WakeupKey.escalate(id)] = notifiedAt.addingTimeInterval(
                            TimeInterval(max(0, ctx.settings.reminder.escalationDelaySeconds))
                        )
                    }
                }
            case .escalated(_, _, let unlockableAt):
                desired[WakeupKey.window(id)] = unlockableAt.addingTimeInterval(
                    TimeInterval(ReminderConstants.responseWindowMinutes * 60)
                )
            default:
                break
            }
        }

        // 次日 00:00 的 dayRollover
        let today = LocalDate(date: ctx.now, calendar: calendar)
        desired[WakeupKey.dayRollover] = today.nextDay(in: calendar).startOfDay(in: calendar)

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

        guard let separator = key.firstIndex(of: ":") else { return }
        let prefix = String(key[key.startIndex..<separator])
        let identifier = String(key[key.index(after: separator)...])

        switch prefix {
        case "cp":
            if let cp = store.checkpoints.first(where: { $0.id == identifier }) {
                await handle(.checkpointReached(cp))
            }
        case "snooze":
            await handle(.snoozeDue(checkpointID: identifier, at: clock.now))
        case "window":
            await handle(.responseWindowElapsed(checkpointID: identifier))
        case "escalate":
            await handle(.escalationDelayElapsed(checkpointID: identifier))
        default:
            break
        }
    }
}
