import Foundation

// MARK: - 统一提醒中心（强弹窗批量查看 / 统一确认 / 统一修改）

/// 批量修改内容：`nil` 表示该项保持不变。
public struct ReminderBatchEdit: Equatable, Sendable {
    public var enabled: Bool?
    public var intervalMinutes: Int?
    public var deliveryMode: ReminderDeliveryMode?
    public var importance: Int?

    public init(enabled: Bool? = nil,
                intervalMinutes: Int? = nil,
                deliveryMode: ReminderDeliveryMode? = nil,
                importance: Int? = nil) {
        self.enabled = enabled
        self.intervalMinutes = intervalMinutes
        self.deliveryMode = deliveryMode
        self.importance = importance
    }

    /// 四项都保持原样。
    public var isEmpty: Bool {
        enabled == nil && intervalMinutes == nil && deliveryMode == nil && importance == nil
    }
}

/// 单个提醒项的可编辑字段（不可变快照，用于基线与草稿比对）。
public struct ReminderBatchFields: Equatable, Sendable {
    public var enabled: Bool
    public var intervalMinutes: Int
    public var deliveryMode: ReminderDeliveryMode
    public var importance: Int

    public init(enabled: Bool, intervalMinutes: Int, deliveryMode: ReminderDeliveryMode, importance: Int) {
        self.enabled = enabled
        self.intervalMinutes = intervalMinutes
        self.deliveryMode = deliveryMode
        self.importance = importance
    }
}

/// 统一提醒中心的一行（一个提醒项）。
public struct ReminderBatchRow: Equatable, Sendable {
    public let taskID: TaskID
    public let displayName: String
    public let symbol: String
    /// 当前状态说明（由调用方基于当日检查点/倒计时给出，如「下次 14:05 · 还有 41 分钟」）。
    public let statusText: String?
    /// 载入时的配置（用于判断哪些字段被改过）。
    public let baseline: ReminderBatchFields
    /// 当前编辑中的配置。
    public var draft: ReminderBatchFields
    /// 该提醒项可选的间隔档位（分钟）。
    public let intervalOptions: [Int]

    public init(taskID: TaskID,
                displayName: String,
                symbol: String,
                statusText: String?,
                baseline: ReminderBatchFields,
                draft: ReminderBatchFields? = nil,
                intervalOptions: [Int]) {
        self.taskID = taskID
        self.displayName = displayName
        self.symbol = symbol
        self.statusText = statusText
        self.baseline = baseline
        self.draft = draft ?? baseline
        self.intervalOptions = intervalOptions
    }

    /// 是否有字段偏离基线。
    public var isDirty: Bool { draft != baseline }

    /// 行内状态文案：未保存的启用/停用改动优先提示，其次展示真实当日状态。
    public var statusDisplay: String {
        if draft.enabled != baseline.enabled {
            return draft.enabled ? "保存后启用" : "保存后停用"
        }
        if !draft.enabled { return "未启用" }
        return statusText ?? "已启用"
    }
}

/// 单个提醒项的变更说明（用于保存反馈与测试断言）。
public struct ReminderBatchChange: Equatable, Sendable {
    public let taskID: TaskID
    public let displayName: String
    public let descriptions: [String]

    public init(taskID: TaskID, displayName: String, descriptions: [String]) {
        self.taskID = taskID
        self.displayName = displayName
        self.descriptions = descriptions
    }

    /// 如「饮水：间隔 30→45 分钟、投递 自动→轻提示」。
    public var summary: String {
        "\(displayName)：\(descriptions.joined(separator: "、"))"
    }
}

/// 提交给上层（AppModel / AppContainer）的一次统一处理请求。
public struct ReminderBatchSubmission: Equatable, Sendable {
    /// 已写入草稿修改的候选设置（仅在 `changes` 非空时有意义）。
    public let candidateSettings: AppSettings
    public let changes: [ReminderBatchChange]
    /// 是否执行「统一确认」（把当前待处理的提醒标记为已确认）。
    public let confirmPending: Bool
    /// 待确认的检查点 ID（notified / escalated）。
    public let pendingCheckpointIDs: [String]

