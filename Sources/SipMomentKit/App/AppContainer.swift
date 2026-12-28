import Foundation
import AppKit

/// 手工 DI 容器：**唯一的注册表**。新增任务 / 通道 / 静默规则 = 加一行注册。
@MainActor
final class AppContainer {

    // MARK: 基础设施

    let paths: AppPaths
    let database: Database
    let intakeRepo: IntakeRepository
    let summaryRepo: DaySummaryRepository
    let eventRepo: ReminderEventRepository
    let settingsStore: SettingsStore
    let clock: Clock
    let calendar: Calendar
    let exportService: ExportService
    let importService: ImportService
    let backupService: BackupService

    // MARK: 应用层

    let bus: EventBus
    let stateStore: ReminderStateStore
    let progressService: ProgressService
    let engine: ReminderEngine
    let coordinator: ReminderCoordinator

    // MARK: 系统与通道

    let notificationService: NotificationService
    let sleepMonitor: SleepIdleMonitor
    let frontmostMonitor: FrontmostAppMonitor
    let launchAtLoginService: LaunchAtLoginService
    let soundPlayer: SoundPlayer
    let overlayController: OverlayWindowController
    let menuBarController: MenuBarController

    // MARK: 注册表

    let tasks: [any WellnessTask]
    let channels: [any ReminderChannel]
    let quietRules: [any QuietRule]

    // MARK: 界面

    var model: AppModel!
    private(set) var settingsWindowController: SettingsWindowController?
    private var donateWindowController: DonateWindowController?
    private(set) var onboardingController: OnboardingWindowController?
    /// 由 AppDelegate 注入：真正退出程序（只有右键「彻底退出」/ 致命错误才调用）
    var onRequestTermination: (() -> Void)?

    private var badgeCount = 0
    private var busTask: Task<Void, Never>?
    private var didBootstrap = false

    private let log = AppLog(category: "container")

    // MARK: - 装配

