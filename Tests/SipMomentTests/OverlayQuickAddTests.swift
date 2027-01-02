import Foundation
import AppKit
@testable import SipMomentKit

/// 覆盖 AppKit 悬浮视图层：全屏强弹窗三档按钮、悬浮卡点击关窗与防重入、非喝水任务布局。
/// 仅依赖 `SipMomentKit` 的 internal 类型（`@testable import`），不触碰真实数据库。
enum OverlayQuickAddTests {

    @MainActor
    private static func makeRequest(taskID: TaskID = TaskIDs.water,
                                    confirmAmountMl: Int = 30,
                                    shouldLogWater: Bool = true,
                                    countdownSeconds: Int = 0,
                                    title: String? = nil,
                                    quickAddMlOptions: [Int] = []) -> FullScreenRequest {
        FullScreenRequest(
            windowID: "win-\(taskID)",
            checkpointID: "cp-\(taskID)",
            taskID: taskID,
            headline: "测试标题",
            detail: "测试说明",
            countdownSeconds: countdownSeconds,
            unlockableAt: Date(),
            confirmAmountMl: confirmAmountMl,
            snoozeMinutes: 10,
            confirmButtonTitle: title,
            shouldLogWater: shouldLogWater,
            quickAddMlOptions: quickAddMlOptions
        )
    }

    @MainActor
    private static func allButtons(in view: NSView) -> [NSButton] {
        var out: [NSButton] = []
        if let button = view as? NSButton { out.append(button) }
        for sub in view.subviews { out.append(contentsOf: allButtons(in: sub)) }
        return out
    }

    @MainActor
    private static func findButton(_ title: String, in view: NSView) -> NSButton? {
        allButtons(in: view).first { $0.title == title || $0.accessibilityLabel() == title }
    }

    @MainActor
    private static func makeDelivery(taskID: TaskID) -> Delivery {
        Delivery(
            id: "delivery-\(taskID)-1",
            kind: .floatingCard,
            taskID: taskID,
            checkpointID: "cp-\(taskID)",
            title: "测试提醒",
            body: "该喝水了",
            actions: [.snooze, .skip],
            createdAt: Date()
        )
    }