    public init(candidateSettings: AppSettings,
                changes: [ReminderBatchChange],
                confirmPending: Bool,
                pendingCheckpointIDs: [String]) {
        self.candidateSettings = candidateSettings
        self.changes = changes
        self.confirmPending = confirmPending
        self.pendingCheckpointIDs = pendingCheckpointIDs
    }

    public var hasSettingsChanges: Bool { !changes.isEmpty }
    public var hasPendingToConfirm: Bool { confirmPending && !pendingCheckpointIDs.isEmpty }
    /// 既没有设置修改、也没有待确认提醒。
    public var isEmpty: Bool { !hasSettingsChanges && !hasPendingToConfirm }
}

/// 上层（AppContainer / AppModel）处理一次统一提交后的结果，用于弹窗内联反馈。
public struct ReminderBatchOutcome: Equatable, Sendable {
    public let success: Bool
    public let message: String

    public init(success: Bool, message: String) {
        self.success = success
        self.message = message
    }

    public static func ok(_ message: String) -> ReminderBatchOutcome {
        ReminderBatchOutcome(success: true, message: message)
    }

    public static func failure(_ message: String) -> ReminderBatchOutcome {
        ReminderBatchOutcome(success: false, message: message)
    }
}

// MARK: - 任务展示目录（顺序 / 名称 / 图标）

/// 健康提醒任务的展示目录：与设置页「健康提醒」列表保持同一顺序、名称与图标。
/// 放在领域层，供统一处理弹窗、设置页与测试共同使用，避免多处各写一份。
public enum TaskDisplayCatalog {

    public static let order: [(taskID: TaskID, name: String, symbol: String)] = [
        (TaskIDs.water, "喝水 / 补水", "drop.fill"),
        (TaskIDs.eyeRest, "护眼远眺", "eye"),
        (TaskIDs.standUp, "久坐起身活动", "figure.stand"),
        (TaskIDs.stretch, "拉伸与微运动", "figure.flexibility"),
        (TaskIDs.posture, "颈肩姿势 / 人体工学", "figure.seated.side"),
        (TaskIDs.breathing, "呼吸放松 / 减压", "wind"),
        (TaskIDs.microBreak, "通用微休息 / 长休息", "cup.and.saucer"),
        (TaskIDs.pelvicFloor, "提肛运动 / 盆底肌", "heart"),
        (TaskIDs.pomodoro, "专注与番茄钟", "timer"),
        (TaskIDs.bedtime, "下班 / 作息 / 睡前护眼", "moon.stars"),
        (TaskIDs.screenTime, "屏幕使用时间 / 数字健康", "desktopcomputer"),
        (TaskIDs.sunlight, "户外与自然光照", "sun.max"),
    ]

    public static func name(for taskID: TaskID) -> String {
        order.first { $0.taskID == taskID }?.name ?? taskID
    }

    public static func symbol(for taskID: TaskID) -> String {
        order.first { $0.taskID == taskID }?.symbol ?? "bell"
    }
}

/// 统一提醒中心的纯函数逻辑：构建列表、批量应用、差异比对、回写设置、反馈文案。
public enum ReminderBatchCenter {

    /// 与设置页「提醒间隔」一致的档位（分钟）。
    public static let intervalOptions: [Int] = [15, 20, 25, 30, 45, 60, 90, 120, 180, 240]
    /// 重要度范围（1–3 星）。
    public static let importanceRange: ClosedRange<Int> = 1...3
    /// 与 `SettingsValidator` 的 `taskInterval` 规则保持一致（5–240 分钟）。
    public static let intervalRange: ClosedRange<Int> = 5...240

    // MARK: 列表

