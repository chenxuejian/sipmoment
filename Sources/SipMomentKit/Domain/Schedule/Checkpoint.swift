import Foundation

// MARK: - 类型别名

typealias TaskID = String
typealias DeliveryID = String
typealias WindowID = String
typealias ChannelID = String

enum TaskIDs {
    static let water: TaskID = "water"
    static let eyeRest: TaskID = "eyeRest"
    static let standUp: TaskID = "standUp"
    static let system: TaskID = "system"
}

enum ChannelIDs {
    static let systemNotification: ChannelID = "systemNotification"
    static let floatingCard: ChannelID = "floatingCard"
    static let fullScreen: ChannelID = "fullScreen"
    static let menuBarBadge: ChannelID = "menuBarBadge"
}

// MARK: - Checkpoint

struct Checkpoint: Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case opening      // 开场地（上班开始）
        case regular      // 段内步进
        case segmentStart // 下午段起始地（午休结束）
        case closing      // 收尾地（下班）

        var displayName: String {
            switch self {
            case .opening: return "开场"
            case .regular: return "常规"
            case .segmentStart: return "下午开场"
            case .closing: return "收尾"
            }
        }
    }

    /// 稳定 ID：`"water-2026-12-19-10:30"`，用于幂等与事件关联。
    let id: String
    let taskID: TaskID
    let localDate: LocalDate
    let at: Date
    let kind: Kind
    /// 当日序号（0 起）。
    let sequence: Int

    init(id: String, taskID: TaskID, localDate: LocalDate, at: Date, kind: Kind, sequence: Int) {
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
    func minuteOfDay(in calendar: Calendar) -> Int {
        calendar.minuteOfDay(of: at)
    }
}
