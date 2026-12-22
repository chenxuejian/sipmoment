import Foundation
import AppKit

/// 前台应用监视器。**只读 Bundle ID**（C6：不读窗口标题、不读屏幕内容、不读音频）。
@MainActor
final class FrontmostAppMonitor {

    private(set) var frontmostBundleID: String?

    var onEvent: ((ReminderEvent) -> Void)?

    private var observer: NSObjectProtocol?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        if let observer = observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observer = nil
        started = false
    }

    func refresh() {
        let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard bundleID != frontmostBundleID else { return }
        frontmostBundleID = bundleID
        onEvent?(.frontmostAppChanged(bundleID: bundleID))
    }

    /// 当前前台应用的显示名（设置页「从当前前台应用添加」用）。
    static func currentFrontmostApp() -> (bundleID: String, name: String)? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let bundleID = app.bundleIdentifier else { return nil }
        return (bundleID, app.localizedName ?? bundleID)
    }
}
