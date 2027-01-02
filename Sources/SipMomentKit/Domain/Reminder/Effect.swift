import Foundation

// MARK: - 投递物

public enum DeliveryAction: String, Codable, Sendable {
    case log250
    case snooze
    case skip

    var title: String {
        switch self {
        case .log250: return "喝了 250 ml"
        case .snooze: return "稍后 10 分钟"
        case .skip: return "跳过这次"
        }
    }
}

public enum DeliveryKind: String, Codable, Sendable {
    case systemNotification
    case floatingCard
    case fullScreen
    case badge
}

/// 一次提醒投递。由 reducer 构造，通道只负责投递，不构造文案。
public struct Delivery: Equatable, Sendable {
    public let id: DeliveryID
    public let kind: DeliveryKind
    public let taskID: TaskID
    public let checkpointID: String
    public let title: String
    public let body: String
    public let secondaryLine: String?
    public let expectedMl: Int?
    public let drankMl: Int?
    public let shortfallMl: Int?
    public let goalMl: Int?
    public let soundEnabled: Bool
    public let actions: [DeliveryAction]
    public let createdAt: Date
    /// 稍后重排后重新投递的标记（文案不同）
    public let isSnoozeResume: Bool

    public init(id: DeliveryID,
         kind: DeliveryKind,
         taskID: TaskID,
         checkpointID: String,
         title: String,
         body: String,
         secondaryLine: String? = nil,
         expectedMl: Int? = nil,
         drankMl: Int? = nil,
         shortfallMl: Int? = nil,
         goalMl: Int? = nil,
         soundEnabled: Bool = true,
         actions: [DeliveryAction] = [],
         createdAt: Date,
         isSnoozeResume: Bool = false) {
        self.id = id
        self.kind = kind
        self.taskID = taskID
        self.checkpointID = checkpointID
        self.title = title
        self.body = body
        self.secondaryLine = secondaryLine
        self.expectedMl = expectedMl
        self.drankMl = drankMl
        self.shortfallMl = shortfallMl
        self.goalMl = goalMl
        self.soundEnabled = soundEnabled
        self.actions = actions
        self.createdAt = createdAt
        self.isSnoozeResume = isSnoozeResume
    }
}

// MARK: - 全屏严格模式请求

/// 聚合列表中的单个条目（v2.12 融合提醒）。
public struct MergedReminderItem: Equatable, Sendable {
    public let checkpointID: String
    public let taskID: TaskID
    /// 该条目是否允许全屏强弹窗（用于 UI 决定「全部完成」是否包含它）
    public let allowsStrongPopup: Bool
    /// 该条目是否记录饮水量（饮水项为 true，其他为 false）
    public let shouldLogWater: Bool
    /// 该条目主按钮文案（如「已完成，继续工作」）
    public let confirmButtonTitle: String

    public init(checkpointID: String,
                taskID: TaskID,
                allowsStrongPopup: Bool,
                shouldLogWater: Bool,
                confirmButtonTitle: String) {
        self.checkpointID = checkpointID
        self.taskID = taskID
        self.allowsStrongPopup = allowsStrongPopup
        self.shouldLogWater = shouldLogWater
        self.confirmButtonTitle = confirmButtonTitle
    }
}

public struct FullScreenRequest: Equatable, Sendable {
    public let windowID: WindowID
    public let checkpointID: String
    public let taskID: TaskID
    public let headline: String
    public let detail: String
    /// 确认按钮禁用时长（秒），默认 10
    public let countdownSeconds: Int
    public let unlockableAt: Date
    public let confirmAmountMl: Int
    public let snoozeMinutes: Int
    /// v2：确认按钮文案（nil 时用「我喝了 N ml」）
    public let confirmButtonTitle: String?
    /// v2：稍后按钮文案（nil 时用「稍后 N 分钟」）
    public let snoozeButtonTitle: String?
    /// v2：是否显示「长按跳过」
    public let allowsLongPressSkip: Bool
    /// v2：是否显示「退出严格模式」
    public let allowsExitStrictMode: Bool
    /// v2：确认时是否记录饮水量（false 表示仅标记完成）
    public let shouldLogWater: Bool
    /// 快捷饮水容量档位（非空时全屏展示三档快捷按钮，替代单一确认按钮）
    public let quickAddMlOptions: [Int]
    /// v2.12：聚合列表条目（非空时全屏展示聚合列表 + 「全部完成」主按钮）
    public let mergedItems: [MergedReminderItem]
    /// v3.4：统一强弹窗 Digest——一次弹窗内展示的全部已启用提醒项（各带独立启用开关）。
    public let digestItems: [StrongPopupDigestItem]

