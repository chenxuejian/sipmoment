import Foundation
import Combine
import AppKit

// MARK: - 诊断快照

struct QuietTraceRow: Equatable, Identifiable {
    let id: String
    let priority: Int
    let verdict: String
    let suppressed: Bool
}

struct DiagnosticsSnapshot: Equatable {
    var nextCheckpointText: String = "—"
    var notificationAuthorization: NotificationAuthorization = .notDetermined
    var databaseSizeBytes: Int = 0
    var walSizeBytes: Int = 0
    var backupCount: Int = 0
    var latestBackupDate: Date?
    var recentEvents: [EventRecord] = []
    var quietTrace: [QuietTraceRow] = []
    var sleepState: String = "awake"
    var idleSeconds: Double = 0
    var frontmostBundleID: String?
    var timeZoneIdentifier: String = ""
    var localDate: String = ""
    var elapsedActiveMinutes: Int = 0
    var policyDecisionText: String = "—"
    var launchAtLoginText: String = "—"
    var databasePath: String = ""
    var checkpointsToday: Int = 0

    static let empty = DiagnosticsSnapshot()
}

// MARK: - AppModel

/// 界面与服务的唯一门面：View 只读这里的 `@Published`，只调这里的方法。
/// 注意：由于 @Published 宏在 Command Line Tools 中不可用，改用手动 Combine 发布。
@MainActor
final class AppModel: ObservableObject {

    // MARK: - 手动 @Published 替代（使用 Combine PassthroughSubject）

    private let _progressSubject = PassthroughSubject<ProgressSnapshot, Never>()
    var progress: ProgressSnapshot {
        didSet { _progressSubject.send(progress) }
    }

    private let _settingsSubject = PassthroughSubject<AppSettings, Never>()
    var settings: AppSettings {
        didSet { _settingsSubject.send(settings) }
    }

    private let _historySubject = PassthroughSubject<[DaySummary], Never>()
    var history: [DaySummary] = [] {
        didSet { _historySubject.send(history) }
    }

    private let _historyRangeSubject = PassthroughSubject<Int, Never>()
    var historyRange: Int = 7 {
        didSet { _historyRangeSubject.send(historyRange) }
    }

    private let _diagnosticsSubject = PassthroughSubject<DiagnosticsSnapshot, Never>()
    var diagnostics: DiagnosticsSnapshot = .empty {
        didSet { _diagnosticsSubject.send(diagnostics) }
    }

    private let _validationErrorsSubject = PassthroughSubject<[SettingsField: String], Never>()
    var validationErrors: [SettingsField: String] = [:] {
        didSet { _validationErrorsSubject.send(validationErrors) }
    }

    private let _launchAtLoginStatusSubject = PassthroughSubject<LaunchAtLoginService.Status, Never>()
    var launchAtLoginStatus: LaunchAtLoginService.Status = .notRegistered {
        didSet { _launchAtLoginStatusSubject.send(launchAtLoginStatus) }
    }

    private let _notificationAuthorizationSubject = PassthroughSubject<NotificationAuthorization, Never>()
    var notificationAuthorization: NotificationAuthorization = .notDetermined {
        didSet { _notificationAuthorizationSubject.send(notificationAuthorization) }
    }

    private let _toastSubject = PassthroughSubject<String?, Never>()
    var toast: String? {
        didSet { _toastSubject.send(toast) }
    }

    private let _countdownsSubject = PassthroughSubject<[ReminderCountdown], Never>()
    /// 各提醒事项的实时倒计时（每秒刷新，与检查点同源）。
    var countdowns: [ReminderCountdown] = [] {
        didSet { _countdownsSubject.send(countdowns) }
    }

    private let _appearanceModeSubject = PassthroughSubject<AppearanceMode, Never>()
    /// 当前界面外观模式（跟随系统 / 明亮 / 暗黑），与设置持久化同步。
    var appearanceMode: AppearanceMode = .system {
        didSet { _appearanceModeSubject.send(appearanceMode) }
    }

