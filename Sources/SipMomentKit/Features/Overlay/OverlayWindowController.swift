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
        case log(Int)
        case complete
        case snooze(Int)
        case skip
        case exitStrictMode
        case dismissFloatingCard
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

        let size = NSSize(width: 300, height: 190)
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
            onLog: { [weak self] amount in self?.onAction?(.log(amount)) },
            onSnooze: { [weak self] minutes in self?.onAction?(.snooze(minutes)) },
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
                self?.onAction?(.log(request.confirmAmountMl))
            } else {
                self?.onAction?(.complete)
            }
        }
        viewModel.onSnooze = { [weak self] in
            self?.onAction?(.snooze(request.snoozeMinutes))
        }
        viewModel.onSkip = { [weak self] in
            self?.onAction?(.skip)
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