    init() throws {
        // 1) 路径与数据库（含损坏恢复）
        let paths = AppPaths.standard()
        try paths.prepare()
        let database = try AppContainer.openDatabase(paths: paths)
        try Migrations.migrate(database)

        let intake = SQLiteIntakeRepository(database: database)
        let summaryRepo = SQLiteDaySummaryRepository(database: database)
        let eventRepo = SQLiteReminderEventRepository(database: database)
        let settingsStore = SettingsStore(database: database)

        let clock = SystemClock()
        let calendar = Calendar.sipMoment

        // 2) 事件总线与状态
        let bus = EventBus()
        let stateStore = ReminderStateStore(day: LocalDate(date: clock.now, calendar: calendar))

        // 3) 注册任务（A 级 3 类 + B/C 级 9 类，共 12 类健康提醒）
        let tasks: [any WellnessTask] = [
            WaterTask(),
            EyeRestTask(),
            StandUpTask(),
            StretchTask(),
            PostureTask(),
            BreathingTask(),
            MicroBreakTask(),
            PomodoroTask(),
            BedtimeTask(),
            ScreenTimeTask(),
            SunlightTask(),
            PelvicFloorTask()
        ]

        // 4) 系统能力
        let notificationService = NotificationService()
        let sleepMonitor = SleepIdleMonitor()
        let frontmostMonitor = FrontmostAppMonitor()
        let launchAtLoginService = LaunchAtLoginService()
        let soundPlayer = SoundPlayer()
        let overlayController = OverlayWindowController()
        let menuBarController = MenuBarController()

        // 5) 注册静默规则（按 priority 排序，对齐 PRD 7.4(7)；v2 增加一键静默 / 专注抑制）
        let quietRules: [any QuietRule] = [
            SilenceAllRule(),
            ManualPauseRule(),
            SleepLockRule(),
            MeetingWhitelistRule(),
            IdleRule(),
            LunchRule(),
            GoalReachedRule(),
            FocusRule()
        ]

        // 6) 注册通道
        let settingsProvider: () -> AppSettings = { settingsStore.settings }
        let channels: [any ReminderChannel] = [
            SystemNotificationChannel(service: notificationService),
            FloatingCardChannel(overlay: overlayController, settingsProvider: settingsProvider, soundPlayer: soundPlayer),
            FullScreenBreakChannel(overlay: overlayController, settingsProvider: settingsProvider, soundPlayer: soundPlayer),
            MenuBarBadgeChannel(settingsProvider: settingsProvider, soundPlayer: soundPlayer)
        ]

        // 7) 进度与导出
        let progressService = ProgressService(
            intake: intake,
            summaries: summaryRepo,
            events: eventRepo,
            settingsStore: settingsStore,
            stateStore: stateStore,
            clock: clock,
            calendar: calendar,
            tasks: tasks
        )
        let exportService = ExportService(
            intake: intake,
            summaries: summaryRepo,
            events: eventRepo,
            settingsStore: settingsStore,
            calendar: calendar
        )
        let importService = ImportService(
            database: database,
            intake: intake,
            summaries: summaryRepo,
            events: eventRepo,
            settingsStore: settingsStore,
            calendar: calendar
        )
        let backupService = BackupService(database: database, paths: paths, calendar: calendar)

        // 8) 引擎与编排
        let engine = ReminderEngine(clock: clock, store: stateStore, calendar: calendar)
        let coordinator = ReminderCoordinator(
            tasks: tasks,
            channels: channels,
            quietRules: quietRules,
            engine: engine,
            intake: intake,
            eventRepo: eventRepo,
            settingsStore: settingsStore,
            stateStore: stateStore,
            clock: clock,
            calendar: calendar
        )

        // 9) 赋值（全部 let 属性就位后，才可以把 self 交给 AppModel）
        self.paths = paths
        self.database = database
        self.intakeRepo = intake
        self.summaryRepo = summaryRepo
        self.eventRepo = eventRepo
        self.settingsStore = settingsStore
        self.clock = clock
        self.calendar = calendar
        self.bus = bus
        self.stateStore = stateStore
        self.tasks = tasks
        self.notificationService = notificationService
        self.sleepMonitor = sleepMonitor
        self.frontmostMonitor = frontmostMonitor
        self.launchAtLoginService = launchAtLoginService
        self.soundPlayer = soundPlayer
        self.overlayController = overlayController
        self.menuBarController = menuBarController
        self.quietRules = quietRules
        self.channels = channels
        self.progressService = progressService
        self.exportService = exportService
        self.importService = importService
        self.backupService = backupService
        self.engine = engine
        self.coordinator = coordinator

        self.model = AppModel(container: self)
    }

    // MARK: - 启动接线

    func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true

        wireEngine()
        wireChannels()
        wireMonitors()
        wireModel()
        wireNotificationActions()
        wireOverlayActions()

        let today = LocalDate(date: clock.now, calendar: calendar)
        stateStore.setDay(today)
        stateStore.replaceStates(ReminderStateStore.rebuild(
            from: (try? eventRepo.events(on: today)) ?? [],
            settings: settingsStore.settings
        ))
        coordinator.refreshCounters(for: today)
        coordinator.rebuildDay(today)

        sleepMonitor.currentIdleThresholdMinutes = settingsStore.settings.quiet.idleThresholdMinutes
        sleepMonitor.start()
        frontmostMonitor.start()

        backupService.backupIfNeeded(today: today)

        startBusConsumer()

        Task { [notificationService] in
            await notificationService.bootstrap()
            await self.engine.handle(.notificationAuthorizationChanged(notificationService.authorization))
            self.model.refreshAll()
        }

        model.applyAppearanceMode()
        model.refreshAll()

        // 首次启动：Onboarding（走查脚本可用 SIPMOMENT_DEBUG_SKIP_ONBOARDING 跳过）
        if !settingsStore.settings.general.onboardingCompleted {
            if ProcessInfo.processInfo.environment["SIPMOMENT_DEBUG_SKIP_ONBOARDING"] == nil {
                model.openOnboarding()
            }
        }

