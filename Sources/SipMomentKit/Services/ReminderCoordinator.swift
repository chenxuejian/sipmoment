import Foundation

/// 编排：`[WellnessTask] → [Checkpoint] → 静默 / 门控 / 策略 → Effect → Channel`。
///
/// **新增任务 / 通道 / 静默规则不需要修改此类**（依赖只有 4 个协议 + engine）。
@MainActor
final class ReminderCoordinator {

    // MARK: 注入的协议集合

    private let tasks: [any WellnessTask]
    private let channels: [any ReminderChannel]
    let quietRules: [any QuietRule]
    private let engine: ReminderEngine
    private let intake: IntakeRepository
    private let eventRepo: ReminderEventRepository
    private let settingsStore: SettingsStore
    private let stateStore: ReminderStateStore
    private let clock: Clock
    private let calendar: Calendar
    /// 开发 / 测试预览：强弹窗不计入每日配额（`DevPreview`）。正式环境恒为 false。
    private let devPreview: Bool

    // MARK: 系统状态快照（由 AppContainer 注入）

    /// (sleepState, frontmostBundleID, idleSeconds)
    var systemSnapshot: (() -> (SleepState, String?, Double))?

    // MARK: 当日计数器

    private(set) var strictEscalationsToday: Int = 0
    private(set) var consecutiveLongPressSkips: Int = 0
    private(set) var interruptionReason: MissReason?
    /// v2：最近一次全屏强弹窗时间（全局，保留用于诊断/兼容）
    private(set) var lastStrongPopupAt: Date?
    /// 每个任务最近一次全屏强弹窗时间（同任务最小间隔与公平轮转的依据）
    private(set) var lastStrongPopupAtByTask: [TaskID: Date] = [:]
    /// v2.12：最近一次合并展示（聚合全屏）时间，用于合并提醒最小间隔
    private(set) var lastFullScreenPopupAt: Date?
    /// v3.0：今日已发生的全屏强弹窗次数（按弹窗计，聚合组只计 1 次）
    private(set) var fullScreenPopupsToday: Int = 0
    /// v3.0：今日已投递的系统通知次数（角标降级不计数）
    private(set) var notificationsToday: Int = 0
    /// v3.0：今日最近一次系统通知时间
    private(set) var lastNotificationAt: Date?
    /// v2：无截止时间的专注会话兼容标记（仅 setter 写入时使用；限时会话以 settings 为准）
    private var legacyFocusSessionActive = false

    /// 用户是否处于专注会话（限时会话以持久化的 `focusSessionUntil` 为准；兼容旧布尔写入）。
    var isFocusSessionActive: Bool {
        get {
            if let until = settingsStore.settings.reminder.focusSessionUntil {
                return until > clock.now
            }
            return legacyFocusSessionActive
        }
        set {
            legacyFocusSessionActive = newValue
        }
    }

    private let log = AppLog(category: "coordinator")

    init(tasks: [any WellnessTask],
         channels: [any ReminderChannel],
         quietRules: [any QuietRule],
         engine: ReminderEngine,
         intake: IntakeRepository,
         eventRepo: ReminderEventRepository,
         settingsStore: SettingsStore,
         stateStore: ReminderStateStore,
         clock: Clock,
         calendar: Calendar,
         devPreview: Bool = DevPreview.current) {
        self.tasks = tasks
        self.channels = channels
        self.quietRules = quietRules
        self.engine = engine
        self.intake = intake
        self.eventRepo = eventRepo
        self.settingsStore = settingsStore
        self.stateStore = stateStore
        self.clock = clock
        self.calendar = calendar
        self.devPreview = devPreview
    }

    // MARK: 检查点

    func buildCheckpoints(day: LocalDate) -> [Checkpoint] {
        let settings = settingsStore.settings
        let list = tasks.flatMap { task in
            task.checkpoints(for: day, schedule: settings.schedule, settings: settings, calendar: calendar)
        }
        return list.sorted { $0.at < $1.at }
    }

    /// 重建某日检查点并装载进引擎。
    func rebuildDay(_ day: LocalDate) {
        let checkpoints = buildCheckpoints(day: day)
        engine.load(checkpoints: checkpoints, day: day)
    }

    // MARK: Reducer 上下文

