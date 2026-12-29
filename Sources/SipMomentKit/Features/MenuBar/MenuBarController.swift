import Foundation
import AppKit

/// `NSPopover` 生命周期。Esc 关闭、点击外部关闭（`.transient`）。
/// 原始版本使用 NSHostingController（来自 SwiftUI）嵌入 SwiftUI 视图。
/// 已改为纯 AppKit 实现，使用 PopoverView（NSViewController）。
@MainActor
final class PopoverController {

    private let popover = NSPopover()
    private let model: AppModel
    /// 仅在 UI 走查（SIPMOMENT_DEBUG_OPEN=popover）时承载 PopoverView 的独立窗口。
    private var debugWindow: NSWindow?
    /// 强持有调试窗口的控制器：NSWindow.contentView 只持有 NSView，
    /// 若不保留控制器，其 Combine 订阅会随局部变量释放而立即取消。
    private var debugViewController: PopoverView?

    init(model: AppModel) {
        self.model = model
        // 走查脚本用 .applicationDefined 避免 transient popover 因前台焦点切换自动关闭
        popover.behavior = ProcessInfo.processInfo.environment["SIPMOMENT_DEBUG_OPEN"] == "popover"
            ? .applicationDefined : .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.contentSize = NSSize(width: 360, height: 600)
        // Use pure AppKit view controller instead of NSHostingController
        let popoverVC = PopoverView(model: model)
        popover.contentViewController = popoverVC
    }

    var isShown: Bool { popover.isShown }

    func show(relativeTo button: NSStatusBarButton) {
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
        if let window = popover.contentViewController?.view.window {
            window.makeKey()
        }
    }

    /// 走查专用：菜单栏图标被系统折叠时，用独立窗口呈现同一个 PopoverView 以便截图核验。
    func showInDebugWindow() {
        let vc = PopoverView(model: model)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 600),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "饮刻 · 面板（走查）"
        window.contentMinSize = NSSize(width: 320, height: 480)
        window.contentView = vc.view
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        debugViewController = vc
        debugWindow = window
    }

    func close() {
        popover.performClose(nil)
        debugWindow?.close()
        debugWindow = nil
        debugViewController = nil
    }

    func toggle(relativeTo button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            show(relativeTo: button)
        }
    }
}

/// `NSStatusItem` 拥有者：把 `MenuBarSnapshot` 渲染成进度环图；无通知权限时渲染角标。
@MainActor
final class MenuBarController: NSObject {

    private let statusItem: NSStatusItem
    private var popoverController: PopoverController?
    private var model: AppModel?
    /// 右键「退出后台」的唯一出口：由 AppContainer 接到 `terminateApplication()`，
    /// 与主面板「退出后台」按钮、⌘Q 共用同一条退出路径。
    var onQuitRequest: (() -> Void)?

    private var lastSnapshot: MenuBarSnapshot = .empty
    private var badgeCount: Int = 0

    override init() {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        configureButton()
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.image = ProgressRingRenderer.ringImage(progress: 0, appearance: button.effectiveAppearance)
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(handleClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.toolTip = "饮刻 SipMoment"
        button.setAccessibilityLabel("饮刻")
    }

    func attach(model: AppModel) {
        self.model = model
        self.popoverController = PopoverController(model: model)
    }

    // MARK: 点击

    @objc private func handleClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        if event.type == .rightMouseUp {
            showContextMenu()
            return
        }
        popoverController?.toggle(relativeTo: sender)
    }

    private func showContextMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "打开面板", action: #selector(openPopoverFromMenu), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let settings = NSMenuItem(title: "设置...", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(withTitle: "支持作者…", action: #selector(openDonateFromMenu), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出后台", action: #selector(quitFromMenu), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openPopoverFromMenu() {
        if let button = statusItem.button { popoverController?.show(relativeTo: button) }
    }

    @objc private func openSettingsFromMenu() {
        model?.openSettings()
    }

    @objc private func openDonateFromMenu() {
        model?.openDonate()
    }

    @objc private func quitFromMenu() {
        if let onQuitRequest = onQuitRequest {
            onQuitRequest()
        } else {
            NSApp.terminate(nil)
        }
    }

    // MARK: 渲染

    func update(snapshot: MenuBarSnapshot) {
        lastSnapshot = snapshot
        badgeCount = snapshot.badgeCount
        render()
    }

    func setBadge(_ count: Int) {
        badgeCount = count
        render()
    }

    private func render() {
        guard let button = statusItem.button else { return }
        let progress = lastSnapshot.goalMl > 0
            ? Double(lastSnapshot.drankMl) / Double(lastSnapshot.goalMl)
            : 0

        button.image = ProgressRingRenderer.ringImage(
            progress: progress,
            isPaused: lastSnapshot.isPaused,
            isGoalReached: lastSnapshot.isGoalReached,
            badge: badgeCount,
            appearance: button.effectiveAppearance
        )

        // 角标已由彩色图标右上角的小圆点承载，不再叠加 title 文本，避免重复角标。
        button.title = ""
        button.imagePosition = .imageLeading

        // 降级角标数量仍通过无障碍标签与悬停提示传达，不静默失败。
        let badgeSuffix = badgeCount > 0 ? "，\(badgeCount) 条未读提醒" : ""
        button.setAccessibilityLabel(lastSnapshot.accessibilityLabel + badgeSuffix)
        let tip = lastSnapshot.isPaused ? "饮刻 · 已暂停" : "饮刻 · \(lastSnapshot.percent)%"
        button.toolTip = badgeCount > 0 ? "\(tip) · \(badgeCount) 条未读提醒" : tip
    }

    func showPopover() {
        if ProcessInfo.processInfo.environment["SIPMOMENT_DEBUG_OPEN"] == "popover" {
            popoverController?.showInDebugWindow()
        } else if let button = statusItem.button {
            popoverController?.show(relativeTo: button)
        }
    }

    func closePopover() {
        popoverController?.close()
    }
}
