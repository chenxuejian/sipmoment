import Foundation
@testable import SipMomentKit

/// v3.1 统一处理提醒（强弹窗批量查看 / 统一确认 / 统一修改）回归测试。
///
/// 覆盖四层：
/// 1. 列表构建：12 项完整、顺序与目录一致、状态文案与「保存后启用/停用」提示；
/// 2. 批量修改：只影响已选项、无效值忽略、批量描述与星级边界；
/// 3. 差异与回写：changes 描述、写回 taskConfigs、strongPopup 与旧字段同步、校验通过；
/// 4. 会话状态机：选择、全选、批量反馈、保存 / 统一确认提交、取消二次确认、保存失败重试、反馈文案。
enum ReminderBatchCenterTests {

    // MARK: - 辅助

    private static func makeSettings() -> AppSettings {
        var s = AppSettings.default
        s.reminder.taskConfigs[TaskIDs.water] = TaskReminderConfig(
            enabled: true, intervalMinutes: 30, tier: .strong, strongPopup: true)
        s.reminder.taskConfigs[TaskIDs.eyeRest] = TaskReminderConfig(
            enabled: true, intervalMinutes: 20, tier: .strong, strongPopup: true)
        s.reminder.taskConfigs[TaskIDs.standUp] = TaskReminderConfig(
            enabled: false, intervalMinutes: 60, tier: .strong, strongPopup: false)
        return s
    }

    private static func makeSession(pending: [String] = []) -> ReminderBatchSession {
        ReminderBatchSession(settings: makeSettings(),
                             statuses: [TaskIDs.water: "下次 14:05 · 还有 41 分钟"],
                             pendingCheckpointIDs: pending)
    }

    private static func row(_ session: ReminderBatchSession, _ taskID: TaskID) throws -> ReminderBatchRow {
        try expectNotNil(session.row(taskID), "应存在提醒项 \(taskID)")
    }

    // MARK: - 1. 列表构建

    private static func testRowsCoverAllTasksInOrder() throws {
        let rows = ReminderBatchCenter.rows(from: makeSettings())
        try expectEqual(rows.count, 12, "应包含全部 12 类提醒项")
        try expectEqual(rows.map(\.taskID), TaskDisplayCatalog.order.map(\.taskID), "顺序应与目录一致")
        try expectEqual(Set(rows.map(\.taskID)).count, 12, "任务 ID 不应重复")
        try expect(rows.allSatisfy { !$0.displayName.isEmpty && !$0.symbol.isEmpty }, "每项应有名称与图标")
    }

    private static func testRowFieldsFromSettings() throws {
        let session = makeSession()
        let water = try row(session, TaskIDs.water)
        try expectEqual(water.baseline, ReminderBatchFields(enabled: true, intervalMinutes: 30,
                                                            deliveryMode: .auto, importance: 2),
                        "饮水基线应来自设置")
        try expectEqual(water.draft, water.baseline, "初始草稿应等于基线")
        try expect(!water.isDirty, "初始不应有改动")

        let standUp = try row(session, TaskIDs.standUp)
        try expectEqual(standUp.baseline.enabled, false, "起身默认停用")
        try expectEqual(standUp.baseline.deliveryMode, .auto, "未设置投递方式时为自动")
        try expect(standUp.intervalOptions.contains(60), "间隔档位应包含当前值")
    }

    private static func testRowStatusDisplay() throws {
        let session = makeSession()
        let water = try row(session, TaskIDs.water)
        try expectEqual(water.statusDisplay, "下次 14:05 · 还有 41 分钟", "启用且有状态文案时显示状态")

        let standUp = try row(session, TaskIDs.standUp)
        try expectEqual(standUp.statusDisplay, "未启用", "停用项显示未启用")

        let eye = try row(session, TaskIDs.eyeRest)
        try expectEqual(eye.statusDisplay, "已启用", "启用但无状态文案时回落已启用")

        session.setEnabled(TaskIDs.eyeRest, false)
        try expectEqual(session.row(TaskIDs.eyeRest)?.statusDisplay, "保存后停用", "草稿停用应提示保存后停用")
        session.setEnabled(TaskIDs.standUp, true)
        try expectEqual(session.row(TaskIDs.standUp)?.statusDisplay, "保存后启用", "草稿启用应提示保存后启用")
    }