    public init(windowID: WindowID,
                checkpointID: String,
                taskID: TaskID,
                headline: String,
                detail: String,
                countdownSeconds: Int,
                unlockableAt: Date,
                confirmAmountMl: Int,
                snoozeMinutes: Int,
                confirmButtonTitle: String? = nil,
                snoozeButtonTitle: String? = nil,
                allowsLongPressSkip: Bool = true,
                allowsExitStrictMode: Bool = true,
                shouldLogWater: Bool = true,
                quickAddMlOptions: [Int] = [],
                mergedItems: [MergedReminderItem] = [],
                digestItems: [StrongPopupDigestItem] = []) {
        self.windowID = windowID
        self.checkpointID = checkpointID
        self.taskID = taskID
        self.headline = headline
        self.detail = detail
        self.countdownSeconds = countdownSeconds
        self.unlockableAt = unlockableAt
        self.confirmAmountMl = confirmAmountMl
        self.snoozeMinutes = snoozeMinutes
        self.confirmButtonTitle = confirmButtonTitle
        self.snoozeButtonTitle = snoozeButtonTitle
        self.allowsLongPressSkip = allowsLongPressSkip
        self.allowsExitStrictMode = allowsExitStrictMode
        self.shouldLogWater = shouldLogWater
        self.quickAddMlOptions = quickAddMlOptions
        self.mergedItems = mergedItems
        self.digestItems = digestItems
    }

    /// 实际生效的全屏快捷饮水档位：喝水任务即使构造时未显式传值也回退到统一三档。
    public var resolvedQuickAddMlOptions: [Int] {
        if !quickAddMlOptions.isEmpty { return quickAddMlOptions }
        return taskID == TaskIDs.water ? ReminderConstants.quickAddAmounts : []
    }

    /// v2.12：是否为聚合列表模式（合并了多个提醒）。
    public var isMerged: Bool { !mergedItems.isEmpty }

    /// v3.4：是否为统一强弹窗 Digest 模式（一屏展示全部已启用提醒项）。
    public var isDigest: Bool { !digestItems.isEmpty }

    /// v3.4：Digest 摘要文案（如「共 4 项提醒 · 2 项待处理」）。
    public var digestSummaryText: String? {
        isDigest ? StrongPopupDigest.summary(digestItems) : nil
    }

    /// v2.12：聚合列表顶部摘要文案（如「3 项待办」）。
    public var mergedSummaryText: String? {
        isMerged ? "\(mergedItems.count) 项待办" : nil
    }

    /// v3.4：返回一个带 Digest 列表的新请求（原请求内容与触发逻辑相关字段逐字保留）。
    public func withDigestItems(_ items: [StrongPopupDigestItem]) -> FullScreenRequest {
        FullScreenRequest(
            windowID: windowID,
            checkpointID: checkpointID,
            taskID: taskID,
            headline: headline,
            detail: detail,
            countdownSeconds: countdownSeconds,
            unlockableAt: unlockableAt,
            confirmAmountMl: confirmAmountMl,
            snoozeMinutes: snoozeMinutes,
            confirmButtonTitle: confirmButtonTitle,
            snoozeButtonTitle: snoozeButtonTitle,
            allowsLongPressSkip: allowsLongPressSkip,
            allowsExitStrictMode: allowsExitStrictMode,
            shouldLogWater: shouldLogWater,
            quickAddMlOptions: quickAddMlOptions,
            mergedItems: mergedItems,
            digestItems: items
        )
    }