    func makeContext() -> ReduceContext {
        let settings = settingsStore.settings
        let now = clock.now
        let today = LocalDate(date: now, calendar: calendar)
        let drank = (try? intake.todayTotal(on: today)) ?? 0
        let snapshot = systemSnapshot?() ?? (.awake, nil, 0)
        let checkpoints = buildCheckpoints(day: today)

        var quiet = QuietContext()
        quiet.now = now
        quiet.schedule = settings.schedule
        quiet.settings = settings
        quiet.calendar = calendar
        quiet.drankMl = drank
        quiet.pauseUntil = settings.pause.pauseUntil
        quiet.sleepState = snapshot.0
        quiet.frontmostBundleID = snapshot.1
        quiet.idleSeconds = snapshot.2
        quiet.isFocusSessionActive = isFocusSessionActive

        let budget = AttentionBudget(
            fullScreenCount: fullScreenPopupsToday,
            lastFullScreenAt: lastStrongPopupAt,
            notificationCount: notificationsToday,
            lastNotificationAt: lastNotificationAt
        )

        let goal = settings.goal.dailyGoalMl
        let expected = ExpectedIntakeCalculator.expected(at: now, goalMl: goal,
                                                         schedule: settings.schedule, calendar: calendar)
        let shortfall = ExpectedIntakeCalculator.shortfall(expectedMl: expected, drankMl: drank)

        let baseContext = TaskContext(
            now: now,
            schedule: settings.schedule,
            settings: settings,
            calendar: calendar,
            drankMl: drank,
            expectedMl: expected,
            shortfallMl: shortfall,
            isSnoozeResume: false
        )

        var policies: [TaskID: CheckpointPolicy] = [:]
        for cp in checkpoints where policies[cp.taskID] == nil {
            let task = task(for: cp.taskID)
            policies[cp.taskID] = task.policy(for: cp, context: baseContext)
        }

        let copyProvider: (Checkpoint, TaskContext) -> NotificationCopy = { [weak self] cp, context in
            guard let self = self else {
                return WaterCopy.make(kind: cp.kind,
                                      expectedMl: context.expectedMl,
                                      drankMl: context.drankMl,
                                      shortfallMl: context.shortfallMl,
                                      goalMl: context.settings.goal.dailyGoalMl,
                                      isSnoozeResume: context.isSnoozeResume)
            }
            return self.task(for: cp.taskID).copy(for: cp, context: context)
        }

        return ReduceContext(
            now: now,
            schedule: settings.schedule,
            settings: settings,
            calendar: calendar,
            drankMl: drank,
            quietContext: quiet,
            quietRules: quietRules,
            checkpoints: checkpoints,
            policies: policies,
            strictEscalationsToday: strictEscalationsToday,
            consecutiveLongPressSkips: consecutiveLongPressSkips,
            interruptionReason: interruptionReason,
            copyProvider: copyProvider,
            lastStrongPopupAt: lastStrongPopupAt,
            lastStrongPopupAtByTask: lastStrongPopupAtByTask,
            lastFullScreenPopupAt: lastFullScreenPopupAt,
            attentionBudget: budget,
            devPreview: devPreview
        )
    }

    private func task(for taskID: TaskID) -> any WellnessTask {
        if let found = tasks.first(where: { $0.id == taskID }) { return found }
        if let water = tasks.first(where: { $0.id == TaskIDs.water }) { return water }
        return tasks.first ?? WaterTask()
    }

    // MARK: 通道投递（降级链）

    func deliver(_ delivery: Delivery) async {
        var usedChannel: ChannelID?

        for channel in primaryChannels(for: delivery) {
            let availability = await channel.availability()
            guard availability.isAvailable else { continue }
            let outcome = await channel.present(delivery)
            if case .presented = outcome {
                usedChannel = channel.id
                break
            }
        }

        // 降级链末端：菜单栏角标（保证「不得静默失败」）
        if usedChannel == nil,
           let badge = channels.first(where: { $0.id == ChannelIDs.menuBarBadge }) {
            _ = await badge.present(delivery)
            usedChannel = badge.id
            log.event("deliveryDegraded", checkpointID: delivery.checkpointID)
        }

        // v3.0：系统通知（不含专注结束摘要）计入当日通知预算
        if delivery.kind == .systemNotification, delivery.checkpointID != Self.focusSummaryCheckpointID {
            notificationsToday += 1
            lastNotificationAt = clock.now
        }

        // 附加：悬浮卡（开关开启时作为视觉补充，不替代系统通知）
        if delivery.kind == .systemNotification,
           usedChannel != ChannelIDs.floatingCard,
           let floating = channels.first(where: { $0.id == ChannelIDs.floatingCard }) {
            if await floating.availability().isAvailable {
                _ = await floating.present(delivery)
            }
        }
    }

    private func primaryChannels(for delivery: Delivery) -> [any ReminderChannel] {
        switch delivery.kind {
        case .fullScreen:
            return channels.filter { $0.id == ChannelIDs.fullScreen }
        case .floatingCard:
            return channels.filter { $0.id == ChannelIDs.floatingCard }
        case .badge:
            return channels.filter { $0.id == ChannelIDs.menuBarBadge }
        case .systemNotification:
            let preferred = channels.filter { $0.id == ChannelIDs.systemNotification }
            let floating = channels.filter { $0.id == ChannelIDs.floatingCard }
            return preferred + floating
        }
    }