        // 调试入口（仅当设置了环境变量 SIPMOMENT_DEBUG_OPEN 时生效）
        if let target = ProcessInfo.processInfo.environment["SIPMOMENT_DEBUG_OPEN"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self = self else { return }
                switch target {
                case "settings": self.model.openSettings()
                case "donate": self.model.openDonate()
                case "popover": self.menuBarController.showPopover()
                case "onboarding": self.model.openOnboarding()
                case "fullscreen":
                    self.overlayController.presentFullScreen(FullScreenRequest(
                        windowID: "debug-window",
                        checkpointID: "debug-cp",
                        taskID: TaskIDs.water,
                        headline: "该喝水了",
                        detail: "喝一杯水，稍作休息",
                        countdownSeconds: 10,
                        unlockableAt: Date().addingTimeInterval(10),
                        confirmAmountMl: ReminderConstants.quickAddAmounts[0],
                        snoozeMinutes: 10,
                        quickAddMlOptions: ReminderConstants.quickAddAmounts
                    ))
                case "floatingcard":
                    let delivery = Delivery(
                        id: "debug-delivery",
                        kind: .floatingCard,
                        taskID: TaskIDs.water,
                        checkpointID: "debug-cp",
                        title: "该补水了",
                        body: "已经过了一段时间，喝口水吧",
                        shortfallMl: 300,
                        createdAt: Date()
                    )
                    _ = self.overlayController.showFloatingCard(delivery, autoDismissAfter: 15)
                default: break
                }
            }
        }
    }

    // MARK: 接线细节

    private func wireEngine() {
        engine.contextBuilder = { [weak coordinator] in
            guard let coordinator = coordinator else {
                return ReduceContext(
                    now: Date(), schedule: .default, settings: .default, calendar: .sipMoment,
                    drankMl: 0, quietContext: QuietContext(), quietRules: [], checkpoints: [],
                    policies: [:], strictEscalationsToday: 0, consecutiveLongPressSkips: 0,
                    interruptionReason: nil, copyProvider: nil
                )
            }
            return coordinator.makeContext()
        }

        engine.onPresent = { [weak coordinator] delivery in
            await coordinator?.deliver(delivery)
        }
        engine.onDismiss = { [weak coordinator] deliveryID in
            await coordinator?.dismiss(deliveryID: deliveryID)
        }
        engine.onPresentFullScreen = { [weak coordinator] request in
            await coordinator?.presentFullScreen(request)
        }
        engine.onDismissFullScreen = { [weak coordinator] windowID in
            await coordinator?.dismissFullScreen(windowID: windowID)
        }
        engine.onRefresh = { [weak self] in
            self?.refreshUI()
        }
        engine.onPersist = { [weak self] record in
            try? self?.eventRepo.append(record)
        }
        engine.onStrictEscalation = { [weak self] taskID in
            self?.coordinator.noteStrictEscalation(taskID: taskID)
        }
        engine.onLongPressSkip = { [weak self] in
            self?.coordinator.noteLongPressSkip()
        }
        engine.onStrictDegraded = { [weak self] until in
            guard let self = self else { return }
            try? self.settingsStore.updateUnvalidated { settings in
                settings.reminder.strictModeDegradedUntil = until
            }
            self.model.settings = self.settingsStore.settings
            self.model.showToast("严格模式连续跳过 2 次，当日已降级为普通通知")
        }
        engine.onDayRollover = { [weak self] day in
            guard let self = self else { return }
            let previous = day.previousDay(in: self.calendar)
            self.progressService.recomputeSummary(for: previous)
            self.stateStore.setDay(day)
            // 显式归零当日进度并发布空快照，防止旧快照残留到新一天
            self.progressService.resetForNewDay(day: day)
            self.coordinator.resetDayCounters()
            self.coordinator.refreshCounters(for: day)
            self.coordinator.rebuildDay(day)
            self.pruneOldData(today: day)
            self.backupService.backupIfNeeded(today: day)
            self.model.refreshAll()
            self.refreshUI()
        }
    }

    private func wireChannels() {
        coordinator.systemSnapshot = { [weak self] in
            guard let self = self else { return (.awake, nil, 0) }
            return (self.sleepMonitor.sleepState,
                    self.frontmostMonitor.frontmostBundleID,
                    self.sleepMonitor.idleSeconds)
        }

        if let badge = channels.compactMap({ $0 as? MenuBarBadgeChannel }).first {
            badge.onBadge = { [weak self] count in
                self?.badgeCount = count
                self?.refreshMenuBar()
            }
        }

        progressService.badgeMessageProvider = { [weak self] in
            self?.channels.compactMap({ $0 as? MenuBarBadgeChannel }).first?.lastBadgeMessage
        }

        overlayController.statusTextProvider = { [weak self] in
            guard let self = self else { return "" }
            let s = self.progressService.snapshot
            return WaterCopy.statusLine(drankMl: s.drankMl, expectedMl: s.expectedMl, goalMl: s.goalMl)
        }
    }

    private func wireMonitors() {
        sleepMonitor.onEvent = { [weak self] event in
            self?.bus.publish(.reminder(event))
        }
        frontmostMonitor.onEvent = { [weak self] event in
            self?.bus.publish(.reminder(event))
        }
    }

    private func wireModel() {
        model.onRefreshMenuBar = { [weak self] in
            self?.refreshMenuBar()
        }
        model.onAppearanceChanged = { [weak self] in
            self?.refreshMenuBar()
        }
        model.onShowSettings = { [weak self] in
            guard let self = self else { return }
            if self.settingsWindowController == nil {
                self.settingsWindowController = SettingsWindowController(model: self.model)
            }
            self.settingsWindowController?.show()
        }
        model.onShowDonate = { [weak self] in
            guard let self = self else { return }
            if self.donateWindowController == nil {
                self.donateWindowController = DonateWindowController()
            }
            self.donateWindowController?.show()
        }
        model.onShowOnboarding = { [weak self] in
            guard let self = self else { return }
            if self.onboardingController == nil {
                self.onboardingController = OnboardingWindowController(model: self.model)
            }
            self.onboardingController?.show()
        }

        menuBarController.attach(model: model)
        menuBarController.onQuitRequest = { [weak self] in
            self?.onRequestTermination?()
        }
    }

    private func wireNotificationActions() {
        notificationService.onAction = { [weak self] event in
            guard let self = self else { return }
            switch event.action {
            case .log250:
                self.model.log(amountMl: ReminderConstants.quickActionAmountMl, source: .notificationAction)
            case .snooze:
                self.model.snoozeActive(minutes: ReminderConstants.notificationSnoozeMinutes)
            case .skip:
                self.model.skipActive()
            case .none:
                self.menuBarController.showPopover()
            }
        }
    }

    private func wireOverlayActions() {
        overlayController.onAction = { [weak self] action in
            guard let self = self else { return }
            switch action {
            case .log(let amount, let checkpointID):
                self.model.log(amountMl: amount, source: .overlay, checkpointID: checkpointID)
            case .complete(let checkpointID):
                self.model.completeActive(checkpointID: checkpointID)
            case .snooze(let minutes, let checkpointID):
                self.model.snoozeActive(minutes: minutes, checkpointID: checkpointID)
            case .skip(let checkpointID):
                self.model.skipActive(checkpointID: checkpointID)
            case .exitStrictMode:
                self.model.setStrictMode(false)
            case .dismissFloatingCard:
                break
            }
        }
    }

    // MARK: 事件消费

    private func startBusConsumer() {
        busTask?.cancel()
        busTask = Task { [weak self] in
            guard let self = self else { return }
            for await event in self.bus.stream() {
                switch event {
                case .reminder(let reminderEvent):
                    await self.consume(reminderEvent)
                case .intakeChanged, .settingsChanged, .progressChanged:
                    self.refreshUI()
                }
            }
        }
    }

    private func consume(_ event: ReminderEvent) async {
        switch event {
        case .sleep:
            coordinator.noteInterruption(.sleep)
        case .lock:
            coordinator.noteInterruption(.lock)
        case .idleBegan:
            coordinator.noteInterruption(.idle)
        default:
            break
        }

        // 跨天兜底：系统睡眠 / App Nap 会让 00:00 的 dayRollover 唤醒延迟甚至错过，
        // 于是恢复类事件可能带着「昨天的检查点集合」在「今天」被处理。
        // 这里先补一次 dayRollover 重建当天检查点，再处理事件本身。
        await catchUpDayRolloverIfNeeded(for: event)

        await engine.handle(event)

        switch event {
        case .wake, .unlock, .idleEnded:
            coordinator.noteInterruption(nil)
        default:
            break
        }
        refreshUI()
    }

    /// 恢复类事件（`wake` / `unlock` / `idleEnded`）到达时，若本地日已跨过
    /// `stateStore.currentDay`，先补一次 `.dayRollover` 重建当天检查点。
    ///
    /// 幂等性：`onDayRollover` 会 `stateStore.setDay(day)`，因此同一天内只会触发一次；
    /// 非恢复类事件不参与（它们不影响「跨天漏排」这一路径）。
    private func catchUpDayRolloverIfNeeded(for event: ReminderEvent) async {
        switch event {
        case .wake, .unlock, .idleEnded:
            break
        default:
            return
        }
        let today = LocalDate(date: clock.now, calendar: calendar)
        guard today != stateStore.currentDay else { return }
        log.event("dayRolloverCatchUp", reason: today.iso)
        await engine.handle(.dayRollover(today))
    }

    /// 睡眠 / 锁屏之后恢复排期（引擎在 wake 时已按状态 reconcile，这里只做 UI 刷新）。
    func wakeUpRefresh() {
        engine.reconcileWakeups()
        refreshUI()
    }

    // MARK: 后台常驻

    /// ⌘Q / 关窗 / 点击「收起到后台」：隐藏窗口，继续常驻菜单栏按时提醒。
    /// 不 dismiss 全屏遮罩（全屏是提醒本身，倒计时/确认后自然关闭）。
    @MainActor
    func collapseToBackground() {
        settingsWindowController?.close()
        onboardingController?.close()
        donateWindowController?.close()
        menuBarController.closePopover()
        NSApp.hide(nil)
        notificationService.postInformational(
            title: "饮刻已收起到后台",
            body: "仍在后台常驻并按时提醒。右键菜单栏图标 →「彻底退出」可退出程序。"
        )
        model.showToast("已收起到后台，右键菜单栏图标可彻底退出")
        log.event("collapsedToBackground")
    }

    // MARK: 设置副作用

    func applySettingsSideEffects(previous: AppSettings, new: AppSettings) {
        // Dock 图标
        NSApp.setActivationPolicy(new.general.showDockIcon ? .regular : .accessory)
        // 外观模式（设置页保存时若改动则即时生效）
        if previous.general.appearanceMode != new.general.appearanceMode {
            model.applyAppearanceMode()
        }
        // 空闲阈值
        sleepMonitor.currentIdleThresholdMinutes = new.quiet.idleThresholdMinutes
        // 检查点重排 + 通知引擎（reducer 会按 B7 对齐已有状态）
        Task { [engine] in
            await engine.handle(.settingsChanged(new))
        }
        refreshUI()
    }

    // MARK: UI 刷新

    func refreshUI() {
        progressService.refresh()
        model.progress = progressService.snapshot
        overlayController.refreshStatus()
        refreshMenuBar()
    }

    func refreshMenuBar() {
        let snapshot = progressService.menuBarSnapshot(badgeCount: badgeCount)
        menuBarController.update(snapshot: snapshot)
    }

    // MARK: 清理与备份

    private func pruneOldData(today: LocalDate) {
        let retention = settingsStore.settings.general.retentionDays
        guard retention > 0 else { return }
        let cutoff = today.adding(days: -retention, in: calendar)
        _ = try? intakeRepo.deleteEntries(olderThan: cutoff)
        _ = try? eventRepo.deleteEvents(olderThan: cutoff)
        if database.freelistCount() > 1000 {
            database.incrementalVacuum()
        }
    }

    func walFileSize() -> Int {
        let walPath = paths.databaseURL.path + "-wal"
        let size = (try? FileManager.default.attributesOfItem(atPath: walPath))?[.size] as? NSNumber
        return size?.intValue ?? 0
    }

    // MARK: 数据库打开（含损坏恢复）

    private static func openDatabase(paths: AppPaths) throws -> Database {
        let fm = FileManager.default
        var needsRecovery = false

        if fm.fileExists(atPath: paths.databaseURL.path) {
            if let probe = try? Database(path: paths.databaseURL.path) {
                needsRecovery = !probe.quickCheck()
            }
        }

        if needsRecovery {
            // 损坏：改名保留（**绝不静默删库**），尝试从最新备份反拷
            let stamp = Int(Date().timeIntervalSince1970)
            let corruptURL = paths.baseDirectory
                .appendingPathComponent("sipmoment.sqlite.corrupt-\(stamp)")
            try? fm.moveItem(at: paths.databaseURL, to: corruptURL)
            try? fm.removeItem(atPath: paths.databaseURL.path + "-wal")
            try? fm.removeItem(atPath: paths.databaseURL.path + "-shm")
            _ = BackupService.restoreLatestBackup(paths: paths)
            AppLog(category: "container").fault("databaseCorruptRecovered")
        }

        return try Database(path: paths.databaseURL.path)
    }
}

