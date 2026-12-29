import AppKit

/// 主菜单构建：菜单栏常驻（accessory）应用没有可见菜单栏，
/// 但仍需要主菜单来承接 ⌘, / ⌘H / ⌘W / ⌘Q 以及文本框的 ⌘C/⌘V/⌘A。
///
/// 快捷键约定（v2.11 起）：
/// - ⌘Q：退出后台进程（与主面板「退出后台」按钮、菜单栏右键「退出后台」走同一条退出路径）
/// - ⌘H / ⌘W：收起到后台常驻（不退出进程）
/// - ⌘,：打开设置
@MainActor
enum AppMenuBuilder {

    static let settingsTitle = "设置…"
    static let collapseTitle = "收起到后台"
    static let closeAndCollapseTitle = "关闭窗口并收起"
    static let quitTitle = "退出饮刻"

    static func make(target: AnyObject,
                     openSettings: Selector,
                     collapseToBackground: Selector,
                     quit: Selector) -> NSMenu {
        let mainMenu = NSMenu()

        // 应用菜单
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu

        let settings = NSMenuItem(title: settingsTitle, action: openSettings, keyEquivalent: ",")
        settings.target = target
        appMenu.addItem(settings)
        appMenu.addItem(.separator())

        let collapse = NSMenuItem(title: collapseTitle, action: collapseToBackground, keyEquivalent: "h")
        collapse.keyEquivalentModifierMask = [.command]
        collapse.target = target
        appMenu.addItem(collapse)

        let closeCollapse = NSMenuItem(title: closeAndCollapseTitle, action: collapseToBackground, keyEquivalent: "w")
        closeCollapse.keyEquivalentModifierMask = [.command]
        closeCollapse.target = target
        appMenu.addItem(closeCollapse)
        appMenu.addItem(.separator())

        // ⌘Q 强制退出后台进程：与主面板「退出后台」按钮共用同一退出入口
        let quitItem = NSMenuItem(title: quitTitle, action: quit, keyEquivalent: "q")
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = target
        appMenu.addItem(quitItem)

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

        return mainMenu
    }
}