    private let _onboardingPresentedSubject = PassthroughSubject<Bool, Never>()
    var onboardingPresented: Bool = false {
        didSet { _onboardingPresentedSubject.send(onboardingPresented) }
    }

    // MARK: - 公开的发布者（供 AppKit 视图订阅刷新）

    var progressPublisher: AnyPublisher<ProgressSnapshot, Never> {
        _progressSubject.eraseToAnyPublisher()
    }
    var settingsPublisher: AnyPublisher<AppSettings, Never> {
        _settingsSubject.eraseToAnyPublisher()
    }
    var historyPublisher: AnyPublisher<[DaySummary], Never> {
        _historySubject.eraseToAnyPublisher()
    }
    var diagnosticsPublisher: AnyPublisher<DiagnosticsSnapshot, Never> {
        _diagnosticsSubject.eraseToAnyPublisher()
    }
    var validationErrorsPublisher: AnyPublisher<[SettingsField: String], Never> {
        _validationErrorsSubject.eraseToAnyPublisher()
    }
    var launchAtLoginStatusPublisher: AnyPublisher<LaunchAtLoginService.Status, Never> {
        _launchAtLoginStatusSubject.eraseToAnyPublisher()
    }
    var notificationAuthorizationPublisher: AnyPublisher<NotificationAuthorization, Never> {
        _notificationAuthorizationSubject.eraseToAnyPublisher()
    }
    var toastPublisher: AnyPublisher<String?, Never> {
        _toastSubject.eraseToAnyPublisher()
    }
    var countdownsPublisher: AnyPublisher<[ReminderCountdown], Never> {
        _countdownsSubject.eraseToAnyPublisher()
    }
    var appearanceModePublisher: AnyPublisher<AppearanceMode, Never> {
        _appearanceModeSubject.eraseToAnyPublisher()
    }

    /// 由 AppContainer 接线
    var onRefreshMenuBar: (() -> Void)?
    var onAppearanceChanged: (() -> Void)?
    var onShowSettings: (() -> Void)?
    var onShowOnboarding: (() -> Void)?
    var onShowHistory: (() -> Void)?
    var onShowDonate: (() -> Void)?

    private weak var container: AppContainer?
    /// 各提醒事项倒计时刷新定时器（1Hz，仅在值变化时向 UI 发送）。
    private var countdownTimer: Timer?
    /// 系统外观变化观察者 token（用于移除通知）。
    private var appearanceObserver: NSObjectProtocol?

    init(container: AppContainer) {
        self.container = container
        self.progress = container.progressService.snapshot
        self.settings = container.settingsStore.settings
        self.notificationAuthorization = container.notificationService.authorization
        self.launchAtLoginStatus = container.launchAtLoginService.status
        recomputeCountdowns()
        startCountdownTimer()
        observeSystemAppearance()
    }

    deinit {
        countdownTimer?.invalidate()
        if let appearanceObserver {
            NotificationCenter.default.removeObserver(appearanceObserver)
        }
    }

    // MARK: - 各提醒事项实时倒计时

    /// 固定展示顺序（与设置页「健康提醒」一致，喝水优先）。
    private static let countdownTaskOrder: [TaskID] = [
        TaskIDs.water, TaskIDs.eyeRest, TaskIDs.standUp, TaskIDs.stretch,
        TaskIDs.posture, TaskIDs.breathing, TaskIDs.microBreak, TaskIDs.pomodoro,
        TaskIDs.bedtime, TaskIDs.screenTime, TaskIDs.sunlight, TaskIDs.pelvicFloor,
    ]