    private static func testIntervalOptionsIncludeCustomValue() throws {
        var settings = makeSettings()
        settings.reminder.taskConfigs[TaskIDs.water] = TaskReminderConfig(
            enabled: true, intervalMinutes: 35, tier: .strong, strongPopup: true)
        let rows = ReminderBatchCenter.rows(from: settings)
        let water = try expectNotNil(rows.first { $0.taskID == TaskIDs.water })
        try expect(water.intervalOptions.contains(35), "非标准间隔应补进档位，保证下拉能选中当前值")
        try expect(water.intervalOptions == water.intervalOptions.sorted(), "档位应保持升序")
    }

    // MARK: - 2. 批量修改

    private static func testApplyOnlyAffectsSelected() throws {
        var rows = ReminderBatchCenter.rows(from: makeSettings())
        let selected: Set<TaskID> = [TaskIDs.water, TaskIDs.eyeRest]
        let changed = ReminderBatchCenter.apply(
            ReminderBatchEdit(enabled: false, intervalMinutes: 45),
            to: &rows,
            selected: selected)
        try expectEqual(changed, 2, "只应修改已选的 2 项")

        let water = try expectNotNil(rows.first { $0.taskID == TaskIDs.water })
        let eye = try expectNotNil(rows.first { $0.taskID == TaskIDs.eyeRest })
        let standUp = try expectNotNil(rows.first { $0.taskID == TaskIDs.standUp })
        try expectEqual(water.draft.enabled, false)
        try expectEqual(water.draft.intervalMinutes, 45)
        try expectEqual(eye.draft.intervalMinutes, 45)
        try expectEqual(standUp.draft, standUp.baseline, "未选中的行不应变化")
        try expect(water.isDirty && eye.isDirty && !standUp.isDirty, "改动标记应准确")
    }

    private static func testApplyIgnoresInvalidValues() throws {
        var rows = ReminderBatchCenter.rows(from: makeSettings())
        let selected: Set<TaskID> = [TaskIDs.water]
        // 不在档位内的间隔、越界重要度都应被忽略
        let changed = ReminderBatchCenter.apply(
            ReminderBatchEdit(intervalMinutes: 37, importance: 5),
            to: &rows,
            selected: selected)
        try expectEqual(changed, 0, "无效值不应产生改动")
        let water = try expectNotNil(rows.first { $0.taskID == TaskIDs.water })
        try expectEqual(water.draft.intervalMinutes, 30)
        try expectEqual(water.draft.importance, 2)
    }

    private static func testApplyEmptySelectionOrEmptyEdit() throws {
        var rows = ReminderBatchCenter.rows(from: makeSettings())
        try expectEqual(ReminderBatchCenter.apply(ReminderBatchEdit(enabled: true), to: &rows, selected: []), 0)
        try expectEqual(ReminderBatchCenter.apply(ReminderBatchEdit(), to: &rows,
                                                  selected: [TaskIDs.water, TaskIDs.eyeRest]), 0)
        try expect(ReminderBatchEdit().isEmpty, "空修改应 isEmpty")
        try expect(!ReminderBatchEdit(deliveryMode: .auto).isEmpty, "显式选自动不算空修改")
    }

    private static func testDescribeAndStars() throws {
        let edit = ReminderBatchEdit(enabled: true, intervalMinutes: 45, deliveryMode: .notification, importance: 3)
        try expectEqual(ReminderBatchCenter.describe(edit),
                        ["启用", "间隔 45 分钟", "投递 轻提示", "重要度 ★★★"], "批量描述应完整")
        try expectEqual(ReminderBatchCenter.stars(1), "★☆☆")
        try expectEqual(ReminderBatchCenter.stars(2), "★★☆")
        try expectEqual(ReminderBatchCenter.stars(3), "★★★")
        try expectEqual(ReminderBatchCenter.stars(0), "★☆☆", "越界应钳制到 1 星")
        try expectEqual(ReminderBatchCenter.stars(9), "★★★", "越界应钳制到 3 星")
    }

