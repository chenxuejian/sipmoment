import Foundation
import AppKit

/// 悬浮卡与全屏窗的统一生命周期（**唯一持有 `NSWindow` 的地方**）。
///
/// 硬约束：
/// - 悬浮卡不抢焦点：`NSPanel` + `.nonactivatingPanel` + `canBecomeKey = false`
/// - 全屏严格模式：`level = `.screenSaver``、`collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, ...]`、多屏每屏一个窗
/// - **绝不使用**系统演示模式 / 显示器捕获 API（会锁掉 ⌘Q 与 ⌘Tab，违反伦理红线）
/// - 不拦截键鼠
///
/// 注意：OverlayViews 已转为纯 AppKit 实现，不再使用 NSHostingView 嵌入 SwiftUI。

@MainActor
final class OverlayWindowController: NSObject, OverlayPresenting {

    enum Action {
        /// 携带来源检查点 ID，避免多任务同时活跃时误操作到其他提醒
        case log(Int, checkpointID: String?)
        case complete(checkpointID: String?)
        /// v2.12：聚合列表「全部完成」，一次处理组内全部检查点
        case completeAll([String])
        case snooze(Int, checkpointID: String?)
        case skip(checkpointID: String?)
        case exitStrictMode
        case dismissFloatingCard
        /// v3.4：统一强弹窗中逐项启用 / 关闭提醒项（写回 taskConfigs[id].enabled）。
        case toggleStrongPopupItem(TaskID, Bool)
        /// v3.4：打开「统一处理提醒」中心（可重新启用已关闭的提醒项）。
        case openBatchCenter
    }

    var onAction: ((Action) -> Void)?
    /// 由 AppContainer 注入：读取当前当日实际饮水状态行（与 ProgressService.snapshot 同源）。
    var statusTextProvider: (() -> String)?

    private var floatingPanel: FloatingCardPanel?
    private var floatingCardView: FloatingCardView?
    private var fullScreenWindows: [WindowID: [NSWindow]] = [:]
    private var fullScreenViewModels: [WindowID: BreakViewModel] = [:]
    private var currentFullScreenRequest: FullScreenRequest?
    private var screenObserver: NSObjectProtocol?

    // v3.1：统一处理提醒（强弹窗）
    private var reminderBatchWindow: ReminderBatchWindow?
    private var reminderBatchView: ReminderBatchOverlayView?

    private let log = AppLog(category: "overlay")

