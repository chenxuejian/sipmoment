import Foundation
import AppKit
@testable import SipMomentKit

/// v3.4 统一强弹窗 Digest 回归测试：全量提醒项一屏展示、每项独立开关、
/// 关闭后不再出现、原有文案与触发/完成语义保留。
enum StrongPopupDigestTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    // MARK: - 构造辅助

    private static func cp(_ id: String, taskID: TaskID, minute: Int) -> Checkpoint {
        Checkpoint(id: id, taskID: taskID, localDate: day,
                   at: cal.date(on: day, minuteOfDay: minute), kind: .regular, sequence: 0)
    }

    private static func content(_ taskID: TaskID, headline: String, detail: String) -> StrongPopupDigestContent {
        StrongPopupDigestContent(taskID: taskID, headline: headline, detail: detail)
    }

    private static func contents() -> [StrongPopupDigestContent] {
        [
            content(TaskIDs.water, headline: "喝口水，休息 10 秒", detail: "已喝 0 / 2000 ml · 还差 500 ml"),
            content(TaskIDs.eyeRest, headline: "看看远处，放松眼睛", detail: "看看 6 米外 20 秒，让眼睛休息一下。"),
            content(TaskIDs.standUp, headline: "起身活动一下", detail: "站起来走动 1 分钟，放松肩颈与腰背。"),
            content(TaskIDs.stretch, headline: "拉伸一下", detail: "起来做 1 分钟肩颈与腰背拉伸，缓解肌肉紧张。")
        ]
    }

    private static func digestRequest(_ items: [StrongPopupDigestItem],
                                      merged: [MergedReminderItem] = []) -> FullScreenRequest {
        FullScreenRequest(
            windowID: "digest-win",
            checkpointID: "digest-cp",
            taskID: TaskIDs.water,
            headline: "该休息了",
            detail: "以下提醒项已合并为一次弹窗",
            countdownSeconds: 0,
            unlockableAt: Date(),
            confirmAmountMl: 30,
            snoozeMinutes: 10,
            mergedItems: merged,
            digestItems: items
        )
    }

    private static func merged(_ id: String, _ taskID: TaskID) -> MergedReminderItem {
        MergedReminderItem(checkpointID: id, taskID: taskID,
                           allowsStrongPopup: true, shouldLogWater: false,
                           confirmButtonTitle: "已完成，继续工作")
    }

    @MainActor
    private static func allButtons(in view: NSView) -> [NSButton] {
        var out: [NSButton] = []
        if let button = view as? NSButton { out.append(button) }
        for sub in view.subviews { out.append(contentsOf: allButtons(in: sub)) }
        return out
    }

    @MainActor
    private static func allLabels(in view: NSView) -> [NSTextField] {
        var out: [NSTextField] = []
        if let label = view as? NSTextField { out.append(label) }
        for sub in view.subviews { out.append(contentsOf: allLabels(in: sub)) }
        return out
    }

    @MainActor
    private static func allRows(in view: NSView) -> [DigestRowView] {
        var out: [DigestRowView] = []
        if let row = view as? DigestRowView { out.append(row) }
        for sub in view.subviews { out.append(contentsOf: allRows(in: sub)) }
        return out
    }

    @MainActor
    private static func firstScrollView(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView { return scroll }
        for sub in view.subviews {
            if let found = firstScrollView(in: sub) { return found }
        }
        return nil
    }

    // MARK: - 领域层

    static var suite: TestSuite {
        TestSuite(name: "StrongPopupDigest", cases: [

            TestCase(name: "items：按目录顺序只收录已启用项，完整保留原有标题与说明") {
                var settings = AppSettings.default
                settings.reminder.taskConfigs[TaskIDs.stretch]?.enabled = true
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let stand = cp("s1", taskID: TaskIDs.standUp, minute: 630)
                let items = StrongPopupDigest.items(
                    settings: settings, contents: contents(),
                    states: [water.id: .notified(deliveryID: "dw", notifiedAt: water.at, snoozeCount: 0)],
                    checkpoints: [water, stand])
                try expectEqual(items.map(\.taskID),
                                [TaskIDs.water, TaskIDs.eyeRest, TaskIDs.standUp, TaskIDs.stretch],
                                "应按 TaskDisplayCatalog 顺序收录 4 个已启用项")
                try expectEqual(items[0].headline, "喝口水，休息 10 秒", "喝水标题应原文保留")
                try expectEqual(items[0].detail, "已喝 0 / 2000 ml · 还差 500 ml", "喝水说明应原文保留")
                try expectEqual(items[1].headline, "看看远处，放松眼睛", "护眼标题应原文保留")
                try expectEqual(items[3].detail, "起来做 1 分钟肩颈与腰背拉伸，缓解肌肉紧张。",
                                "后开启项的说明也应完整保留")
                try expectEqual(items[0].symbol, "drop.fill", "图标沿用展示目录")
            },

            TestCase(name: "items：needsAction / checkpointID 来自当前 notified / escalated 检查点") {
                let settings = AppSettings.default
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 628)
                let stand = cp("s1", taskID: TaskIDs.standUp, minute: 632)
                let items = StrongPopupDigest.items(
                    settings: settings, contents: contents(),
                    states: [
                        eye.id: .notified(deliveryID: "de", notifiedAt: eye.at, snoozeCount: 0),
                        water.id: .escalated(windowID: "win", shownAt: water.at, unlockableAt: water.at),
                        stand.id: .planned
                    ],
                    checkpoints: [water, eye, stand])
                let waterItem = try expectNotNil(items.first { $0.taskID == TaskIDs.water })
                let eyeItem = try expectNotNil(items.first { $0.taskID == TaskIDs.eyeRest })
                let standItem = try expectNotNil(items.first { $0.taskID == TaskIDs.standUp })
                try expect(waterItem.needsAction, "escalated 项应为待处理")
                try expectEqual(waterItem.checkpointID, "w1")
                try expect(eyeItem.needsAction, "notified 项应为待处理")
                try expectEqual(eyeItem.checkpointID, "e1")
                try expect(!standItem.needsAction, "planned 项不应为待处理")
                try expectNil(standItem.checkpointID, "planned 项不应带检查点 ID")
            },

            TestCase(name: "items：关闭的提醒项不进入列表，重新启用后恢复（独立开关语义）") {
                var settings = AppSettings.default
                let items0 = StrongPopupDigest.items(settings: settings, contents: contents(),
                                                     states: [:], checkpoints: [])
                try expect(!items0.map(\.taskID).contains(TaskIDs.stretch), "默认关闭的拉伸不应出现")

                settings.reminder.taskConfigs[TaskIDs.eyeRest]?.enabled = false
                let items1 = StrongPopupDigest.items(settings: settings, contents: contents(),
                                                     states: [:], checkpoints: [])
                try expect(!items1.map(\.taskID).contains(TaskIDs.eyeRest), "关闭后护眼不再出现在强弹窗中")
                try expectEqual(items1.map(\.taskID), [TaskIDs.water, TaskIDs.standUp])

                settings.reminder.taskConfigs[TaskIDs.eyeRest]?.enabled = true
                let items2 = StrongPopupDigest.items(settings: settings, contents: contents(),
                                                     states: [:], checkpoints: [])
                try expectEqual(items2.map(\.taskID), [TaskIDs.water, TaskIDs.eyeRest, TaskIDs.standUp],
                                "重新启用后恢复展示")
            },

            TestCase(name: "visibleItems / summary：运行时关闭即时过滤并更新摘要") {
                let items = StrongPopupDigest.items(settings: .default, contents: contents(),
                                                    states: [:], checkpoints: [])
                let visible = StrongPopupDigest.visibleItems(items, disabled: [TaskIDs.eyeRest])
                try expectEqual(visible.map(\.taskID), [TaskIDs.water, TaskIDs.standUp])
                try expectEqual(StrongPopupDigest.summary(visible), "共 2 项提醒")
                let withPending = StrongPopupDigest.items(
                    settings: .default, contents: contents(),
                    states: [cp("w1", taskID: TaskIDs.water, minute: 630).id:
                        .notified(deliveryID: "dw", notifiedAt: Date(), snoozeCount: 0)],
                    checkpoints: [cp("w1", taskID: TaskIDs.water, minute: 630)])
                try expectEqual(StrongPopupDigest.summary(withPending), "共 3 项提醒 · 1 项待处理")
            },

            TestCase(name: "completionCheckpointIDs：合并组 + 待处理项去重，关闭任务不再参与统一完成") {
                let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 631)
                let items = StrongPopupDigest.items(
                    settings: .default, contents: contents(),
                    states: [
                        water.id: .escalated(windowID: "win", shownAt: water.at, unlockableAt: water.at),
                        eye.id: .notified(deliveryID: "de", notifiedAt: eye.at, snoozeCount: 0)
                    ],
                    checkpoints: [water, eye])
                let group = [merged("w1", TaskIDs.water), merged("e1", TaskIDs.eyeRest)]
                let ids = StrongPopupDigest.completionCheckpointIDs(items: items, disabled: [], mergedItems: group)
                try expectEqual(ids, ["w1", "e1"], "合并组在前，列表待处理项补齐且不重复")

                let filtered = StrongPopupDigest.completionCheckpointIDs(items: items,
                                                                        disabled: [TaskIDs.eyeRest],
                                                                        mergedItems: group)
                try expectEqual(filtered, ["w1"], "弹窗内关闭护眼后不再完成它的检查点")
            },

            TestCase(name: "FullScreenRequest：withDigestItems 逐字保留原有内容与触发字段") {
                let base = digestRequest([])
                let items = StrongPopupDigest.items(settings: .default, contents: contents(),
                                                    states: [:], checkpoints: [])
                let enriched = base.withDigestItems(items)
                try expect(!base.isDigest, "原请求非 Digest 模式")
                try expect(enriched.isDigest, "注入后为 Digest 模式")
                try expectEqual(enriched.headline, base.headline)
                try expectEqual(enriched.detail, base.detail)
                try expectEqual(enriched.taskID, base.taskID)
                try expectEqual(enriched.checkpointID, base.checkpointID)
                try expectEqual(enriched.countdownSeconds, base.countdownSeconds)
                try expectEqual(enriched.quickAddMlOptions, base.quickAddMlOptions)
                try expectEqual(enriched.mergedItems, base.mergedItems)
                try expectEqual(enriched.digestSummaryText, "共 3 项提醒")
            },

            // MARK: UI 层

            TestCase(name: "UI：一屏渲染全部已启用项（标题/说明不截断）+ 每行独立开关，布局无歧义") {
                try MainActor.assumeIsolated {
                    let items = StrongPopupDigest.items(settings: .default, contents: contents(),
                                                        states: [:], checkpoints: [])
                    let request = digestRequest(items)
                    let vm = BreakViewModel(request: request)
                    let view = FullScreenBreakView(viewModel: vm)
                    view.layoutSubtreeIfNeeded()
                    try expect(!view.hasAmbiguousLayout, "Digest 全屏布局不应存在歧义约束")

                    let rows = allRows(in: view)
                    try expectEqual(rows.count, 3, "应渲染 3 个提醒项行")
                    let texts = allLabels(in: view).map(\.stringValue)
                    for item in items {
                        try expect(texts.contains(item.name), "缺少名称：\(item.name)")
                        try expect(texts.contains(item.headline), "缺少原有标题：\(item.headline)")
                        try expect(texts.contains(item.detail), "缺少原有说明：\(item.detail)")
                    }
                    let toggles = allButtons(in: view).filter { $0.accessibilityLabel()?.hasPrefix("启用 ") == true }
                    try expectEqual(toggles.count, 3, "每行应有独立启用开关")
                    try expect(toggles.allSatisfy { $0.state == .on }, "已启用项开关应为开启")
                    try expect(allButtons(in: view).contains { $0.title == "全部完成" },
                               "Digest 模式应保留统一完成主按钮")
                    try expect(allButtons(in: view).contains { $0.title == "管理提醒项" },
                               "应提供管理提醒项入口")
                }
            },

            TestCase(name: "UI：Digest 列表高度随已启用项数量自适应，3 项完整展示不裁切") {
                try MainActor.assumeIsolated {
                    let items = StrongPopupDigest.items(settings: .default, contents: contents(),
                                                        states: [:], checkpoints: [])
                    let view = FullScreenBreakView(viewModel: BreakViewModel(request: digestRequest(items)))
                    view.layoutSubtreeIfNeeded()
                    let scroll = try expectNotNil(firstScrollView(in: view), "Digest 模式应挂载列表滚动容器")
                    let height = scroll.constraints.first {
                        $0.firstAttribute == .height && $0.secondItem == nil
                    }?.constant ?? 0
                    try expect(height >= 3 * 130,
                               "3 个已启用项应有足够高度完整展示（实际 \(height)）")
                    try expect(height <= 420, "应保留滚动上限，避免卡片超出屏幕")

                    var many = AppSettings.default
                    for task in TaskDisplayCatalog.order {
                        many.reminder.taskConfigs[task.taskID]?.enabled = true
                    }
                    let manyItems = StrongPopupDigest.items(settings: many, contents: contents(),
                                                            states: [:], checkpoints: [])
                    let wideView = FullScreenBreakView(
                        viewModel: BreakViewModel(request: digestRequest(manyItems)))
                    wideView.layoutSubtreeIfNeeded()
                    let wideScroll = try expectNotNil(firstScrollView(in: wideView))
                    let wideHeight = wideScroll.constraints.first {
                        $0.firstAttribute == .height && $0.secondItem == nil
                    }?.constant ?? 0
                    try expectEqual(wideHeight, 420, "大量提醒项时列表高度封顶并保留滚动")
                }
            },

            TestCase(name: "UI：关闭某行开关即时移除该项、派发持久化动作，且统一完成排除该项") {
                try MainActor.assumeIsolated {
                    let water = cp("w1", taskID: TaskIDs.water, minute: 630)
                    let eye = cp("e1", taskID: TaskIDs.eyeRest, minute: 631)
                    let items = StrongPopupDigest.items(
                        settings: .default, contents: contents(),
                        states: [
                            water.id: .escalated(windowID: "win", shownAt: water.at, unlockableAt: water.at),
                            eye.id: .notified(deliveryID: "de", notifiedAt: eye.at, snoozeCount: 0)
                        ],
                        checkpoints: [water, eye])
                    let request = digestRequest(items, merged: [merged("w1", TaskIDs.water),
                                                                merged("e1", TaskIDs.eyeRest)])
                    let vm = BreakViewModel(request: request)
                    var toggled: [(TaskID, Bool)] = []
                    var completed: [String] = []
                    vm.onToggleItem = { toggled.append(($0, $1)) }
                    vm.onCompleteAll = { completed = $0 }
                    let view = FullScreenBreakView(viewModel: vm)
                    view.layoutSubtreeIfNeeded()

                    let toggle = try expectNotNil(allButtons(in: view).first {
                        $0.accessibilityLabel() == "启用 护眼远眺"
                    })
                    toggle.performClick(nil)
                    try expectEqual(toggled.count, 1, "开关应派发一次持久化动作")
                    try expectEqual(toggled.first?.0, TaskIDs.eyeRest)
                    try expectEqual(toggled.first?.1, false, "应为关闭")
                    let eyeRow = try expectNotNil(allRows(in: view).first {
                        allLabels(in: $0).map(\.stringValue).contains("护眼远眺")
                    })
                    try expect(eyeRow.isHidden, "关闭后该项应即时从弹窗移除")
                    try expectEqual(allLabels(in: view).map(\.stringValue).contains("共 2 项提醒 · 1 项待处理"),
                                    true, "摘要应即时更新")

                    let confirm = try expectNotNil(allButtons(in: view).first { $0.title == "全部完成" })
                    confirm.performClick(nil)
                    try expectEqual(completed, ["w1"], "统一完成不应包含已关闭的护眼检查点")
                }
            },

            TestCase(name: "UI：管理提醒项入口派发打开统一处理中心") {
                try MainActor.assumeIsolated {
                    let items = StrongPopupDigest.items(settings: .default, contents: contents(),
                                                        states: [:], checkpoints: [])
                    let vm = BreakViewModel(request: digestRequest(items))
                    var opened = 0
                    vm.onOpenBatchCenter = { opened += 1 }
                    let view = FullScreenBreakView(viewModel: vm)
                    view.layoutSubtreeIfNeeded()
                    let button = try expectNotNil(allButtons(in: view).first { $0.title == "管理提醒项" })
                    button.performClick(nil)
                    try expectEqual(opened, 1, "应派发打开统一处理中心")
                }
            },
        ])
    }
}