    static var suite: TestSuite {
        TestSuite(name: "OverlayQuickAdd", cases: [
            TestCase(name: "喝水全屏强弹窗渲染 +30/+50/+100 ml 三档按钮且隐藏单一确认按钮") {
                try MainActor.assumeIsolated {
                    let request = makeRequest()
                    let vm = BreakViewModel(request: request)
                    let view = FullScreenBreakView(viewModel: vm)
                    let titles = allButtons(in: view).map { $0.title }
                    try expect(titles.contains("+30 ml"), "缺少 +30 ml 按钮：\(titles)")
                    try expect(titles.contains("+50 ml"), "缺少 +50 ml 按钮：\(titles)")
                    try expect(titles.contains("+100 ml"), "缺少 +100 ml 按钮：\(titles)")
                    try expect(!titles.contains(where: { $0.contains("250") }), "界面不应出现 250 文案：\(titles)")
                    let quickButtons = allButtons(in: view).filter { ["+30 ml", "+50 ml", "+100 ml"].contains($0.title) }
                    try expectEqual(quickButtons.count, 3, "三档按钮数量")
                    try expectEqual(quickButtons.map { $0.tag }, [30, 50, 100], "按钮 tag 与容量对应")
                    try expect(quickButtons.allSatisfy { $0.isEnabled }, "倒计时为 0 时三档按钮应可用")
                    try expectEqual(quickButtons.map { $0.isHidden }, [false, false, false], "三档按钮不应隐藏")
                    view.layoutSubtreeIfNeeded()
                    try expect(!view.hasAmbiguousLayout, "喝水全屏布局不应存在歧义约束")
                }
            },

            TestCase(name: "喝水全屏强弹窗倒计时未结束时三档按钮禁用且点击不记录") {
                try MainActor.assumeIsolated {
                    let request = makeRequest(countdownSeconds: 3)
                    let vm = BreakViewModel(request: request)
                    let view = FullScreenBreakView(viewModel: vm)
                    var logged: [Int] = []
                    vm.onQuickLog = { logged.append($0) }
                    let quickButtons = allButtons(in: view).filter { ["+30 ml", "+50 ml", "+100 ml"].contains($0.title) }
                    try expectEqual(quickButtons.count, 3)
                    try expect(quickButtons.allSatisfy { !$0.isEnabled }, "锁定状态下三档按钮应禁用")
                    for button in quickButtons { button.performClick(nil) }
                    try expectEqual(logged, [], "锁定状态下点击不应触发记录")
                    vm.isUnlocked = true
                    try expect(quickButtons.allSatisfy { $0.isEnabled }, "解锁后三档按钮应恢复可用")
                    for button in quickButtons { button.performClick(nil) }
                    try expectEqual(logged, [30, 50, 100], "解锁后点击应记录对应容量")
                }
            },

            TestCase(name: "全屏控制器点击三档后先派发 log 再同步关窗，重复 dismiss 幂等") {
                try MainActor.assumeIsolated {
                    _ = NSApplication.shared
                    let request = makeRequest(quickAddMlOptions: [30, 50, 100])
                    let controller = OverlayWindowController()
                    var actions: [String] = []
                    controller.onAction = { action in
                        switch action {
                        case .log(let ml, _): actions.append("log(\(ml))")
                        case .complete(let checkpointID): actions.append("complete(\(checkpointID ?? "nil"))")
                        case .completeAll(let ids): actions.append("completeAll(\(ids.joined(separator: ",")))")
                        case .snooze(let m, _): actions.append("snooze(\(m))")
                        case .skip(_): actions.append("skip")
                        case .exitStrictMode: actions.append("exit")
                        case .dismissFloatingCard: actions.append("dismissFloatingCard")
                        case .toggleStrongPopupItem(let id, let on): actions.append("toggle(\(id),\(on))")
                        case .openBatchCenter: actions.append("openBatchCenter")
                        }
                    }
                    _ = controller.presentFullScreen(request)
                    try expect(controller.hasFullScreenWindow, "presentFullScreen 后应持有全屏窗")
                    guard let window = NSApp.windows.first(where: { $0.level == .screenSaver && $0.contentView is FullScreenBreakView }),
                          let contentView = window.contentView,
                          let button = findButton("+50 ml", in: contentView) else {
                        throw TestError.assertionFailed("找不到全屏窗内的 +50 ml 按钮")
                    }
                    button.performClick(nil)
                    try expectEqual(actions, ["log(50)"], "点击 +50 ml 应先派发 log(50)")
                    try expect(!controller.hasFullScreenWindow, "点击后应同步关闭全屏窗")
                    controller.dismissFullScreen(windowID: request.windowID)
                    controller.dismissFullScreen(windowID: request.windowID)
                    try expectEqual(actions, ["log(50)"], "二次 dismiss 应为空操作，不应重复派发动作")
                }
            },

            TestCase(name: "非喝水全屏强弹窗保持确认 + 稍后布局且不出现快捷容量按钮") {
                try MainActor.assumeIsolated {
                    let request = makeRequest(taskID: TaskIDs.eyeRest, confirmAmountMl: 250,
                                              shouldLogWater: false, title: "已完成，继续工作")
                    let vm = BreakViewModel(request: request)
                    let view = FullScreenBreakView(viewModel: vm)
                    let titles = allButtons(in: view).map { $0.title }
                    try expect(titles.contains("已完成，继续工作"), "护眼全屏应保留确认按钮：\(titles)")
                    try expect(titles.contains("稍后 10 分钟"), "护眼全屏应保留稍后按钮：\(titles)")
                    try expect(!titles.contains("+30 ml"), "护眼全屏不应出现快捷容量按钮：\(titles)")
                    try expect(!titles.contains(where: { $0.contains("250") }), "护眼全屏不应出现 250 文案：\(titles)")
                    view.layoutSubtreeIfNeeded()
                    try expect(!view.hasAmbiguousLayout, "护眼全屏布局不应存在歧义约束")
                }
            },

            TestCase(name: "悬浮卡喝水点击先 onLog 后 onClose，didClose 期间重复点击不会重复记录") {
                try MainActor.assumeIsolated {
                    var events: [String] = []
                    let card = FloatingCardView(delivery: makeDelivery(taskID: TaskIDs.water), autoDismissAfter: 600,
                                                onLog: { ml in events.append("log(\(ml))") },
                                                onSnooze: { min in events.append("snooze(\(min))") },
                                                onClose: { events.append("close") })
                    let buttons = allButtons(in: card)
                    let titles = buttons.map { $0.title }
                    try expect(titles.contains("+30 ml"), "悬浮卡缺少 +30 ml：\(titles)")
                    try expect(titles.contains("+50 ml"), "悬浮卡缺少 +50 ml：\(titles)")
                    try expect(titles.contains("+100 ml"), "悬浮卡缺少 +100 ml：\(titles)")
                    try expect(!titles.contains(where: { $0.contains("250") }), "悬浮卡不应出现 250 文案：\(titles)")
                    guard let fifty = buttons.first(where: { $0.title == "+50 ml" }) else {
                        throw TestError.assertionFailed("找不到 +50 ml 按钮")
                    }
                    fifty.performClick(nil)
                    try expectEqual(events, ["log(50)", "close"], "点击应先记录再关闭")
                    buttons.first(where: { $0.title == "+30 ml" })?.performClick(nil)
                    buttons.first(where: { $0.title == "+100 ml" })?.performClick(nil)
                    findButton("×", in: card)?.performClick(nil)
                    try expectEqual(events, ["log(50)", "close"], "已关闭后重复点击应被 didClose 拦截")
                    card.layoutSubtreeIfNeeded()
                    try expect(!card.hasAmbiguousLayout, "悬浮卡布局不应存在歧义约束")
                }
            },

            TestCase(name: "非喝水全屏确认按钮派发携带来源 checkpointID 的 complete 动作") {
                try MainActor.assumeIsolated {
                    _ = NSApplication.shared
                    let request = makeRequest(taskID: TaskIDs.pelvicFloor, confirmAmountMl: 250,
                                              shouldLogWater: false, title: "已完成，继续工作")
                    let controller = OverlayWindowController()
                    var actions: [String] = []
                    controller.onAction = { action in
                        switch action {
                        case .log(let ml, _): actions.append("log(\(ml))")
                        case .complete(let checkpointID): actions.append("complete(\(checkpointID ?? "nil"))")
                        case .completeAll(let ids): actions.append("completeAll(\(ids.joined(separator: ",")))")
                        case .snooze(let m, _): actions.append("snooze(\(m))")
                        case .skip(_): actions.append("skip")
                        case .exitStrictMode: actions.append("exit")
                        case .dismissFloatingCard: actions.append("dismissFloatingCard")
                        case .toggleStrongPopupItem(let id, let on): actions.append("toggle(\(id),\(on))")
                        case .openBatchCenter: actions.append("openBatchCenter")
                        }
                    }
                    _ = controller.presentFullScreen(request)
                    let targetView = NSApp.windows
                        .filter { $0.level == .screenSaver }
                        .compactMap { $0.contentView as? FullScreenBreakView }
                        .first { findButton("已完成，继续工作", in: $0) != nil }
                    guard let contentView = targetView,
                          let button = findButton("已完成，继续工作", in: contentView) else {
                        throw TestError.assertionFailed("找不到全屏窗内的「已完成，继续工作」按钮")
                    }
                    button.performClick(nil)
                    try expectEqual(actions, ["complete(cp-pelvicFloor)"], "确认动作应携带来源检查点 ID")
                }
            },

            TestCase(name: "非喝水悬浮卡不提供快捷容量按钮，仅保留关闭与稍后") {
                try MainActor.assumeIsolated {
                    var events: [String] = []
                    let card = FloatingCardView(delivery: makeDelivery(taskID: TaskIDs.eyeRest), autoDismissAfter: 600,
                                                onLog: { events.append("log(\($0))") },
                                                onSnooze: { events.append("snooze(\($0))") },
                                                onClose: { events.append("close") })
                    let titles = allButtons(in: card).map { $0.title }
                    try expect(!titles.contains("+30 ml"), "护眼悬浮卡不应出现快捷容量按钮：\(titles)")
                    try expect(!titles.contains("+50 ml"), "护眼悬浮卡不应出现快捷容量按钮：\(titles)")
                    try expect(!titles.contains("+100 ml"), "护眼悬浮卡不应出现快捷容量按钮：\(titles)")
                    try expect(titles.contains("稍后"), "护眼悬浮卡应保留稍后按钮：\(titles)")
                    try expect(titles.contains("×"), "护眼悬浮卡应保留关闭按钮：\(titles)")
                    findButton("稍后", in: card)?.performClick(nil)
                    try expectEqual(events, ["snooze(10)"], "点击稍后应触发 snooze 回调")
                }
            }
        ])
    }
}
