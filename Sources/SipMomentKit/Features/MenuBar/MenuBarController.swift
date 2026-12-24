import Foundation
import AppKit

/// `NSPopover` 生命周期。Esc 关闭、点击外部关闭（`.transient`）。
/// 原始版本使用 NSHostingController（来自 SwiftUI）嵌入 SwiftUI 视图。
/// 已改为纯 AppKit 实现，使用 PopoverView（NSViewController）。
@MainActor
final class PopoverController {

    private let popover = NSPopover()
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.contentSize = NSSize(width: 336, height: 560)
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

    func close() {
        popover.performClose(nil)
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
    /// 右键「彻底退出」的唯一出口：由 AppContainer 接到 AppDelegate 的授权退出闭包。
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
        button.image = ProgressRingRenderer.ringImage(progress: 0)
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
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "彻底退出", action: #selector(quitFromMenu), keyEquivalent: "")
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
            badge: badgeCount
        )

        if badgeCount > 0 {
            // 无通知权限时的降级角标（不得静默失败）
            button.title = " \(badgeCount)"
            button.imagePosition = .imageLeading
            button.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        } else {
            button.title = ""
        }

        button.setAccessibilityLabel(lastSnapshot.accessibilityLabel)
        button.toolTip = lastSnapshot.isPaused ? "饮刻 · 已暂停" : "饮刻 · \(lastSnapshot.percent)%"
    }

    func showPopover() {
        if let button = statusItem.button {
            popoverController?.show(relativeTo: button)
        }
    }

    func closePopover() {
        popoverController?.close()
    }
}
