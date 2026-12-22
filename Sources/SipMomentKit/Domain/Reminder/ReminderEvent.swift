import Foundation

public enum SleepState: String, Sendable, Equatable {
    case awake
    case asleep
    case locked
}

public enum NotificationAuthorization: String, Sendable, Equatable {
    case notDetermined
    case denied
    case authorized
    case provisional
    case ephemeral

    /// 只有授权状态才允许投递系统通知。
    public var canDeliver: Bool {
        switch self {
        case .authorized, .provisional, .ephemeral: return true
        case .denied, .notDetermined: return false
        }
    }

    public var displayName: String {
        switch self {
        case .notDetermined: return "未请求"
        case .denied: return "已拒绝"
        case .authorized: return "已授权"
        case .provisional: return "临时授权"
        case .ephemeral: return "临时（App Clip）"
        }
    }
}

// MARK: - 事件

public enum ReminderEvent: Equatable, Sendable {
    case checkpointReached(Checkpoint)
    case preNoticeDue(Checkpoint)
    case responseWindowElapsed(checkpointID: String)
    case snoozeDue(checkpointID: String, at: Date)
    case escalationDelayElapsed(checkpointID: String)
    case userLogged(entryID: String, amountMl: Int, checkpointID: String?)
    case snooze(checkpointID: String, minutes: Int)
    case skip(checkpointID: String)
    case sleep
    case wake(at: Date)
    case lock
    case unlock
    case idleBegan
    case idleEnded
    case frontmostAppChanged(bundleID: String?)
    case settingsChanged(AppSettings)
    case strictModeChanged(Bool)
    case pauseBegan(PauseScope)
    case pauseEnded
    case notificationAuthorizationChanged(NotificationAuthorization)
    case dayRollover(LocalDate)
    case clockJumped(from: Date, to: Date)

    public var debugName: String {
        switch self {
        case .checkpointReached: return "checkpointReached"
        case .preNoticeDue: return "preNoticeDue"
        case .responseWindowElapsed: return "responseWindowElapsed"
        case .snoozeDue: return "snoozeDue"
        case .escalationDelayElapsed: return "escalationDelayElapsed"
        case .userLogged: return "userLogged"
        case .snooze: return "snooze"
        case .skip: return "skip"
        case .sleep: return "sleep"
        case .wake: return "wake"
        case .lock: return "lock"
        case .unlock: return "unlock"
        case .idleBegan: return "idleBegan"
        case .idleEnded: return "idleEnded"
        case .frontmostAppChanged: return "frontmostAppChanged"
        case .settingsChanged: return "settingsChanged"
        case .strictModeChanged: return "strictModeChanged"
        case .pauseBegan: return "pauseBegan"
        case .pauseEnded: return "pauseEnded"
        case .notificationAuthorizationChanged: return "notificationAuthorizationChanged"
        case .dayRollover: return "dayRollover"
        case .clockJumped: return "clockJumped"
        }
    }
}