    // MARK: - 3. 差异与回写

    private static func testChangesDescribeEachField() throws {
        var rows = ReminderBatchCenter.rows(from: makeSettings())
        ReminderBatchCenter.apply(
            ReminderBatchEdit(enabled: false, intervalMinutes: 45, deliveryMode: .notification, importance: 3),
            to: &rows,
            selected: [TaskIDs.water])
        let changes = ReminderBatchCenter.changes(in: rows)
        try expectEqual(changes.count, 1)
        try expectEqual(changes[0].taskID, TaskIDs.water)
        try expectEqual(changes[0].descriptions,
                        ["停用提醒", "间隔 30→45 分钟", "投递 自动→轻提示", "重要度 ★★☆→★★★"],
                        "变更描述应逐项准确")
        try expectEqual(changes[0].summary, "喝水 / 补水：停用提醒、间隔 30→45 分钟、投递 自动→轻提示、重要度 ★★☆→★★★")
    }

    private static func testApplyingWritesBackAndSyncsLegacyFields() throws {
        let base = makeSettings()
        var rows = ReminderBatchCenter.rows(from: base)
        ReminderBatchCenter.apply(
            ReminderBatchEdit(enabled: true, intervalMinutes: 45, deliveryMode: .notification),
            to: &rows,
            selected: [TaskIDs.water, TaskIDs.eyeRest])
        ReminderBatchCenter.apply(
            ReminderBatchEdit(enabled: true, deliveryMode: .fullScreen),
            to: &rows,
            selected: [TaskIDs.standUp])

        let applied = ReminderBatchCenter.applying(rows, to: base)
        try expectEqual(applied.changes.count, 3, "3 项应产生变更")

        // 饮水：高亮投递（通知）→ strongPopup 关；旧 strongPopup 原为 true 必须被同步为 false
        let water = try expectNotNil(applied.settings.reminder.taskConfigs[TaskIDs.water])
        try expectEqual(water.enabled, true)
        try expectEqual(water.intervalMinutes, 45)
        try expectEqual(water.deliveryMode, .notification)
        try expectEqual(water.strongPopup, false, "改为轻提示应关闭旧强弹窗开关")

        // 护眼：旧字段 eyeRestEnabled / eyeRestIntervalMinutes 同步
        let eye = try expectNotNil(applied.settings.reminder.taskConfigs[TaskIDs.eyeRest])
        try expectEqual(eye.deliveryMode, .notification)
        try expectEqual(eye.strongPopup, false)
        try expectEqual(applied.settings.reminder.eyeRestEnabled, true)
        try expectEqual(applied.settings.reminder.eyeRestIntervalMinutes, 45)

        // 起身：全屏强弹窗 → strongPopup 开 + 旧字段同步
        let standUp = try expectNotNil(applied.settings.reminder.taskConfigs[TaskIDs.standUp])
        try expectEqual(standUp.enabled, true)
        try expectEqual(standUp.deliveryMode, .fullScreen)
        try expectEqual(standUp.strongPopup, true, "改为全屏强弹窗应打开旧强弹窗开关")
        try expectEqual(applied.settings.reminder.standUpEnabled, true)

        // 未改动的项保持原值
        let stretch = try expectNotNil(applied.settings.reminder.taskConfigs[TaskIDs.stretch])
        try expectEqual(stretch, base.reminder.taskConfigs[TaskIDs.stretch])

        // 回写结果应通过设置校验
        let errors = SettingsValidator.validate(applied.settings)
        try expect(errors.isEmpty, "回写设置应通过校验，实际：\(errors)")
    }