// MARK: - 启动入口

/// 供可执行 target 调用（唯一的 public 入口）。
public enum SipMomentBootstrap {
    @MainActor
    public static func run() {
        let app = NSApplication.shared
        // 仅走查用：强制指定外观验证深浅色 Design Tokens，不改变系统设置
        if let appearance = ProcessInfo.processInfo.environment["SIPMOMENT_DEBUG_APPEARANCE"] {
            if appearance == "dark" { app.appearance = NSAppearance(named: .darkAqua) }
            if appearance == "light" { app.appearance = NSAppearance(named: .aqua) }
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

/// AppKit 委托。注意：`NSApplication.delegate` 是弱引用，`delegate` 必须由调用方强持有。
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var container: AppContainer?
    /// 只有右键「彻底退出」或致命启动失败才置 true；普通 ⌘Q / 关窗仅收起到后台。
    private var allowTermination = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            self.start()
        }
    }

    @MainActor
    private func start() {
        do {
            let container = try AppContainer()
            self.container = container
            container.onRequestTermination = { [weak self] in
                self?.allowTermination = true
                NSApp.terminate(nil)
            }
            installMainMenu()
            container.bootstrap()
        } catch {
            presentFatal(error)
        }
    }

    // MARK: 主菜单与快捷键

    /// 安装最小主菜单：菜单栏常驻（accessory）应用没有可见菜单栏，
    /// 但仍需要主菜单来承接 ⌘, / ⌘W / ⌘Q / ⌘⌥Q 以及文本框的 ⌘C/⌘V/⌘A。
    @MainActor
    private func installMainMenu() {
        let mainMenu = NSMenu()

        // 应用菜单
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu

        let settings = NSMenuItem(title: "设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())

        let collapseQ = NSMenuItem(title: "收起到后台", action: #selector(menuCollapseToBackground), keyEquivalent: "q")
        collapseQ.target = self
        appMenu.addItem(collapseQ)

        let collapseW = NSMenuItem(title: "关闭窗口并收起", action: #selector(menuCollapseToBackground), keyEquivalent: "w")
        collapseW.target = self
        appMenu.addItem(collapseW)
        appMenu.addItem(.separator())

        let quit = NSMenuItem(title: "彻底退出饮刻", action: #selector(menuQuit), keyEquivalent: "q")
        quit.keyEquivalentModifierMask = [.command, .option]
        quit.target = self
        appMenu.addItem(quit)

        // 编辑菜单（文本框剪贴板/全选依赖）
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "编辑")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        NSApp.mainMenu = mainMenu
    }

    @MainActor @objc private func menuOpenSettings() {
        container?.model.openSettings()
    }

    @MainActor @objc private func menuCollapseToBackground() {
        container?.collapseToBackground()
    }

    @MainActor @objc private func menuQuit() {
        allowTermination = true
        NSApp.terminate(nil)
    }

    /// ⌘Q 默认收起到后台常驻；只有菜单栏右键「彻底退出」授权后才真正退出。
    /// 伦理红线：⌘Q 始终有响应（收起到后台，不困住用户），全屏遮罩期间同样可用。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if allowTermination { return .terminateNow }
        Task { @MainActor [weak self] in
            self?.container?.collapseToBackground()
        }
        return .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    @MainActor
    private func presentFatal(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "饮刻无法启动"
        alert.informativeText = """
        \(error.localizedDescription)

        数据目录：\(AppPaths.standard().baseDirectory.path)
        应用不会删除你的数据；请检查目录权限或磁盘空间后重试。
        """
        alert.alertStyle = .critical
        alert.addButton(withTitle: "退出")
        alert.runModal()
        allowTermination = true
        NSApp.terminate(nil)
    }
}
