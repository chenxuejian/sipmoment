import Foundation

// MARK: - 投递物

enum DeliveryAction: String, Codable, Sendable {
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

enum DeliveryKind: String, Codable, Sendable {
    case systemNotification
    case floatingCard
    case fullScreen
    case badge
}

/// 一次提醒投递。由 reducer 构造，通道只负责投递，不构造文案。
struct Delivery: Equatable, Sendable {
    let id: DeliveryID
    let kind: DeliveryKind
    let taskID: TaskID
    let checkpointID: String
    let title: String
    let body: String
    let secondaryLine: String?
    let expectedMl: Int?
    let drankMl: Int?
    let shortfallMl: Int?
    let goalMl: Int?
    let soundEnabled: Bool
    let actions: [DeliveryAction]
    let createdAt: Date
    /// 稍后重排后重新投递的标记（文案不同）
    let isSnoozeResume: Bool

    init(id: DeliveryID,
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

struct FullScreenRequest: Equatable, Sendable {
    let windowID: WindowID
    let checkpointID: String
    let taskID: TaskID
    let headline: String
    let detail: String
    /// 确认按钮禁用时长（秒），默认 10
    let countdownSeconds: Int
    let unlockableAt: Date
    let confirmAmountMl: Int
    let snoozeMinutes: Int
}

// MARK: - 菜单栏快照

struct MenuBarSnapshot: Equatable, Sendable {
    var drankMl: Int
    var goalMl: Int
    var percent: Int
    var isPaused: Bool
    var isGoalReached: Bool
    var badgeCount: Int
    var accessibilityLabel: String

    static let empty = MenuBarSnapshot(
        drankMl: 0, goalMl: 0, percent: 0,
        isPaused: false, isGoalReached: false, badgeCount: 0,
        accessibilityLabel: "饮刻"
    )
}

// MARK: - 持久化事件记录

/// `reminder_events` 表的一行（内存表示）。
struct EventRecord: Equatable, Sendable {
    let id: String
    let checkpointID: String?
    let taskID: String
    /// planned | preNotice | notified | escalated | snoozed | completed | skipped | missed
    /// | strictDailyCap | import
    let kind: String
    let stateBefore: String?
    let stateAfter: String?
    /// miss / skip 原因；`completed` 时承载 entryID；`snoozed` 时承载 until 的 ISO8601
    let reason: String?
    let localDate: LocalDate
    let occurredAtUTC: Date
    let expectedMl: Int?
    let drankMl: Int?
    let shortfallMl: Int?
    let snoozeCount: Int?

    init(id: String = UUID().uuidString.lowercased(),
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

enum Effect: Equatable, Sendable {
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
    case noteStrictEscalation
    case noteLongPressSkip
    case none
}

// MARK: - Wakeup key 约定

enum WakeupKey {
    static func checkpoint(_ id: String) -> String { "cp:\(id)" }
    static func snooze(_ id: String) -> String { "snooze:\(id)" }
    static func window(_ id: String) -> String { "window:\(id)" }
    static func escalate(_ id: String) -> String { "escalate:\(id)" }
    static let dayRollover = "dayRollover"
    static let idleTick = "idleTick"
}