    /// v2.12：聚合列表主按钮文案（饮水项保留三档独立记录，其余走「全部完成」）。
    public var mergedConfirmTitle: String { "全部完成" }
}

// MARK: - 菜单栏快照

public struct MenuBarSnapshot: Equatable, Sendable {
    public var drankMl: Int
    public var goalMl: Int
    public var percent: Int
    public var isPaused: Bool
    public var isGoalReached: Bool
    public var badgeCount: Int
    public var accessibilityLabel: String

    static let empty = MenuBarSnapshot(
        drankMl: 0, goalMl: 0, percent: 0,
        isPaused: false, isGoalReached: false, badgeCount: 0,
        accessibilityLabel: "饮刻"
    )
}

// MARK: - 持久化事件记录

/// `reminder_events` 表的一行（内存表示）。
public struct EventRecord: Equatable, Sendable {
    public let id: String
    public let checkpointID: String?
    public let taskID: String
    /// planned | preNotice | notified | escalated | snoozed | completed | skipped | missed
    /// | strictDailyCap | import
    public let kind: String
    public let stateBefore: String?
    public let stateAfter: String?
    /// miss / skip 原因；`completed` 时承载 entryID；`snoozed` 时承载 until 的 ISO8601
    public let reason: String?
    public let localDate: LocalDate
    public let occurredAtUTC: Date
    public let expectedMl: Int?
    public let drankMl: Int?
    public let shortfallMl: Int?
    public let snoozeCount: Int?

    public init(id: String = UUID().uuidString.lowercased(),
         checkpointID: String? = nil,
         taskID: String = TaskIDs.water,
         kind: String,
         stateBefore: String? = nil,
         stateAfter: String? = nil,
         reason: String? = nil,
         localDate: LocalDate,
         occurredAtUTC: Date,
         expectedMl: Int? = nil,
         drankMl: Int? = nil,
         shortfallMl: Int? = nil,
         snoozeCount: Int? = nil) {
        self.id = id
        self.checkpointID = checkpointID
        self.taskID = taskID
        self.kind = kind
        self.stateBefore = stateBefore
        self.stateAfter = stateAfter
        self.reason = reason
        self.localDate = localDate
        self.occurredAtUTC = occurredAtUTC
        self.expectedMl = expectedMl
        self.drankMl = drankMl
        self.shortfallMl = shortfallMl
        self.snoozeCount = snoozeCount
    }
}

// MARK: - 副作用（声明式）

public enum Effect: Equatable, Sendable {
    case scheduleWakeup(at: Date, key: String)
    case cancelWakeup(key: String)
    case present(Delivery)
    case dismiss(deliveryID: DeliveryID)
    case presentFullScreen(FullScreenRequest)
    case dismissFullScreen(windowID: WindowID)
    case updateMenuBar(MenuBarSnapshot)
    case refreshProgress
    case persist(EventRecord)
    /// 严格模式连续跳过 2 次 → 当日降级到指定时刻
    case setStrictDegraded(until: Date)
    /// 严格模式 / 强弹窗升级成功：记录升级次数与来源任务（用于跨任务/同任务最小间隔统计）
    case noteStrictEscalation(taskID: TaskID)
    case noteLongPressSkip
    case none
}

// MARK: - Wakeup key 约定

public enum WakeupKey {
    public static func checkpoint(_ id: String) -> String { "cp:\(id)" }
    public static func snooze(_ id: String) -> String { "snooze:\(id)" }
    public static func window(_ id: String) -> String { "window:\(id)" }
    public static func escalate(_ id: String) -> String { "escalate:\(id)" }
    /// 提前预告唤醒（preNoticeEnabled 开启时，检查点前 60 秒触发 preNoticeDue）
    public static func preNotice(_ id: String) -> String { "preNotice:\(id)" }
    public static let dayRollover = "dayRollover"
    public static let idleTick = "idleTick"
    /// v3.0：限时专注会话结束唤醒
    public static let focusEnd = "focusEnd"
    /// 手动暂停到点唤醒（pauseUntil 到期自动恢复提醒节奏）
    public static let pauseEnd = "pauseEnd"
}