    func dismiss(deliveryID: DeliveryID) async {
        for channel in channels {
            await channel.dismiss(deliveryID)
        }
    }

    func presentFullScreen(_ request: FullScreenRequest) async {
        // v3.3 全局弹窗档期：无论单项还是合并弹窗，都记录本次全屏弹窗时刻，
        // 任意两次全屏强弹窗之间至少间隔 fullScreenPopupSpacingSeconds（默认 30 分钟）。
        lastFullScreenPopupAt = clock.now
        // v3.4 统一强弹窗 Digest：把全部已启用提醒项（各带独立开关）注入同一次弹窗，
        // 触发链路（升级 / 仲裁 / 档期 / 日上限）与原请求内容均保持不变。
        let enriched = request.withDigestItems(strongPopupDigestItems())
        if let channel = channels.compactMap({ $0 as? FullScreenBreakChannel }).first {
            channel.presentFullScreen(enriched)
        }
    }

    func dismissFullScreen(windowID: WindowID) async {
        if let channel = channels.compactMap({ $0 as? FullScreenBreakChannel }).first {
            channel.dismissFullScreen(windowID: windowID)
        }
    }

    // MARK: v3.4 统一强弹窗 Digest（全量提醒项，一次弹窗展示）

    /// 从当前设置 / 状态 / 任务文案构建全部已启用提醒项。
    /// 文案直接取各任务 `fullScreenCopy`，与原本逐条弹出时的标题、说明完全一致。
    func strongPopupDigestItems() -> [StrongPopupDigestItem] {
        let settings = settingsStore.settings
        let now = clock.now
        let today = LocalDate(date: now, calendar: calendar)
        let drank = (try? intake.todayTotal(on: today)) ?? 0
        let goal = settings.goal.dailyGoalMl
        let expected = ExpectedIntakeCalculator.expected(at: now, goalMl: goal,
                                                         schedule: settings.schedule, calendar: calendar)
        let context = TaskContext(
            now: now,
            schedule: settings.schedule,
            settings: settings,
            calendar: calendar,
            drankMl: drank,
            expectedMl: expected,
            shortfallMl: ExpectedIntakeCalculator.shortfall(expectedMl: expected, drankMl: drank),
            isSnoozeResume: false
        )
        let checkpoints = stateStore.checkpoints
        var contents: [StrongPopupDigestContent] = []
        for task in tasks {
            // 已启用任务一定有当日检查点；缺失时用占位检查点兜底（文案不依赖其字段）。
            let cp = checkpoints.first { $0.taskID == task.id }
                ?? Checkpoint(id: "digest-\(task.id)", taskID: task.id, localDate: today,
                              at: now, kind: .regular, sequence: 0)
            guard let copy = task.fullScreenCopy(for: cp, context: context) else { continue }
            contents.append(StrongPopupDigestContent(taskID: task.id,
                                                     headline: copy.headline,
                                                     detail: copy.detail))
        }
        return StrongPopupDigest.items(settings: settings,
                                       contents: contents,
                                       states: stateStore.states,
                                       checkpoints: checkpoints)
    }

    // MARK: 当日计数器（从事件表恢复，重启后不丢）

    func refreshCounters(for day: LocalDate) {
        strictEscalationsToday = (try? eventRepo.strictEscalationCount(on: day)) ?? 0
        consecutiveLongPressSkips = (try? eventRepo.consecutiveLongPressSkips(on: day)) ?? 0
        let events = (try? eventRepo.events(on: day)) ?? []
        // 开发预览写入的 escalated 事件（reason = devPreview）不计入正式计数与限频恢复
        let escalations = events.filter {
            $0.kind == "escalated" && !DevPreview.isDevPreviewEscalation(reason: $0.reason)
        }
        lastStrongPopupAt = escalations.map(\.occurredAtUTC).max()
        // 同一时刻写入的多个 escalated 事件属于同一次聚合弹窗，按弹窗去重计数
        fullScreenPopupsToday = Set(escalations.map { $0.occurredAtUTC.timeIntervalSince1970 }).count
        let notifications = events.filter {
            $0.kind == "notified" && $0.reason != "badge" && $0.checkpointID != nil
        }
        notificationsToday = notifications.count
        lastNotificationAt = notifications.map(\.occurredAtUTC).max()
        var byTask: [TaskID: Date] = [:]
        for event in escalations {
            if let existing = byTask[event.taskID], existing >= event.occurredAtUTC { continue }
            byTask[event.taskID] = event.occurredAtUTC
        }
        lastStrongPopupAtByTask = byTask
    }

