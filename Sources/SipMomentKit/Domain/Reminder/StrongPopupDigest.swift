import Foundation

// MARK: - 统一强弹窗 Digest（v3.4）

/// 统一强弹窗中的一个提醒项：完整保留原有提醒文案（标题 + 说明），并带独立启用开关。
///
/// `enabled` 与设置的 `taskConfigs[taskID].enabled` 是同一个事实源：关闭后该提醒项
/// 不再生成检查点、不再出现在任何强弹窗中；可在设置页或主面板「统一处理」重新启用。
public struct StrongPopupDigestItem: Equatable, Sendable {
    public let taskID: TaskID
    /// 设置页 / 统一处理中心的名称（如「喝水 / 补水」）。
    public let name: String
    /// SF Symbol 名称。
    public let symbol: String
    /// 原有提醒内容：该任务 `fullScreenCopy.headline`（缺失时回落名称）。
    public let headline: String
    /// 原有提醒内容：该任务 `fullScreenCopy.detail`（缺失时为空）。
    public let detail: String
    /// 独立启用开关。
    public let enabled: Bool
    /// 当前是否有正在等待响应的检查点（notified / escalated）。
    public let needsAction: Bool
    /// 需要处理的检查点 ID（无则 nil），供「全部完成」统一确认。
    public let checkpointID: String?

    public init(taskID: TaskID,
                name: String,
                symbol: String,
                headline: String,
                detail: String,
                enabled: Bool,
                needsAction: Bool,
                checkpointID: String?) {
        self.taskID = taskID
        self.name = name
        self.symbol = symbol
        self.headline = headline
        self.detail = detail
        self.enabled = enabled
        self.needsAction = needsAction
        self.checkpointID = checkpointID
    }
}

/// 协调器为 Digest 准备的「原有文案」条目：直接取自各任务的 `fullScreenCopy`，
/// 保证弹窗内展示的内容与原本逐条弹出时完全一致。
public struct StrongPopupDigestContent: Equatable, Sendable {
    public let taskID: TaskID
    public let headline: String
    public let detail: String

    public init(taskID: TaskID, headline: String, detail: String) {
        self.taskID = taskID
        self.headline = headline
        self.detail = detail
    }
}

/// 统一强弹窗的纯函数逻辑：构建全量列表、可见性过滤、摘要文案与统一完成 ID 集合。
public enum StrongPopupDigest {

    /// 按 `TaskDisplayCatalog.order`（与设置页一致）构建全部**已启用**提醒项。
    ///
    /// - 关闭的提醒项（`enabled=false`）不进入列表，因此不会出现在强弹窗中；
    /// - 每项文案来自 `contents`（任务自身 `fullScreenCopy`），不改写、不截断；
    /// - `needsAction` / `checkpointID` 取自当前状态机中该任务最早一个
    ///   notified / escalated 检查点，用于「本次待处理」与统一确认。
    public static func items(settings: AppSettings,
                             contents: [StrongPopupDigestContent],
                             states: [String: ReminderState],
                             checkpoints: [Checkpoint]) -> [StrongPopupDigestItem] {
        let contentByTask = Dictionary(contents.map { ($0.taskID, $0) }, uniquingKeysWith: { first, _ in first })
        // 每项取最早一个待响应检查点（按 at 升序，稳定可预期）
        var activeByTask: [TaskID: Checkpoint] = [:]
        for cp in checkpoints.sorted(by: { $0.at < $1.at }) {
            guard let state = states[cp.id] else { continue }
            let active: Bool
            switch state {
            case .notified, .escalated: active = true
            default: active = false
            }
            guard active, activeByTask[cp.taskID] == nil else { continue }
            activeByTask[cp.taskID] = cp
        }

        return TaskDisplayCatalog.order.compactMap { (taskID, name, symbol) in
            let config = settings.reminder.taskConfigs[taskID]
            let enabled = config?.enabled ?? false
            guard enabled else { return nil }
            let content = contentByTask[taskID]
            let active = activeByTask[taskID]
            return StrongPopupDigestItem(
                taskID: taskID,
                name: name,
                symbol: symbol,
                headline: content?.headline ?? name,
                detail: content?.detail ?? "",
                enabled: enabled,
                needsAction: active != nil,
                checkpointID: active?.id
            )
        }
    }

    /// 运行时开关被关闭的任务（本次弹窗内即时移除），过滤出当前应展示的项。
    public static func visibleItems(_ items: [StrongPopupDigestItem],
                                    disabled: Set<TaskID>) -> [StrongPopupDigestItem] {
        items.filter { $0.enabled && !disabled.contains($0.taskID) }
    }

    /// 列表摘要：「共 N 项提醒 · M 项待处理」。
    public static func summary(_ items: [StrongPopupDigestItem]) -> String {
        let pending = items.filter(\.needsAction).count
        return pending > 0 ? "共 \(items.count) 项提醒 · \(pending) 项待处理" : "共 \(items.count) 项提醒"
    }

    /// 「全部完成」应完成的检查点：本次合并组中「仍启用」任务的检查点，
    /// 加上列表中所有仍启用且待处理的检查点，按首次出现顺序去重。
    /// 用户在弹窗内关闭的提醒项不再参与统一完成。
    public static func completionCheckpointIDs(items: [StrongPopupDigestItem],
                                                disabled: Set<TaskID>,
                                                mergedItems: [MergedReminderItem]) -> [String] {
        let visible = visibleItems(items, disabled: disabled)
        let visibleTaskIDs = Set(visible.map(\.taskID))
        var result: [String] = []
        var seen = Set<String>()
        for item in mergedItems where visibleTaskIDs.contains(item.taskID) {
            if seen.insert(item.checkpointID).inserted { result.append(item.checkpointID) }
        }
        for item in visible where item.needsAction {
            guard let id = item.checkpointID else { continue }
            if seen.insert(id).inserted { result.append(id) }
        }
        return result
    }
}