    /// 从当前设置构建全部提醒项（顺序 / 名称 / 图标复用设置页的唯一任务表）。
    public static func rows(from settings: AppSettings,
                            statuses: [TaskID: String] = [:]) -> [ReminderBatchRow] {
        let configs = settings.reminder.taskConfigs
        return TaskDisplayCatalog.order.map { (taskID, name, symbol) in
            let config = configs[taskID]
                ?? TaskReminderConfig(enabled: false, intervalMinutes: 60, tier: .guided, strongPopup: false)
            let fields = ReminderBatchFields(
                enabled: config.enabled,
                intervalMinutes: config.intervalMinutes,
                deliveryMode: config.deliveryMode,
                importance: min(importanceRange.upperBound, max(importanceRange.lowerBound, config.importance))
            )
            var options = intervalOptions
            if !options.contains(fields.intervalMinutes) {
                options.append(fields.intervalMinutes)
                options.sort()
            }
            return ReminderBatchRow(taskID: taskID,
                                    displayName: name,
                                    symbol: symbol,
                                    statusText: statuses[taskID],
                                    baseline: fields,
                                    intervalOptions: options)
        }
    }

    // MARK: 批量修改

    /// 把 `edit` 应用到 `selected` 行；返回草稿发生变化的行数。
    @discardableResult
    public static func apply(_ edit: ReminderBatchEdit,
                             to rows: inout [ReminderBatchRow],
                             selected: Set<TaskID>) -> Int {
        guard !selected.isEmpty, !edit.isEmpty else { return 0 }
        var changed = 0
        for index in rows.indices where selected.contains(rows[index].taskID) {
            let before = rows[index].draft
            if let enabled = edit.enabled {
                rows[index].draft.enabled = enabled
            }
            if let interval = edit.intervalMinutes,
               intervalRange.contains(interval),
               rows[index].intervalOptions.contains(interval) {
                rows[index].draft.intervalMinutes = interval
            }
            if let mode = edit.deliveryMode {
                rows[index].draft.deliveryMode = mode
            }
            if let importance = edit.importance, importanceRange.contains(importance) {
                rows[index].draft.importance = importance
            }
            if rows[index].draft != before { changed += 1 }
        }
        return changed
    }

    /// 批量修改内容的中文描述，如 `["启用", "间隔 45 分钟", "投递 轻提示", "重要度 ★★★"]`。
    public static func describe(_ edit: ReminderBatchEdit) -> [String] {
        var parts: [String] = []
        if let enabled = edit.enabled { parts.append(enabled ? "启用" : "停用") }
        if let interval = edit.intervalMinutes { parts.append("间隔 \(interval) 分钟") }
        if let mode = edit.deliveryMode { parts.append("投递 \(mode.displayName)") }
        if let importance = edit.importance { parts.append("重要度 \(stars(importance))") }
        return parts
    }

    /// 重要度星级文案（1–3 星，越界自动钳制）。
    public static func stars(_ importance: Int) -> String {
        let clamped = min(importanceRange.upperBound, max(importanceRange.lowerBound, importance))
        return String(repeating: "★", count: clamped) + String(repeating: "☆", count: importanceRange.upperBound - clamped)
    }

    // MARK: 差异与回写

    /// 草稿相对基线的逐项变更列表（按行顺序）。
    public static func changes(in rows: [ReminderBatchRow]) -> [ReminderBatchChange] {
        rows.compactMap { row in
            var parts: [String] = []
            if row.draft.enabled != row.baseline.enabled {
                parts.append(row.draft.enabled ? "启用提醒" : "停用提醒")
            }
            if row.draft.intervalMinutes != row.baseline.intervalMinutes {
                parts.append("间隔 \(row.baseline.intervalMinutes)→\(row.draft.intervalMinutes) 分钟")
            }
            if row.draft.deliveryMode != row.baseline.deliveryMode {
                parts.append("投递 \(row.baseline.deliveryMode.displayName)→\(row.draft.deliveryMode.displayName)")
            }
            if row.draft.importance != row.baseline.importance {
                parts.append("重要度 \(stars(row.baseline.importance))→\(stars(row.draft.importance))")
            }
            guard !parts.isEmpty else { return nil }
            return ReminderBatchChange(taskID: row.taskID, displayName: row.displayName, descriptions: parts)
        }
    }