    func noteStrictEscalation(taskID: TaskID) {
        let now = clock.now
        // 开发预览：不占当日配额（严格模式日上限 / 专注全屏日预算），但仍刷新限频时间戳，
        // 保证按任务最小间隔、全局冷却、合并最小间隔等限频规则照常生效。
        if !devPreview {
            strictEscalationsToday += 1
            fullScreenPopupsToday += 1
        }
        lastStrongPopupAt = now
        lastStrongPopupAtByTask[taskID] = now
    }

    // MARK: - v3.0 限时专注会话

    static let focusSummaryCheckpointID = "focus-session"

    /// 开始限时专注会话：持久化起止时刻（重启后仍生效），结束摘要按开始时刻统计静默条数。
    func startFocusSession(minutes: Int) {
        legacyFocusSessionActive = false
        let now = clock.now
        let until = now.addingTimeInterval(TimeInterval(max(1, minutes) * 60))
        try? settingsStore.updateUnvalidated { settings in
            settings.reminder.focusSessionStartedAt = now
            settings.reminder.focusSessionUntil = until
        }
    }

    /// 结束专注会话：清除持久化时段；`sendSummary` 时统计期间被静默的提醒并投递一条摘要通知。
    /// - Returns: 本次专注期间被静默的提醒条数
    @discardableResult
    func endFocusSession(sendSummary: Bool = true) async -> Int {
        let settings = settingsStore.settings
        let startedAt = settings.reminder.focusSessionStartedAt
        let until = settings.reminder.focusSessionUntil
        legacyFocusSessionActive = false
        guard startedAt != nil || until != nil else { return 0 }

        let suppressed = suppressedCount(since: startedAt ?? clock.now)
        try? settingsStore.updateUnvalidated { settings in
            settings.reminder.focusSessionStartedAt = nil
            settings.reminder.focusSessionUntil = nil
        }
        if sendSummary, suppressed > 0 {
            let minutes = max(1, Int((clock.now.timeIntervalSince(startedAt ?? clock.now)) / 60))
            let delivery = Delivery(
                id: "focus-summary-\(Int(clock.now.timeIntervalSince1970))",
                kind: .systemNotification,
                taskID: TaskIDs.system,
                checkpointID: Self.focusSummaryCheckpointID,
                title: "专注结束",
                body: "专注 \(minutes) 分钟，期间 \(suppressed) 条提醒已静默。已恢复正常提醒节奏。",
                soundEnabled: settings.reminder.soundEnabled,
                actions: [],
                createdAt: clock.now
            )
            await deliver(delivery)
        }
        return suppressed
    }

    /// 统计 `startedAt` 之后因专注会话被静默的提醒条数（从事件表恢复，重启不丢）。
    func suppressedCount(since startedAt: Date) -> Int {
        let today = LocalDate(date: clock.now, calendar: calendar)
        let events = (try? eventRepo.events(on: today)) ?? []
        return events.filter {
            $0.kind == "missed" && $0.reason == MissReason.focusSession.rawValue && $0.occurredAtUTC >= startedAt
        }.count
    }

    func noteLongPressSkip() {
        consecutiveLongPressSkips += 1
    }

    func noteInterruption(_ reason: MissReason?) {
        interruptionReason = reason
    }

    func resetDayCounters() {
        strictEscalationsToday = 0
        consecutiveLongPressSkips = 0
        interruptionReason = nil
        lastStrongPopupAt = nil
        lastStrongPopupAtByTask = [:]
        lastFullScreenPopupAt = nil
        fullScreenPopupsToday = 0
        notificationsToday = 0
        lastNotificationAt = nil
    }

    // MARK: 诊断

    /// 「现在会不会提醒」——诊断页用（与 reducer 走同一份纯函数）。
    func currentPolicyDecision() -> PolicyDecision {
        let ctx = makeContext()
        let pipeline = PolicyPipeline(stages: [
            QuietStage(rules: quietRules),
            GateStage()
        ])
        let reminderContext = ReminderContext(
            now: ctx.now,
            schedule: ctx.schedule,
            settings: ctx.settings,
            calendar: ctx.calendar,
            drankMl: ctx.drankMl,
            quietContext: ctx.quietContext,
            strictEscalationsToday: ctx.strictEscalationsToday,
            isSnoozeResume: false
        )
        let next = stateStore.nextCheckpoint(after: ctx.now) ?? ctx.checkpoints.last
        guard let checkpoint = next else { return .proceed }
        return pipeline.evaluate(checkpoint, context: reminderContext)
    }

    /// 静默链逐条追踪（诊断页用）。
    func quietTrace() -> [(id: String, priority: Int, verdict: QuietVerdict)] {
        let ctx = makeContext()
        return QuietPolicy(rules: quietRules).trace(ctx.quietContext)
    }

    var taskList: [any WellnessTask] { tasks }
}