    override init() {
        super.init()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.handleScreenChange() }
        }
    }

    deinit {
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var hasFullScreenWindow: Bool { !fullScreenWindows.isEmpty }

    // MARK: - 悬浮卡（不抢焦点）

    @discardableResult
    func showFloatingCard(_ delivery: Delivery, autoDismissAfter: TimeInterval) -> Bool {
        dismissFloatingCard()

        // 330×256：容纳标题、2 行正文、状态行、三档容量按钮行、稍后按钮行、进度条与倒计时标签且不重叠
        let size = NSSize(width: 330, height: 256)
        let screen = NSScreen.main ?? NSScreen.screens.first
        let origin = floatingOrigin(size: size, on: screen)

        let panel = FloatingCardPanel(
            contentRect: NSRect(origin: origin, size: size),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        // Use pure AppKit view instead of NSHostingView
        let cardView = FloatingCardView(
            delivery: delivery,
            autoDismissAfter: autoDismissAfter,
            onLog: { [weak self] amount in self?.onAction?(.log(amount, checkpointID: delivery.checkpointID)) },
            onSnooze: { [weak self] minutes in self?.onAction?(.snooze(minutes, checkpointID: delivery.checkpointID)) },
            onClose: { [weak self] in
                self?.dismissFloatingCard()
                self?.onAction?(.dismissFloatingCard)
            }
        )
        if delivery.taskID == TaskIDs.water, let status = statusTextProvider?() {
            cardView.updateStatus(status)
        }
        cardView.frame = NSRect(origin: .zero, size: size)
        panel.contentView = cardView
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()

        floatingPanel = panel
        floatingCardView = cardView
        log.event("floatingCardShown", checkpointID: delivery.checkpointID)
        return true
    }

    func dismissFloatingCard() {
        floatingPanel?.orderOut(nil)
        floatingPanel?.close()
        floatingPanel = nil
        floatingCardView = nil
    }

    private func floatingOrigin(size: NSSize, on screen: NSScreen?) -> NSPoint {
        guard let frame = screen?.visibleFrame else { return NSPoint(x: 200, y: 200) }
        return NSPoint(x: frame.maxX - size.width - 24, y: frame.maxY - size.height - 24)
    }

    // MARK: - 全屏严格模式

    @discardableResult
    func presentFullScreen(_ request: FullScreenRequest) -> WindowID {
        dismissAllFullScreen()
        currentFullScreenRequest = request

        let viewModel = BreakViewModel(request: request)
        if request.taskID == TaskIDs.water {
            viewModel.statusText = statusTextProvider?()
        }
        viewModel.onConfirm = { [weak self] in
            if request.shouldLogWater {
                self?.onAction?(.log(request.confirmAmountMl, checkpointID: request.checkpointID))
            } else {
                self?.onAction?(.complete(checkpointID: request.checkpointID))
            }
        }
        viewModel.onQuickLog = { [weak self] amount in
            guard let self = self else { return }
            // 点击即记并关窗（双保险）：
            // 1) `.log` → AppModel.log 同步写入饮水记录并刷新进度，随后异步派发 `.userLogged`；
            //    对 `.escalated` 检查点，reducer 会将其置为 `.completed` 终态（无出边，reconcileWakeups 不会重拉），
            //    并发出 `.dismissFullScreen` 与取消窗口唤醒。
            // 2) `.userLogged` 在 Task 中异步执行，且 debug 入口或 activeCheckpoint 不匹配时状态机未必发出关窗副作用，
            //    因此这里同步兜底关闭本 windowID，杜绝「记了水但全屏仍开着」。
            //    `dismissFullScreen` 幂等，状态机随后的二次关闭为安全空操作。
            self.onAction?(.log(amount, checkpointID: request.checkpointID))
            self.dismissFullScreen(windowID: request.windowID)
        }
        // v2.12 聚合模式：「全部完成」一次回调组内全部检查点，由 AppModel 逐个派发 userLogged。
        // v3.4 Digest 模式同样使用该回调，由视图按当前可见项计算 ID 集合。
        viewModel.onCompleteAll = { [weak self] checkpointIDs in
            self?.onAction?(.completeAll(checkpointIDs))
        }
        // v3.4：逐项开关写回设置；关闭后该提醒项不再出现在强弹窗中。
        viewModel.onToggleItem = { [weak self] taskID, enabled in
            self?.onAction?(.toggleStrongPopupItem(taskID, enabled))
        }
        viewModel.onOpenBatchCenter = { [weak self] in
            self?.onAction?(.openBatchCenter)
        }
        viewModel.onSnooze = { [weak self] in
            self?.onAction?(.snooze(request.snoozeMinutes, checkpointID: request.checkpointID))
        }
        viewModel.onSkip = { [weak self] in
            self?.onAction?(.skip(checkpointID: request.checkpointID))
        }
        viewModel.onExitStrictMode = { [weak self] in
            self?.onAction?(.exitStrictMode)
        }
        fullScreenViewModels[request.windowID] = viewModel

        var windows: [NSWindow] = []
        for screen in NSScreen.screens {
            let window = makeBreakWindow(for: screen, viewModel: viewModel)
            windows.append(window)
        }
        if windows.isEmpty, let screen = NSScreen.main {
            windows.append(makeBreakWindow(for: screen, viewModel: viewModel))
        }
        fullScreenWindows[request.windowID] = windows

        activateApp()
        for window in windows {
            window.makeKeyAndOrderFront(nil)
        }
        viewModel.start()
        log.event("fullScreenPresented", checkpointID: request.checkpointID)
        return request.windowID
    }

    private func makeBreakWindow(for screen: NSScreen, viewModel: BreakViewModel) -> NSWindow {
        let window = FullScreenBreakWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.setFrame(screen.frame, display: true)

        // Use pure AppKit view instead of NSHostingView
        let breakView = FullScreenBreakView(viewModel: viewModel)
        breakView.frame = NSRect(origin: .zero, size: screen.frame.size)
        window.contentView = breakView
        return window
    }

    /// 饮水记录变化时同步刷新正在展示的全屏强弹窗与悬浮卡状态数字。
    func refreshStatus() {
        guard let status = statusTextProvider?() else { return }
        for (windowID, viewModel) in fullScreenViewModels where viewModel.request.taskID == TaskIDs.water {
            guard fullScreenWindows[windowID] != nil else { continue }
            viewModel.statusText = status
        }
        floatingCardView?.updateStatus(status)
    }

    func dismissFullScreen(windowID: WindowID) {
        guard let windows = fullScreenWindows[windowID] else { return }
        fullScreenViewModels[windowID]?.stop()
        fullScreenViewModels.removeValue(forKey: windowID)
        for window in windows {
            window.orderOut(nil)
            window.close()
        }
        fullScreenWindows.removeValue(forKey: windowID)
        if windowID == currentFullScreenRequest?.windowID {
            currentFullScreenRequest = nil
        }
        if fullScreenWindows.isEmpty {
            NSApp.hide(nil)
        }
        log.event("fullScreenDismissed", checkpointID: windowID)
    }

    func dismissAllFullScreen() {
        for windowID in Array(fullScreenWindows.keys) {
            dismissFullScreen(windowID: windowID)
        }
        for (_, viewModel) in fullScreenViewModels {
            viewModel.stop()
        }
        fullScreenViewModels.removeAll()
        fullScreenWindows.removeAll()
        currentFullScreenRequest = nil
    }

    // MARK: - 统一处理提醒（强弹窗，v3.1）

    /// 是否正展示「统一处理提醒」强弹窗。
    var hasReminderBatchWindow: Bool { reminderBatchWindow != nil }

    /// 展示「统一处理提醒」强弹窗（主屏全屏遮罩 + 中央卡片），返回窗口 ID。
    ///
    /// - 同一时间只保留一个；重复调用先关闭旧的。
    /// - 保存 / 统一确认由 `onSubmit` 同步处理并返回反馈；点取消或保存成功自动关闭后回调 `onClose`。
    @discardableResult
    func presentReminderBatch(session: ReminderBatchSession,
                              onSubmit: @escaping (ReminderBatchSubmission) -> ReminderBatchOutcome,
                              onClose: @escaping (_ cancelled: Bool) -> Void) -> WindowID {
        dismissReminderBatch()

        let view = ReminderBatchOverlayView(session: session, onSubmit: onSubmit) { [weak self] cancelled in
            // 视图层已保证只回调一次；这里再兜底关闭窗口并转发
            self?.dismissReminderBatch()
            onClose(cancelled)
        }
        reminderBatchView = view

        let screen = NSScreen.main ?? NSScreen.screens.first
        let frame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let window = ReminderBatchWindow(contentRect: frame,
                                         styleMask: [.borderless],
                                         backing: .buffered,
                                         defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.setFrame(frame, display: true)
        view.frame = NSRect(origin: .zero, size: frame.size)
        window.contentView = view
        window.onEscape = { [weak view] in view?.handleEscape() }

        reminderBatchWindow = window
        activateApp()
        window.makeKeyAndOrderFront(nil)
        log.event("reminderBatchPresented", checkpointID: "batch")
        return "batch-window"
    }

    /// 关闭「统一处理提醒」强弹窗（幂等）。
    func dismissReminderBatch() {
        guard let window = reminderBatchWindow else { return }
        reminderBatchWindow = nil
        reminderBatchView = nil
        window.onEscape = nil
        window.orderOut(nil)
        window.close()
        if fullScreenWindows.isEmpty {
            NSApp.hide(nil)
        }
        log.event("reminderBatchDismissed", checkpointID: "batch")
    }

    private func handleScreenChange() {
        guard let request = currentFullScreenRequest else { return }
        let viewModel = fullScreenViewModels[request.windowID]
        for (_, windows) in fullScreenWindows {
            for window in windows {
                window.orderOut(nil)
                window.close()
            }
        }
        fullScreenWindows.removeAll()

        guard let model = viewModel else { return }
        var windows: [NSWindow] = []
        for screen in NSScreen.screens {
            windows.append(makeBreakWindow(for: screen, viewModel: model))
        }
        fullScreenWindows[request.windowID] = windows
        activateApp()
        for window in windows {
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func activateApp() {
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

/// 统一处理提醒窗口：可成为 key（下拉 / 勾选可交互）；Esc 走取消流程。
final class ReminderBatchWindow: NSWindow {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        // Esc：关闭 / 取消（有未保存修改时先进二次确认）
        if event.keyCode == 53 {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}

/// 严格模式需要 key（⌘Q 才可用）。
final class FullScreenBreakWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// 悬浮卡面板：不抢焦点（`canBecomeKey = false` + `.nonactivatingPanel`）。
final class FloatingCardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
