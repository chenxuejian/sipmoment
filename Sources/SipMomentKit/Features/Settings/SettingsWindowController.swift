import Foundation
import AppKit
import Combine
import UniformTypeIdentifiers

// MARK: - 设置窗口

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {

    private var window: NSWindow?
    private var settingsVC: SettingsView?
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func show() {
        if let window = window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let settingsVC = SettingsView(model: model)
        self.settingsVC = settingsVC
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "饮刻 设置"
        newWindow.contentView = settingsVC.view
        newWindow.contentMinSize = NSSize(width: 680, height: 560)
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        // Esc 关闭设置窗口（收起到后台，不退出程序）
        newWindow.standardWindowButton(.closeButton)?.keyEquivalent = "\u{1b}"
        newWindow.center()
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = newWindow
    }

    func close() {
        window?.close()
    }
}