    private static func testApplyingAutoKeepsStrongPopup() throws {
        let base = makeSettings()
        var rows = ReminderBatchCenter.rows(from: base)
        // 先改成轻提示再改回自动：自动不应改动原 strongPopup
        ReminderBatchCenter.apply(ReminderBatchEdit(deliveryMode: .notification), to: &rows, selected: [TaskIDs.water])
        ReminderBatchCenter.apply(ReminderBatchEdit(deliveryMode: .auto), to: &rows, selected: [TaskIDs.water])
        let applied = ReminderBatchCenter.applying(rows, to: base)
        let water = try expectNotNil(applied.settings.reminder.taskConfigs[TaskIDs.water])
        try expectEqual(water.deliveryMode, .auto)
        try expectEqual(water.strongPopup, true, "自动沿用原 strongPopup")
        try expect(applied.changes.isEmpty, "草稿回到基线时不应产生改动")
    }

    // MARK: - 4. 会话状态机

    private static func testSelectionToggles() throws {
        let session = makeSession()
        try expectEqual(session.selectedCount, 0)
        try expect(!session.allSelected && !session.someSelected)

        session.toggleSelection(TaskIDs.water)
        try expectEqual(session.selectedCount, 1)
        try expect(session.someSelected && !session.allSelected)

        session.setAllSelected(true)
        try expect(session.allSelected && session.selectedCount == 12, "全选应选中全部 12 项")

        session.setAllSelected(false)
        try expectEqual(session.selectedCount, 0)
        try expect(!session.allSelected && !session.someSelected)

        session.setSelected(TaskIDs.water, true)
        session.setSelected(TaskIDs.water, true)
        try expectEqual(session.selectedCount, 1, "重复选中应幂等")
        session.setSelected(TaskIDs.water, false)
        try expectEqual(session.selectedCount, 0)
    }

    private static func testBatchApplyFeedback() throws {
        let session = makeSession()
        try expect(!session.canApplyBatch, "未选择且未设置批量内容时不可应用")

        // 未选任何项
        session.batchInterval = 45
        try expect(!session.canApplyBatch, "只设置批量内容、未选项目不可应用")
        try expectEqual(session.applyBatchToSelection(), 0)
        try expectEqual(session.lastBatchFeedback, "请先勾选要批量修改的提醒项")
        try expectEqual(session.currentFeedback?.kind, .info)
        try expectEqual(session.currentFeedback?.text, "请先勾选要批量修改的提醒项")

        // 只选项目、未设置批量内容
        session.batchInterval = nil
        session.setSelected(TaskIDs.water, true)
        try expect(!session.canApplyBatch, "只选项目、未设置批量内容不可应用")
        try expectEqual(session.applyBatchToSelection(), 0)
        try expectEqual(session.lastBatchFeedback,
                        "请先选择要批量修改的内容（状态 / 间隔 / 投递方式 / 重要度）")

        // 正常批量：选中 3 项，设间隔 45 + 停用
        session.setSelected(TaskIDs.eyeRest, true)
        session.setSelected(TaskIDs.standUp, true)
        session.batchInterval = 45
        session.batchEnabled = false
        try expect(session.canApplyBatch)
        try expectEqual(session.applyBatchToSelection(), 3, "3 项都应变化")
        try expectEqual(session.lastBatchFeedback, "已批量修改 3 项：停用、间隔 45 分钟")
        try expectEqual(session.dirtyCount, 3)

        // 重复应用同一批量内容 → 0 变化
        try expectEqual(session.applyBatchToSelection(), 0)
        try expectEqual(session.lastBatchFeedback, "已选项已是该配置，无需修改：停用、间隔 45 分钟")

        // 清除反馈
        session.clearBatchFeedback()
        try expectNil(session.lastBatchFeedback)
        try expectNil(session.currentFeedback)
    }