    /// 把草稿中有改动的行写回设置，返回候选设置与变更说明；未改动行保持原值。
    ///
    /// - `deliveryMode` 与旧字段 `strongPopup` 同步：选「全屏强弹窗」→ `strongPopup = true`；
    ///   选「仅记录 / 仅角标 / 轻提示」→ `strongPopup = false`；选「自动」保持原 `strongPopup`。
    ///   这样无论专注策略是否开启，投递方式改动都能生效（策略关闭时走旧语义）。
    /// - 护眼 / 起身的旧字段（`eyeRestEnabled` / `standUpEnabled` 等）同步写入，避免两处漂移。
    public static func applying(_ rows: [ReminderBatchRow],
                                to settings: AppSettings) -> (settings: AppSettings, changes: [ReminderBatchChange]) {
        var candidate = settings
        for row in rows where row.isDirty {
            guard var config = candidate.reminder.taskConfigs[row.taskID] else { continue }
            config.enabled = row.draft.enabled
            config.intervalMinutes = row.draft.intervalMinutes
            config.importance = row.draft.importance
            config.deliveryMode = row.draft.deliveryMode
            if row.draft.deliveryMode != row.baseline.deliveryMode {
                switch row.draft.deliveryMode {
                case .fullScreen: config.strongPopup = true
                case .silent, .badge, .notification: config.strongPopup = false
                case .auto: break
                }
            }
            candidate.reminder.taskConfigs[row.taskID] = config

            // 旧字段同步（设置页「护眼 / 起身」开关与间隔仍被使用）
            if row.taskID == TaskIDs.eyeRest {
                candidate.reminder.eyeRestEnabled = config.enabled
                candidate.reminder.eyeRestIntervalMinutes = config.intervalMinutes
            } else if row.taskID == TaskIDs.standUp {
                candidate.reminder.standUpEnabled = config.enabled
                candidate.reminder.standUpIntervalMinutes = config.intervalMinutes
            }
        }
        return (candidate, changes(in: rows))
    }

    // MARK: 反馈文案

    /// 保存 / 统一确认后的反馈文案（顶部内联横幅与 Toast 共用）。
    public static func saveMessage(changes: [ReminderBatchChange], confirmedCount: Int) -> String {
        var parts: [String] = []
        if confirmedCount > 0 {
            parts.append("已统一确认 \(confirmedCount) 条待处理提醒")
        }
        if !changes.isEmpty {
            let shown = changes.prefix(3).map(\.summary).joined(separator: "；")
            let more = changes.count > 3 ? " 等 \(changes.count) 项" : ""
            parts.append("已保存 \(changes.count) 项修改：\(shown)\(more)")
        }
        if parts.isEmpty {
            return "没有可保存的修改，今日也没有待确认的提醒"
        }
        return parts.joined(separator: "；")
    }
}

// MARK: - 批量编辑会话（强弹窗的唯一状态源）

/// 「统一处理提醒」弹窗的交互状态机：选择、草稿、批量控件、提交与反馈阶段。
/// 不依赖 AppKit，可直接单测。
public final class ReminderBatchSession {

    public enum Phase: Equatable, Sendable {
        /// 编辑中
        case editing
        /// 有未保存修改时点了取消 → 二次确认是否放弃
        case discardConfirm
        /// 已保存 / 已统一确认（附带反馈文案）
        case saved(String)
        /// 保存失败（附带错误文案）
        case failed(String)
        /// 已取消（视图应关闭）
        case cancelled
    }

    public let baselineSettings: AppSettings
    public private(set) var rows: [ReminderBatchRow]
    public private(set) var selected: Set<TaskID>
    /// 当前待确认的提醒（notified / escalated 的检查点 ID）。
    public let pendingCheckpointIDs: [String]

    // 批量修改控件（nil 表示保持）
    public var batchEnabled: Bool? = nil
    public var batchInterval: Int? = nil
    public var batchDelivery: ReminderDeliveryMode? = nil
    public var batchImportance: Int? = nil

    /// 最近一次批量应用的结果提示（如「已批量修改 3 项：启用、间隔 45 分钟」）。
    public private(set) var lastBatchFeedback: String? = nil
    public private(set) var phase: Phase = .editing

