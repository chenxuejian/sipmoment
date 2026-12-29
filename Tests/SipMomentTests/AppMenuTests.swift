import Foundation
import AppKit
@testable import SipMomentKit

/// 「退出后台」与 ⌘Q 快捷键一致性回归测试：
/// 主菜单 ⌘Q 必须绑定退出（而非收起到后台），收起到后台保留在 ⌘H / ⌘W，
/// 并且终止委托不再把 ⌘Q 拦截成「收起到后台」。
enum AppMenuTests {

    private final class DummyTarget: NSObject {
        @objc func openSettings() {}
        @objc func collapseToBackground() {}
        @objc func quit() {}
    }

    private static func makeMenu(target: DummyTarget) -> NSMenu {
        MainActor.assumeIsolated {
            AppMenuBuilder.make(
                target: target,
                openSettings: #selector(DummyTarget.openSettings),
                collapseToBackground: #selector(DummyTarget.collapseToBackground),
                quit: #selector(DummyTarget.quit)
            )
        }
    }

    static var suite: TestSuite {
        TestSuite(name: "AppMenu", cases: [

            TestCase(name: "主菜单 ⌘Q 绑定「退出饮刻」，不再占用为「收起到后台」") {
                let target = DummyTarget()
                let menu = makeMenu(target: target)
                let appMenu = try expectNotNil(menu.items.first?.submenu, "应有应用菜单")

                let quitItem = try expectNotNil(
                    appMenu.items.first { $0.keyEquivalent == "q" },
                    "应存在 ⌘Q 菜单项"
                )
                try expectEqual(quitItem.title, AppMenuBuilder.quitTitle)
                try expectEqual(quitItem.title, "退出饮刻")
                try expectEqual(quitItem.keyEquivalentModifierMask, [.command], "⌘Q 不应带 Option 等修饰键")
                try expectEqual(quitItem.action, #selector(DummyTarget.quit))
                try expect((quitItem.target as? DummyTarget) === target)

                let collapseItems = appMenu.items.filter { $0.action == #selector(DummyTarget.collapseToBackground) }
                try expect(!collapseItems.isEmpty, "应保留收起到后台菜单项")
                try expect(collapseItems.allSatisfy { $0.keyEquivalent != "q" },
                           "收起到后台不得再占用 ⌘Q")
            },

            TestCase(name: "收起到后台使用 ⌘H / ⌘W，设置使用 ⌘,，退出与收起动作彼此独立") {
                let target = DummyTarget()
                let menu = makeMenu(target: target)
                let appMenu = try expectNotNil(menu.items.first?.submenu)

                let settings = try expectNotNil(appMenu.items.first { $0.keyEquivalent == "," })
                try expectEqual(settings.action, #selector(DummyTarget.openSettings))
                try expectEqual(settings.keyEquivalentModifierMask, [.command])

                let collapse = appMenu.items.filter { $0.action == #selector(DummyTarget.collapseToBackground) }
                let keys = Set(collapse.map { $0.keyEquivalent })
                try expect(keys.contains("h"), "收起到后台应绑定 ⌘H")
                try expect(keys.contains("w"), "关闭窗口并收起应绑定 ⌘W")
                try expect(collapse.allSatisfy { $0.keyEquivalentModifierMask == [.command] })

                let quit = try expectNotNil(appMenu.items.first { $0.action == #selector(DummyTarget.quit) })
                try expectEqual(quit.keyEquivalent, "q")
                try expect(collapse.allSatisfy { $0.action != quit.action }, "收起与退出必须是不同动作")
            },

            TestCase(name: "终止委托返回 terminateNow：⌘Q 强制退出而非收起到后台") {
                let delegate = AppDelegate()
                let reply = delegate.applicationShouldTerminate(NSApplication.shared)
                try expectEqual(reply, .terminateNow, "⌘Q 应直接结束进程，不得返回 terminateCancel")
                try expect(!delegate.applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared),
                           "关闭窗口后仍应常驻后台，只有显式退出才结束进程")
            },
        ])
    }
}