    private static func testRowEditsAndReset() throws {
        let session = makeSession()
        session.setInterval(TaskIDs.water, 45)
        session.setDeliveryMode(TaskIDs.water, .badge)
        session.setImportance(TaskIDs.water, 3)
        let water = try row(session, TaskIDs.water)
        try expectEqual(water.draft, ReminderBatchFields(enabled: true, intervalMinutes: 45,
                                                         deliveryMode: .badge, importance: 3))
        try expect(water.isDirty)

        // 非法值忽略
        session.setInterval(TaskIDs.water, 37)
        session.setImportance(TaskIDs.water, 0)
        try expectEqual(try row(session, TaskIDs.water).draft.intervalMinutes, 45)
        try expectEqual(try row(session, TaskIDs.water).draft.importance, 3)

        // 恢复单行
        session.resetRow(TaskIDs.water)
        try expect(!(try row(session, TaskIDs.water).isDirty), "恢复后应回到基线")
        try expectEqual(session.dirtyCount, 0)
    }

    private static func testPrepareSubmissionAndSave() throws {
        let session = makeSession(pending: ["cp-1", "cp-2"])
        session.setSelected(TaskIDs.water, true)
        session.batchInterval = 45
        session.applyBatchToSelection()

        // 仅保存
        let saveOnly = session.prepareSubmission(confirmPending: false)
        try expect(saveOnly.hasSettingsChanges && !saveOnly.hasPendingToConfirm && !saveOnly.isEmpty)
        try expectEqual(saveOnly.changes.map(\.taskID), [TaskIDs.water])
        try expectEqual(saveOnly.candidateSettings.reminder.taskConfigs[TaskIDs.water]?.intervalMinutes, 45)
        try expectEqual(session.baselineSettings.reminder.taskConfigs[TaskIDs.water]?.intervalMinutes, 30,
                        "生成提交不应改动基线设置")

        // 统一确认
        let confirm = session.prepareSubmission(confirmPending: true)
        try expect(confirm.hasSettingsChanges && confirm.hasPendingToConfirm)
        try expectEqual(confirm.pendingCheckpointIDs, ["cp-1", "cp-2"])

        // 无待确认时
        let none = makeSession().prepareSubmission(confirmPending: true)
        try expect(!none.hasPendingToConfirm, "没有待处理提醒时不算统一确认")
        try expect(none.isEmpty)
    }

    private static func testCancelFlowWithAndWithoutChanges() throws {
        // 无修改：取消直接关闭
        let clean = makeSession()
        try expect(clean.requestCancel(), "无修改时取消应立即关闭")
        try expectEqual(clean.phase, .cancelled)
        try expectNil(clean.currentFeedback)

        // 有修改：取消先进入二次确认
        let dirty = makeSession()
        dirty.setInterval(TaskIDs.water, 45)
        try expect(!dirty.requestCancel(), "有修改时取消应先二次确认")
        try expectEqual(dirty.phase, .discardConfirm)
        try expectEqual(dirty.currentFeedback, ReminderBatchSession.Feedback(
            text: "有 1 项修改尚未保存，确定放弃吗？", kind: .warning))

        // 继续编辑
        dirty.keepEditing()
        try expectEqual(dirty.phase, .editing)
        try expect(dirty.hasChanges, "继续编辑应保留草稿")

        // 再次取消 → 放弃修改
        try expect(!dirty.requestCancel())
        dirty.confirmDiscard()
        try expectEqual(dirty.phase, .cancelled)
    }

    private static func testSavedAndFailedFeedback() throws {
        let session = makeSession()
        session.setInterval(TaskIDs.water, 45)

        // 保存失败：展示错误反馈、保留草稿，仍可再次取消并走二次确认
        session.markFailed("保存失败：提醒间隔必须在 5–240 分钟之间")
        try expectEqual(session.currentFeedback?.kind, .error)
        try expectEqual(session.currentFeedback?.text, "保存失败：提醒间隔必须在 5–240 分钟之间")
        try expect(session.hasChanges, "失败后草稿应保留")
        try expect(!session.requestCancel(), "失败后带修改取消仍应先二次确认")
        session.keepEditing()
        try expectEqual(session.phase, .editing)

        // 保存成功：成功反馈
        session.markSaved("已保存 1 项修改：喝水 / 补水：间隔 30→45 分钟")
        try expectEqual(session.currentFeedback?.kind, .success)
        try expect((session.currentFeedback?.text ?? "").contains("已保存 1 项修改"))
    }