    /// 从当前设置构建全部提醒项（标准路径）。
    ///
    /// - Parameters:
    ///   - statuses: 各提醒项的当日状态文案（可选，如「下次 14:05 · 还有 41 分钟」）。
    ///   - pendingCheckpointIDs: 当前待确认（notified / escalated）的检查点 ID。
    ///   - selected: 初始勾选集合（默认不勾选）。
    public init(settings: AppSettings,
                statuses: [TaskID: String] = [:],
                pendingCheckpointIDs: [String] = [],
                selected: Set<TaskID> = []) {
        self.baselineSettings = settings
        self.rows = ReminderBatchCenter.rows(from: settings, statuses: statuses)
        self.pendingCheckpointIDs = pendingCheckpointIDs
        self.selected = selected
    }

    /// 直接注入行（测试或自定义列表用）；`baselineSettings` 为写回时的基准设置。
    public init(rows: [ReminderBatchRow],
                baselineSettings: AppSettings,
                pendingCheckpointIDs: [String] = [],
                selected: Set<TaskID> = []) {
        self.baselineSettings = baselineSettings
        self.rows = rows
        self.pendingCheckpointIDs = pendingCheckpointIDs
        self.selected = selected
    }

    // MARK: 只读派生

    public var selectedCount: Int { selected.count }
    public var dirtyRows: [ReminderBatchRow] { rows.filter(\.isDirty) }
    public var dirtyCount: Int { dirtyRows.count }
    public var hasChanges: Bool { dirtyCount > 0 }
    public var allSelected: Bool { !rows.isEmpty && selected.count == rows.count }
    public var someSelected: Bool { !selected.isEmpty && !allSelected }
    public var hasPendingConfirm: Bool { !pendingCheckpointIDs.isEmpty }

    /// 当前批量控件对应的修改内容。
    public var batchEdit: ReminderBatchEdit {
        ReminderBatchEdit(enabled: batchEnabled,
                          intervalMinutes: batchInterval,
                          deliveryMode: batchDelivery,
                          importance: batchImportance)
    }

    /// 是否可以执行批量应用（已选至少一项且至少设置了一项批量内容）。
    public var canApplyBatch: Bool { !selected.isEmpty && !batchEdit.isEmpty }

    /// 当前选择是否包含某个提醒项。
    public func isSelected(_ taskID: TaskID) -> Bool { selected.contains(taskID) }

    /// 查找某行。
    public func row(_ taskID: TaskID) -> ReminderBatchRow? {
        rows.first { $0.taskID == taskID }
    }

    // MARK: 选择

    public func toggleSelection(_ taskID: TaskID) {
        guard rows.contains(where: { $0.taskID == taskID }) else { return }
        if selected.contains(taskID) {
            selected.remove(taskID)
        } else {
            selected.insert(taskID)
        }
    }

    public func setSelected(_ taskID: TaskID, _ on: Bool) {
        guard rows.contains(where: { $0.taskID == taskID }) else { return }
        if on { selected.insert(taskID) } else { selected.remove(taskID) }
    }

    public func setAllSelected(_ on: Bool) {
        selected = on ? Set(rows.map(\.taskID)) : []
    }

    // MARK: 单行编辑

    public func setEnabled(_ taskID: TaskID, _ on: Bool) {
        update(taskID) { $0.enabled = on }
    }

    public func setInterval(_ taskID: TaskID, _ minutes: Int) {
        guard let index = rows.firstIndex(where: { $0.taskID == taskID }),
              rows[index].intervalOptions.contains(minutes) else { return }
        rows[index].draft.intervalMinutes = minutes
    }

    public func setDeliveryMode(_ taskID: TaskID, _ mode: ReminderDeliveryMode) {
        update(taskID) { $0.deliveryMode = mode }
    }

    public func setImportance(_ taskID: TaskID, _ importance: Int) {
        guard ReminderBatchCenter.importanceRange.contains(importance) else { return }
        update(taskID) { $0.importance = importance }
    }