    private func startCountdownTimer() {
        countdownTimer?.invalidate()
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.recomputeCountdowns() }
        }
    }

    /// 从 stateStore 的真实检查点重新计算倒计时，仅在结果变化时发布。
    func recomputeCountdowns() {
        guard let container = container else { return }
        let now = container.clock.now
        let checkpoints = container.stateStore.checkpoints
        let terminal = ReminderCountdownService.terminalIDs(from: container.stateStore.states)
        var names: [TaskID: String] = [:]
        for task in container.tasks { names[task.id] = task.displayName }
        let next = ReminderCountdownService.countdowns(
            now: now,
            checkpoints: checkpoints,
            terminalIDs: terminal,
            taskOrder: Self.countdownTaskOrder,
            displayNames: names
        )
        if next != countdowns {
            countdowns = next
        }
    }

    // MARK: - 外观主题（跟随系统 / 明亮 / 暗黑）

    /// 启动时应用外观；走查环境变量 `SIPMOMENT_DEBUG_APPEARANCE` 优先于持久化设置。
    func applyAppearanceMode() {
        let env = ProcessInfo.processInfo.environment["SIPMOMENT_DEBUG_APPEARANCE"]
        let mode: AppearanceMode
        if env == "dark" { mode = .dark }
        else if env == "light" { mode = .light }
        else { mode = container?.settingsStore.settings.general.appearanceMode ?? .system }
        appearanceMode = mode
        Self.applyNSAppearance(mode)
    }

    /// 用户切换外观：写入设置、即时生效并刷新菜单栏图标与各界面。
    func setAppearanceMode(_ mode: AppearanceMode) {
        guard let container = container else { return }
        do {
            try container.settingsStore.updateUnvalidated { settings in
                settings.general.appearanceMode = mode
            }
            settings = container.settingsStore.settings
            appearanceMode = mode
            Self.applyNSAppearance(mode)
            onAppearanceChanged?()
            refreshAll()
            showToast("已切换为「\(mode.displayName)」外观")
        } catch {
            showToast("切换外观失败：\(error.localizedDescription)")
        }
    }

    private static func applyNSAppearance(_ mode: AppearanceMode) {
        switch mode {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// 监听系统深浅色切换（系统偏好设置 → 外观）。
    ///
    /// 系统切换时 `AppleInterfaceStyle` 偏好键变化触发本通知：
    /// - 「跟随系统」模式：`NSApp.appearance` 为 nil，系统外观自动生效，这里只需重刷菜单栏与各界面；
    /// - 「明亮/暗黑」手动覆盖模式：`NSApp.appearance` 被固定，系统切换不影响本应用外观，无需处理。
    ///
    /// 视图层（设置页 / 历史 / 诊断等）的 `ThemeView` 会随 `effectiveAppearance` 变化自动重设
    /// 固化的 cgColor，这里负责应用级刷新（菜单栏图标等）。
    private func observeSystemAppearance() {
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")
                // 仅在「跟随系统」模式下响应系统切换；手动覆盖时外观由 NSApp.appearance 固定。
                guard self.appearanceMode == .system else { return }
                let isDark = style == "Dark"
                let nowDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                guard isDark != nowDark else { return }
                self.onAppearanceChanged?()
                self.refreshAll()
            }
        }
    }

    // MARK: - 刷新

    func refreshAll() {
        guard let container = container else { return }
        container.progressService.refresh()
        progress = container.progressService.snapshot
        settings = container.settingsStore.settings
        notificationAuthorization = container.notificationService.authorization
        launchAtLoginStatus = container.launchAtLoginService.status
        refreshHistory()
        refreshDiagnostics()
        recomputeCountdowns()
        onRefreshMenuBar?()
    }

    func refreshHistory() {
        guard let container = container else { return }
        history = container.progressService.summaries(lastDays: historyRange)
    }

    func setHistoryRange(_ days: Int) {
        historyRange = days
        refreshHistory()
    }

    func refreshDiagnostics() {
        guard let container = container else { return }
        let now = container.clock.now
        let today = LocalDate(date: now, calendar: container.calendar)
        let settingsNow = container.settingsStore.settings

        var snapshot = DiagnosticsSnapshot()
        if let next = container.stateStore.nextCheckpoint(after: now) {
            let minutes = max(0, Int(next.at.timeIntervalSince(now) / 60))
            snapshot.nextCheckpointText = "\(MinuteOfDay(clamping: container.calendar.minuteOfDay(of: next.at)).hhmm) · \(next.kind.displayName) · 还有 \(minutes) 分钟"
        } else {
            snapshot.nextCheckpointText = "今日没有更多检查点"
        }
        snapshot.notificationAuthorization = container.notificationService.authorization
        snapshot.databaseSizeBytes = container.database.sizeInBytes()
        snapshot.walSizeBytes = container.walFileSize()
        let backups = container.backupService.listBackups()
        snapshot.backupCount = backups.count
        snapshot.latestBackupDate = container.backupService.latestBackupDate
        snapshot.recentEvents = (try? container.eventRepo.recent(limit: 20)) ?? []
        snapshot.quietTrace = container.coordinator.quietTrace().map { row in
            QuietTraceRow(
                id: row.id,
                priority: row.priority,
                verdict: {
                    switch row.verdict {
                    case .allow: return "通过"
                    case .suppress(let reason): return "静默（\(reason.displayName)）"
                    }
                }(),
                suppressed: !row.verdict.isAllowed
            )
        }
        snapshot.sleepState = container.sleepMonitor.sleepState.rawValue
        snapshot.idleSeconds = container.sleepMonitor.idleSeconds
        snapshot.frontmostBundleID = container.frontmostMonitor.frontmostBundleID
        snapshot.timeZoneIdentifier = TimeZone.current.identifier
        snapshot.localDate = today.iso
        snapshot.elapsedActiveMinutes = ExpectedIntakeCalculator.elapsedActiveMinutes(
            at: now, schedule: settingsNow.schedule, calendar: container.calendar
        )
        switch container.coordinator.currentPolicyDecision() {
        case .proceed: snapshot.policyDecisionText = "会提醒（若门控与静默链都通过）"
        case .suppress(let reason): snapshot.policyDecisionText = "不提醒：\(reason.displayName)"
        }
        snapshot.launchAtLoginText = container.launchAtLoginService.status.displayName
        snapshot.databasePath = container.paths.databaseURL.path
        snapshot.checkpointsToday = container.stateStore.checkpoints.filter { $0.taskID == TaskIDs.water }.count
        diagnostics = snapshot
    }

    // MARK: - 记录 / 撤销

    func log(amountMl: Int, source: EntrySource = .quickAdd, checkpointID: String? = nil) {
        guard let container = container else { return }
        guard IntakeEntry.isValidAmount(amountMl) else {
            showToast("请输入 1–2000 ml 的整数")
            return
        }
        let now = container.clock.now
        let entry = IntakeEntry.make(amountMl: amountMl, at: now, calendar: container.calendar, source: source)
        do {
            try container.intakeRepo.append(entry)
            container.progressService.recomputeSummary(for: entry.localDate)
            // 轻量刷新：立即发布进度/历史/菜单栏，不在此同步触发诊断页的事件扫描（见 refreshAfterIntakeChange）
            refreshAfterIntakeChange()

            let activeID = resolveActiveCheckpoint(checkpointID)?.id
            Task { [engine = container.engine] in
                await engine.handle(.userLogged(entryID: entry.id, amountMl: amountMl, checkpointID: activeID))
            }
        } catch {
            showToast("记录失败：\(error.localizedDescription)")
        }
    }

    /// 饮水记录变化后的轻量刷新：只更新进度、历史与倒计时，不触发诊断页的全表/事件扫描，
    /// 保证点击快捷容量后立即响应并写入记录（诊断页打开时会自行 `refreshDiagnostics()`）。
    private func refreshAfterIntakeChange() {
        guard let container = container else { return }
        container.progressService.refresh()
        progress = container.progressService.snapshot
        onRefreshMenuBar?()
        refreshHistory()
        recomputeCountdowns()
    }

    /// 优先使用动作来源的检查点 ID（全屏强弹窗 / 悬浮卡对应的那条提醒），
    /// 找不到时回落到当前活跃检查点，避免多任务同时活跃时操作到其他提醒。
    private func resolveActiveCheckpoint(_ checkpointID: String?) -> Checkpoint? {
        guard let container = container else { return nil }
        if let checkpointID = checkpointID,
           let matched = container.stateStore.checkpoints.first(where: { $0.id == checkpointID }) {
            return matched
        }
        return container.stateStore.activeCheckpoint()
    }

    func undoLast() {
        guard let container = container else { return }
        let now = container.clock.now
        let today = LocalDate(date: now, calendar: container.calendar)
        guard let last = try? container.intakeRepo.lastEntry(on: today) else {
            showToast("今日没有可撤销的记录")
            return
        }
        do {
            try container.intakeRepo.softDelete(id: last.id, at: now)
            container.progressService.recomputeSummary(for: today)
            refreshAfterIntakeChange()
        } catch {
            showToast("撤销失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 提醒动作

    func snoozeActive(minutes: Int? = nil, checkpointID: String? = nil) {
        guard let container = container else { return }
        guard let checkpoint = resolveActiveCheckpoint(checkpointID) else {
            showToast("当前没有待处理的提醒")
            return
        }
        let value = minutes ?? settings.reminder.snoozeMinutes
        Task { [engine = container.engine] in
            await engine.handle(.snooze(checkpointID: checkpoint.id, minutes: value))
        }
    }

    func skipActive(checkpointID: String? = nil) {
        guard let container = container else { return }
        guard let checkpoint = resolveActiveCheckpoint(checkpointID) else {
            showToast("当前没有待处理的提醒")
            return
        }
        Task { [engine = container.engine] in
            await engine.handle(.skip(checkpointID: checkpoint.id))
        }
    }

    /// 全屏 / 悬浮卡上快捷记录饮水量（如 `+30 ml` / `+50 ml` / `+100 ml`）
    func confirmFromOverlay(amountMl: Int) {
        log(amountMl: amountMl, source: .overlay)
    }

    /// 全屏遮罩「已完成，继续工作」：标记完成但不记饮水量。
    func completeActive(checkpointID: String? = nil) {
        guard let container = container else { return }
        guard let checkpoint = resolveActiveCheckpoint(checkpointID) else {
            showToast("当前没有待处理的提醒")
            return
        }
        Task { [engine = container.engine] in
            await engine.handle(.userLogged(entryID: "wellness-complete-\(checkpoint.id)",
                                            amountMl: 0,
                                            checkpointID: checkpoint.id))
        }
    }

    /// v2.12 聚合列表「全部完成」：逐个标记组内检查点完成（不记饮水量），
    /// 每个检查点独立派发 `.userLogged`，由状态机置 `.completed` 终态并关闭对应全屏窗口。
    func completeAll(checkpointIDs: [String]) {
        guard let container = container else { return }
        guard !checkpointIDs.isEmpty else { return }
        Task { [engine = container.engine] in
            for checkpointID in checkpointIDs {
                await engine.handle(.userLogged(entryID: "wellness-complete-\(checkpointID)",
                                                amountMl: 0,
                                                checkpointID: checkpointID))
            }
        }
    }

    // MARK: - 后台常驻 / 退出后台

    /// 收起到后台常驻（主面板按钮 / ⌘H / ⌘W / 关窗），不退出进程。
    func collapseToBackground() {
        container?.collapseToBackground()
    }

    /// 退出后台进程（主面板「退出后台」按钮 / ⌘Q / 菜单栏右键「退出后台」）：
    /// 与「收起到后台」不同，会停止后台调度并真正结束进程。
    func quitFromBackground() {
        container?.terminateApplication()
    }

    /// 退出前停止 UI 定时器（1Hz 倒计时刷新）。
    func stopTimers() {
        countdownTimer?.invalidate()
        countdownTimer = nil
    }

    // MARK: - 一键静默 / 专注会话

    var isSilenced: Bool {
        guard let until = settings.reminder.silenceAllUntil else { return false }
        return until > (container?.clock.now ?? Date())
    }

    func silenceAll(hours: Int = 2) {
        guard let container = container else { return }
        let until = container.clock.now.addingTimeInterval(TimeInterval(hours * 3600))
        do {
            try container.settingsStore.updateUnvalidated { settings in
                settings.reminder.silenceAllUntil = until
            }
            settings = container.settingsStore.settings
            refreshAll()
            showToast("已静默 \(hours) 小时，到 \(Self.timeText(until, calendar: container.calendar)) 恢复")
        } catch {
            showToast("静默失败：\(error.localizedDescription)")
        }
    }

    func resumeSilence() {
        guard let container = container else { return }
        do {
            try container.settingsStore.updateUnvalidated { settings in
                settings.reminder.silenceAllUntil = nil
            }
            settings = container.settingsStore.settings
            refreshAll()
            showToast("已恢复提醒")
        } catch {
            showToast("恢复失败：\(error.localizedDescription)")
        }
    }

    var isFocusSessionActive: Bool {
        container?.coordinator.isFocusSessionActive ?? false
    }

    /// 当前专注会话剩余秒数（限时会话）；无截止时间或未在专注返回 nil。
    var focusSessionRemainingSeconds: Int? {
        guard let container = container,
              let until = container.settingsStore.settings.reminder.focusSessionUntil else { return nil }
        let remaining = Int(until.timeIntervalSince(container.clock.now).rounded(.up))
        return remaining > 0 ? remaining : nil
    }

    /// 开始限时专注会话（默认时长取设置中的 `focusPolicy.focusSessionMinutes`）。
    func startFocusSession(minutes: Int? = nil) {
        guard let container = container else { return }
        let duration = max(5, minutes ?? container.settingsStore.settings.reminder.focusPolicy.focusSessionMinutes)
        container.coordinator.startFocusSession(minutes: duration)
        settings = container.settingsStore.settings
        // 通知引擎重排唤醒（挂上 focusEnd 唤醒源）
        Task { [engine = container.engine] in
            await engine.handle(.settingsChanged(container.settingsStore.settings))
        }
        refreshAll()
        showToast("已进入专注模式 \(duration) 分钟，期间提醒将静默，结束汇总")
    }

    /// 结束专注会话：发送静默汇总摘要并恢复提醒节奏。
    func endFocusSession() {
        guard let container = container else { return }
        Task { [weak self, coordinator = container.coordinator, engine = container.engine] in
            let suppressed = await coordinator.endFocusSession(sendSummary: true)
            guard let self = self else { return }
            self.settings = container.settingsStore.settings
            await engine.handle(.settingsChanged(self.settings))
            self.refreshAll()
            self.showToast(suppressed > 0 ? "已退出专注模式（期间静默 \(suppressed) 条提醒）" : "已退出专注模式")
        }
    }

    /// 兼容旧调用：true → 按默认时长开始限时专注；false → 结束专注。
    func setFocusSessionActive(_ active: Bool) {
        if active {
            startFocusSession()
        } else {
            endFocusSession()
        }
    }

    // MARK: - 暂停

    func pause(_ scope: PauseScope) {
        guard let container = container else { return }
        let until = scope.pauseUntil(now: container.clock.now,
                                     schedule: settings.schedule,
                                     calendar: container.calendar)
        do {
            try container.settingsStore.updateUnvalidated { settings in
                settings.pause.pauseUntil = until
                settings.pause.lastScope = scope
            }
            settings = container.settingsStore.settings
            Task { [engine = container.engine] in
                await engine.handle(.pauseBegan(scope))
            }
            refreshAll()
            showToast("已\(scope.displayName)，到 \(Self.timeText(until, calendar: container.calendar)) 恢复")
        } catch {
            showToast("暂停失败：\(error.localizedDescription)")
        }
    }

    func resume() {
        guard let container = container else { return }
        do {
            try container.settingsStore.updateUnvalidated { settings in
                settings.pause.pauseUntil = nil
                settings.pause.lastScope = nil
            }
            settings = container.settingsStore.settings
            Task { [engine = container.engine] in
                await engine.handle(.pauseEnded)
            }
            refreshAll()
            showToast("已恢复提醒")
        } catch {
            showToast("恢复失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 设置

    /// 校验 → 持久化 → 生效。返回是否保存成功。
    @discardableResult
    func saveSettings(_ candidate: AppSettings) -> Bool {
        guard let container = container else { return false }
        let errors = SettingsValidator.validate(candidate)
        validationErrors = errors
        guard errors.isEmpty else {
            let first = errors.sorted { $0.key.rawValue < $1.key.rawValue }.first
            showToast("未保存：\(first?.key.displayName ?? "")\(first?.value ?? "")")
            return false
        }
        do {
            // 必须在 settingsStore.update 之前捕获 previous：update() 内部会把缓存替换为新值，
            // 若在之后读取，previous 与 new 恒相等，外观等 diff 检查将永远失效（设置页切主题无效的根因）。
            let previous = container.settingsStore.settings
            let saved = try container.settingsStore.update(candidate)
            settings = saved
            container.applySettingsSideEffects(previous: previous, new: saved)
            refreshAll()
            return true
        } catch {
            showToast("保存失败：\(error.localizedDescription)")
            return false
        }
    }

    /// 严格模式开关（需二次确认由 UI 负责）。
    func setStrictMode(_ enabled: Bool) {
        guard let container = container else { return }
        var candidate = settings
        candidate.reminder.style = enabled ? .strict : .gentle
        if enabled { candidate.reminder.strictModeDegradedUntil = nil }
        guard saveSettings(candidate) else { return }
        Task { [engine = container.engine] in
            await engine.handle(.strictModeChanged(enabled))
        }
        showToast(enabled ? "严格模式已开启：到点会遮挡全屏 10 秒" : "已切回温和模式")
    }

    func resetValidationErrors() {
        validationErrors = [:]
    }

    /// 打开「统一处理提醒」强弹窗：集中查看全部提醒项、批量选择 / 修改、统一确认。
    func openReminderBatchCenter() {
        container?.presentReminderBatchCenter()
    }

    // MARK: - 通知权限

    func requestNotificationAuthorization() {
        guard let container = container else { return }
        Task { [weak self] in
            let granted = await container.notificationService.requestAuthorizationIfNeeded()
            await container.engine.handle(.notificationAuthorizationChanged(container.notificationService.authorization))
            guard let self = self else { return }
            self.notificationAuthorization = container.notificationService.authorization
            self.refreshAll()
            if !granted {
                self.showToast("未获得通知权限：已降级为菜单栏角标提醒，可在系统设置中开启")
            }
        }
    }

    func openNotificationSettings() {
        container?.notificationService.openSystemSettingsNotifications()
    }

    // MARK: - 登录启动

    func setLaunchAtLogin(_ enabled: Bool) {
        guard let container = container else { return }
        if let error = container.launchAtLoginService.setEnabled(enabled) {
            showToast(error)
        }
        launchAtLoginStatus = container.launchAtLoginService.status
        try? container.settingsStore.updateUnvalidated { settings in
            settings.general.launchAtLogin = container.launchAtLoginService.isEnabled
        }
        self.settings = container.settingsStore.settings
    }

    // MARK: - 数据

    func exportJSON(to url: URL, includeEvents: Bool) {
        guard let container = container else { return }
        let now = container.clock.now
        let today = LocalDate(date: now, calendar: container.calendar)
        let from = LocalDate(year: 2000, month: 1, day: 1)
        do {
            let bytes = try container.exportService.writeJSON(from: from, to: today,
                                                              includeEvents: includeEvents, to: url)
            showToast("已导出 JSON（\(bytes) 字节）到 \(url.lastPathComponent)")
        } catch {
            showToast("导出失败：\(error.localizedDescription)")
        }
    }

    func exportCSV(to url: URL) {
        guard let container = container else { return }
        let now = container.clock.now
        let today = LocalDate(date: now, calendar: container.calendar)
        let from = today.adding(days: -365, in: container.calendar)
        do {
            try container.exportService.writeCSV(from: from, to: today, to: url)
            showToast("已导出 CSV 到 \(url.lastPathComponent)")
        } catch {
            showToast("导出失败：\(error.localizedDescription)")
        }
    }

    func importJSON(from url: URL) {
        guard let container = container else { return }
        do {
            let report = try container.importService.importFile(at: url)
            refreshAll()
            showToast("导入完成：\(report.summaryText)")
        } catch {
            showToast("导入失败：\(error.localizedDescription)")
        }
    }

    func clearAllData() {
        guard let container = container else { return }
        do {
            try container.intakeRepo.deleteAll()
            try container.summaryRepo.deleteAll()
            try container.eventRepo.deleteAll()
            container.engine.cancelAllWakeups()
            container.coordinator.rebuildDay(LocalDate(date: container.clock.now, calendar: container.calendar))
            refreshAll()
            showToast("已清空全部本地数据")
        } catch {
            showToast("清空失败：\(error.localizedDescription)")
        }
    }

    func revealDatabaseInFinder() {
        guard let container = container else { return }
        NSWorkspace.shared.activateFileViewerSelecting([container.paths.baseDirectory])
    }

    // MARK: - 其他

    func openSettings() {
        onShowSettings?()
    }

    func openOnboarding() {
        onShowOnboarding?()
    }

    func openDonate() {
        onShowDonate?()
    }

    func openPrivacy() {
        if let url = Bundle.main.url(forResource: "privacy", withExtension: "html") {
            NSWorkspace.shared.open(url)
        } else if let container = container {
            showToast("隐私说明：数据只在本机 \(container.paths.baseDirectory.path)，零网络、零账号、零遥测")
        }
    }

    /// 「检查更新」只打开默认浏览器，**应用自身不发任何网络请求**（架构决策 D1）。
    func openReleasePage() {
        guard let url = URL(string: "https://github.com/sipmoment/sipmoment/releases/latest") else { return }
        NSWorkspace.shared.open(url)
    }

    func copyDiagnostics() {
        let d = diagnostics
        var lines: [String] = []
        lines.append("SipMoment 诊断信息（已脱敏，不含任何 ml 数字）")
        lines.append("version=1.0.0(1)")
        lines.append("localDate=\(d.localDate)")
        lines.append("timeZone=\(d.timeZoneIdentifier)")
        lines.append("elapsedActiveMinutes=\(d.elapsedActiveMinutes)")
        lines.append("checkpointsToday=\(d.checkpointsToday)")
        lines.append("nextCheckpoint=\(d.nextCheckpointText)")
        lines.append("policyDecision=\(d.policyDecisionText)")
        lines.append("notificationAuthorization=\(d.notificationAuthorization.rawValue)")
        lines.append("launchAtLogin=\(d.launchAtLoginText)")
        lines.append("sleepState=\(d.sleepState)")
        lines.append("idleSeconds=\(Int(d.idleSeconds))")
        lines.append("frontmost=\(d.frontmostBundleID ?? "-")")
        lines.append("databaseBytes=\(d.databaseSizeBytes)")
        lines.append("walBytes=\(d.walSizeBytes)")
        lines.append("backups=\(d.backupCount)")
        lines.append("quietTrace=" + d.quietTrace.map { "\($0.priority).\($0.id):\($0.suppressed ? "suppress" : "allow")" }.joined(separator: ","))
        lines.append("recentEvents:")
        for event in d.recentEvents {
            lines.append("  \(ISODate.string(from: event.occurredAtUTC)) task=\(event.taskID) kind=\(event.kind) reason=\(event.reason ?? "-") cp=\(event.checkpointID ?? "-")")
        }
        let text = lines.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("诊断信息已复制到剪贴板")
    }

    // MARK: - Toast

    func showToast(_ message: String) {
        toast = message
        Task { [weak self] in
            try? await ContinuousClock().sleep(for: .seconds(1.8))
            if self?.toast == message { self?.toast = nil }
        }
    }

    private static func timeText(_ date: Date, calendar: Calendar) -> String {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }
}
