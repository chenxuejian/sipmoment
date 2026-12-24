import Foundation

// MARK: - 类型别名

public typealias TaskID = String
public typealias DeliveryID = String
public typealias WindowID = String
public typealias ChannelID = String

public enum TaskIDs {
    public static let water: TaskID = "water"
    public static let eyeRest: TaskID = "eyeRest"
    public static let standUp: TaskID = "standUp"
    public static let stretch: TaskID = "stretch"
    public static let posture: TaskID = "posture"
    public static let breathing: TaskID = "breathing"
    public static let microBreak: TaskID = "microBreak"
    public static let pomodoro: TaskID = "pomodoro"
    public static let bedtime: TaskID = "bedtime"
    public static let screenTime: TaskID = "screenTime"
    public static let sunlight: TaskID = "sunlight"
    public static let pelvicFloor: TaskID = "pelvicFloor"
    public static let system: TaskID = "system"
}

public enum ChannelIDs {
    public static let systemNotification: ChannelID = "systemNotification"
    public static let floatingCard: ChannelID = "floatingCard"
    public static let fullScreen: ChannelID = "fullScreen"
    public static let menuBarBadge: ChannelID = "menuBarBadge"
}

// MARK: - Checkpoint

public struct Checkpoint: Identifiable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case opening      // 开场地（上班开始）
        case regular      // 段内步进
        case segmentStart // 下午段起始地（午休结束）
        case closing      // 收尾地（下班）

        public var displayName: String {
            switch self {
            case .opening: return "开场"
            case .regular: return "常规"
            case .segmentStart: return "下午开场"
            case .closing: return "收尾"
            }
        }
    }

    /// 稳定 ID：`"water-2026-12-19-10:30"`，用于幂等与事件关联。
    public let id: String
    public let taskID: TaskID
    public let localDate: LocalDate
    public let at: Date
    public let kind: Kind
    /// 当日序号（0 起）。
    public let sequence: Int

    public init(id: String, taskID: TaskID, localDate: LocalDate, at: Date, kind: Kind, sequence: Int) {
        self.id = id
        self.taskID = taskID
        self.localDate = localDate
        self.at = at
        self.kind = kind
        self.sequence = sequence
    }
}

extension Checkpoint {
    /// 检查点的本地分钟数（用于文案 / 午休判定）。
    public func minuteOfDay(in calendar: Calendar) -> Int {
        calendar.minuteOfDay(of: at)
    }
}
