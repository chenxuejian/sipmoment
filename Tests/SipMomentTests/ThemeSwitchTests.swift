import Foundation
import AppKit
@testable import SipMomentKit

/// 主题切换回归测试：覆盖两处历史缺陷的根因与修复。
///
/// 缺陷 1（设置页切主题无效）：`AppModel.saveSettings` 曾在 `settingsStore.update()` 之后
/// 才读取 `container.settingsStore.settings` 作为 previous，而 `update()` 内部已把缓存替换为
/// 新值，导致 `previous == new` 恒成立、`applySettingsSideEffects` 的外观 diff 检查永远失效。
/// 本文件用「update 前捕获 previous」的修复模式做行为回归。
///
/// 缺陷 2（界面颜色不随外观刷新）：`layer?.backgroundColor = color.cgColor` 在赋值时刻固化为
/// 静态 CGColor，外观切换后过期。修复为 `ThemeView`（viewDidChangeEffectiveAppearance 时
/// 在 performAsCurrentDrawingAppearance 内重设），本文件验证其动态色解析行为。
enum ThemeSwitchTests {

    /// 与 PersistenceTests 相同的临时数据库构造（隔离真实用户数据）。
    private static func makeDB() throws -> (db: Database, tmp: URL) {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("sipmoment-theme-test-\(UUID().uuidString)")
        let paths = AppPaths(baseDirectory: tmp)
        try paths.prepare()
        let db = try Database(path: paths.databaseURL.path)
        try Migrations.migrate(db)
        return (db, tmp)
    }

    static var suite: TestSuite {
        TestSuite(name: "ThemeSwitch", cases: [

            TestCase(name: "SettingsStore.update 后缓存即新值（previous 时序回归的根因证据）") {
                let (db, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let store = SettingsStore(database: db)
                try expectEqual(store.settings.general.appearanceMode, .system, "默认应为跟随系统")

                var next = store.settings
                next.general.appearanceMode = .dark
                _ = try store.update(next)

                // update() 内部 `cached = newSettings`：此后读取的 settings 已是新值。
                // 若在 update 之后才捕获 previous，将与 new 恒相等，diff 检查失效。
                try expectEqual(store.settings.general.appearanceMode, .dark, "update 后缓存应立即为新值")
                try expect(store.settings.general.appearanceMode != .system, "缓存已不是旧值")
            },

            TestCase(name: "修复模式：update 前捕获 previous，外观 diff 检测生效") {
                let (db, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let store = SettingsStore(database: db)

                var next = store.settings
                next.general.appearanceMode = .light

                // 复现 AppModel.saveSettings 的修复顺序：先捕获 previous，再 update。
                let previous = store.settings
                let saved = try store.update(next)

                // diff 检查（与 AppContainer.applySettingsSideEffects 同逻辑）应判定为变化。
                try expect(previous.general.appearanceMode != saved.general.appearanceMode,
                           "外观模式变化时 diff 检查必须为 true（修复前恒为 false）")
                try expectEqual(saved.general.appearanceMode, .light)
            },

            TestCase(name: "未改外观时 diff 检查为 false（避免无谓重应用）") {
                let (db, tmp) = try makeDB()
                defer { try? FileManager.default.removeItem(at: tmp) }
                let store = SettingsStore(database: db)

                var next = store.settings
                next.goal.dailyGoalMl = 2500

                let previous = store.settings
                let saved = try store.update(next)

                try expectEqual(previous.general.appearanceMode, saved.general.appearanceMode,
                                "仅改目标不改外观时 diff 应为 false")
                try expectEqual(saved.goal.dailyGoalMl, 2500)
            },

            TestCase(name: "ThemeView 在浅色外观下解析动态色为浅色值") {
                try MainActor.assumeIsolated {
                    let view = ThemeView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
                    view.backgroundColor = SipTheme.Color.surfaceSunken
                    view.appearance = NSAppearance(named: .aqua)

                    // surfaceSunken 浅色 = 0xF5F5F7（动态色按当前外观解析）
                    let expected = NSColor(srgbRed: 0xF5 / 255.0, green: 0xF5 / 255.0, blue: 0xF7 / 255.0, alpha: 1)
                    let actual = view.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }
                    _ = try expectNotNil(actual, "ThemeView 应已解析并设置背景色")
                    try expect(colorsEqual(actual, expected),
                                "浅色外观下应解析为浅色值，实际 \(String(describing: actual))")
                }
            },

            TestCase(name: "ThemeView 在深色外观下解析动态色为深色值（stale 修复核心）") {
                try MainActor.assumeIsolated {
                    let view = ThemeView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
                    view.backgroundColor = SipTheme.Color.surfaceSunken
                    view.appearance = NSAppearance(named: .darkAqua)

                    // surfaceSunken 深色 = 0x1C1C1E
                    let expected = NSColor(srgbRed: 0x1C / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1)
                    let actual = view.layer?.backgroundColor.flatMap { NSColor(cgColor: $0) }
                    _ = try expectNotNil(actual, "ThemeView 应已解析并设置背景色")
                    try expect(colorsEqual(actual, expected),
                                "深色外观下应解析为深色值，实际 \(String(describing: actual))")
                }
            },

            TestCase(name: "ThemeView 描边色同样随外观解析（卡片 border 场景）") {
                try MainActor.assumeIsolated {
                    let view = ThemeView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
                    view.borderColor = SipTheme.Color.separatorStrong
                    view.appearance = NSAppearance(named: .darkAqua)

                    let actual = view.layer?.borderColor
                    _ = try expectNotNil(actual, "ThemeView 应已解析并设置描边色")
                    // 与浅色解析结果不同即证明按外观动态解析（separatorStrong 为动态色）
                    let lightView = ThemeView(frame: NSRect(x: 0, y: 0, width: 10, height: 10))
                    lightView.borderColor = SipTheme.Color.separatorStrong
                    lightView.appearance = NSAppearance(named: .aqua)
                    try expectNotEqual(actual, lightView.layer?.borderColor,
                                       "深色与浅色描边解析结果应不同")
                }
            },
        ])
    }

    /// NSColor 相等比较（带浮点容差，统一到 sRGB 空间）。
    private static func colorsEqual(_ a: NSColor?, _ b: NSColor?) -> Bool {
        guard let a, let b else { return a == b }
        guard let ca = a.usingColorSpace(.sRGB),
              let cb = b.usingColorSpace(.sRGB) else { return false }
        let tolerance: CGFloat = 0.02
        return abs(ca.redComponent - cb.redComponent) < tolerance
            && abs(ca.greenComponent - cb.greenComponent) < tolerance
            && abs(ca.blueComponent - cb.blueComponent) < tolerance
            && abs(ca.alphaComponent - cb.alphaComponent) < tolerance
    }
}