    private static func testSaveMessageComposition() throws {
        let one = ReminderBatchChange(taskID: TaskIDs.water, displayName: "喝水 / 补水",
                                      descriptions: ["间隔 30→45 分钟"])
        try expectEqual(ReminderBatchCenter.saveMessage(changes: [], confirmedCount: 0),
                        "没有可保存的修改，今日也没有待确认的提醒")
        try expectEqual(ReminderBatchCenter.saveMessage(changes: [], confirmedCount: 2),
                        "已统一确认 2 条待处理提醒")
        try expectEqual(ReminderBatchCenter.saveMessage(changes: [one], confirmedCount: 0),
                        "已保存 1 项修改：喝水 / 补水：间隔 30→45 分钟")
        try expectEqual(ReminderBatchCenter.saveMessage(changes: [one], confirmedCount: 2),
                        "已统一确认 2 条待处理提醒；已保存 1 项修改：喝水 / 补水：间隔 30→45 分钟")

        // 超过 3 项时只列前 3 项并标出总数
        let many = (0..<5).map { index in
            ReminderBatchChange(taskID: TaskIDs.water, displayName: "项\(index)", descriptions: ["停用提醒"])
        }
        let message = ReminderBatchCenter.saveMessage(changes: many, confirmedCount: 0)
        try expect(message.contains("已保存 5 项修改"), "应说明总变更项数")
        try expect(message.contains("项0：停用提醒"), "应列出前 3 项明细")
        try expect(!message.contains("项3：停用提醒"), "第 4 项起不展开")
        try expect(message.contains("等 5 项"), "应提示还有多少项")
    }

    // MARK: - 套件

    static let suite = TestSuite(name: "ReminderBatchCenter", cases: [
        TestCase(name: "列表覆盖全部提醒项且顺序与目录一致", run: testRowsCoverAllTasksInOrder),
        TestCase(name: "行字段来自设置且初始草稿等于基线", run: testRowFieldsFromSettings),
        TestCase(name: "行状态文案：真实状态 / 未启用 / 保存后启用停用", run: testRowStatusDisplay),
        TestCase(name: "非标准间隔会补进下拉档位", run: testIntervalOptionsIncludeCustomValue),
        TestCase(name: "批量修改只影响已选项", run: testApplyOnlyAffectsSelected),
        TestCase(name: "批量修改忽略无效间隔与越界重要度", run: testApplyIgnoresInvalidValues),
        TestCase(name: "空选择或空修改不产生变化", run: testApplyEmptySelectionOrEmptyEdit),
        TestCase(name: "批量描述与重要度星级", run: testDescribeAndStars),
        TestCase(name: "变更描述逐项准确", run: testChangesDescribeEachField),
        TestCase(name: "回写设置并同步 strongPopup 与旧字段", run: testApplyingWritesBackAndSyncsLegacyFields),
        TestCase(name: "投递改回自动不改动原 strongPopup", run: testApplyingAutoKeepsStrongPopup),
        TestCase(name: "单选 / 全选 / 取消选择", run: testSelectionToggles),
        TestCase(name: "批量应用的提示与无变化提示", run: testBatchApplyFeedback),
        TestCase(name: "单行编辑、非法值忽略与恢复基线", run: testRowEditsAndReset),
        TestCase(name: "仅保存与统一确认的提交内容", run: testPrepareSubmissionAndSave),
        TestCase(name: "取消流程：无修改直接关闭、有修改二次确认", run: testCancelFlowWithAndWithoutChanges),
        TestCase(name: "保存失败保留草稿、保存成功展示反馈", run: testSavedAndFailedFeedback),
        TestCase(name: "保存与统一确认反馈文案", run: testSaveMessageComposition),
    ])
}