    /// 把单个提醒项恢复为载入时的配置。
    public func resetRow(_ taskID: TaskID) {
        guard let index = rows.firstIndex(where: { $0.taskID == taskID }) else { return }
        rows[index].draft = rows[index].baseline
    }

    private func update(_ taskID: TaskID, _ mutate: (inout ReminderBatchFields) -> Void) {
        guard let index = rows.firstIndex(where: { $0.taskID == taskID }) else { return }
        mutate(&rows[index].draft)
    }

    // MARK: 批量修改

    public func resetBatchControls() {
        batchEnabled = nil
        batchInterval = nil
        batchDelivery = nil
        batchImportance = nil
    }

    /// 把当前批量控件应用到已选提醒项；返回发生变化的行数，并写入 `lastBatchFeedback`。
    @discardableResult
    public func applyBatchToSelection() -> Int {
        let edit = batchEdit
        guard !selected.isEmpty else {
            lastBatchFeedback = "请先勾选要批量修改的提醒项"
            return 0
        }
        guard !edit.isEmpty else {
            lastBatchFeedback = "请先选择要批量修改的内容（状态 / 间隔 / 投递方式 / 重要度）"
            return 0
        }
        let changed = ReminderBatchCenter.apply(edit, to: &rows, selected: selected)
        let description = ReminderBatchCenter.describe(edit).joined(separator: "、")
        if changed > 0 {
            lastBatchFeedback = "已批量修改 \(changed) 项：\(description)"
        } else {
            lastBatchFeedback = "已选项已是该配置，无需修改：\(description)"
        }
        return changed
    }

    public func clearBatchFeedback() {
        lastBatchFeedback = nil
    }

    // MARK: 提交 / 取消 / 反馈

    /// 生成提交内容（`confirmPending = true` 表示「统一确认」：保存修改 + 确认待处理提醒）。
    public func prepareSubmission(confirmPending: Bool) -> ReminderBatchSubmission {
        let applied = ReminderBatchCenter.applying(rows, to: baselineSettings)
        return ReminderBatchSubmission(candidateSettings: applied.settings,
                                       changes: applied.changes,
                                       confirmPending: confirmPending,
                                       pendingCheckpointIDs: pendingCheckpointIDs)
    }

    /// 点击取消：有未保存修改时先进入二次确认；否则直接取消（返回 true 表示视图应关闭）。
    /// 保存失败（`.failed`）后草稿仍然保留，取消同样需要二次确认。
    @discardableResult
    public func requestCancel() -> Bool {
        switch phase {
        case .editing, .failed:
            if hasChanges {
                phase = .discardConfirm
                return false
            }
            phase = .cancelled
            return true
        case .discardConfirm, .cancelled:
            phase = .cancelled
            return true
        case .saved:
            return true
        }
    }

    /// 二次确认里点「继续编辑」。
    public func keepEditing() {
        phase = .editing
    }

    /// 二次确认里点「放弃修改」。
    public func confirmDiscard() {
        phase = .cancelled
    }

    /// 上层保存成功后的反馈。
    public func markSaved(_ message: String) {
        phase = .saved(message)
    }

    /// 上层保存失败后的反馈（保留草稿，便于修改后重试）。
    public func markFailed(_ message: String) {
        phase = .failed(message)
    }

    /// 当前应展示的内联反馈文案与语义级别。
    public enum FeedbackKind: Equatable, Sendable {
        case info, success, warning, error
    }

    public struct Feedback: Equatable, Sendable {
        public let text: String
        public let kind: FeedbackKind
    }

    /// 弹窗底部反馈区当前应显示的内容（nil 表示不显示横幅）。
    public var currentFeedback: Feedback? {
        switch phase {
        case .editing:
            guard let text = lastBatchFeedback else { return nil }
            return Feedback(text: text, kind: .info)
        case .discardConfirm:
            return Feedback(text: "有 \(dirtyCount) 项修改尚未保存，确定放弃吗？", kind: .warning)
        case .saved(let message):
            return Feedback(text: message, kind: .success)
        case .failed(let message):
            return Feedback(text: message, kind: .error)
        case .cancelled:
            return nil
        }
    }
}
