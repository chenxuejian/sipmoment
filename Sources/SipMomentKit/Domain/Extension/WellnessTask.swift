import Foundation

/// 任务上下文：任务自己算文案 / 快照时需要的全部输入（纯数据）。
public struct TaskContext {
    public let now: Date
    public let schedule: WorkSchedule
    public let settings: AppSettings
    public let calendar: Calendar
    public let drankMl: Int
    public let expectedMl: Int
    public let shortfallMl: Int
    public let isSnoozeResume: Bool

    public init(now: Date,
                schedule: WorkSchedule,
                settings: AppSettings,
                calendar: Calendar,
                drankMl: Int,
                expectedMl: Int,
                shortfallMl: Int,
                isSnoozeResume: Bool) {
        self.now = now
        self.schedule = schedule
        self.settings = settings
        self.calendar = calendar
        self.drankMl = drankMl
        self.expectedMl = expectedMl
        self.shortfallMl = shortfallMl
        self.isSnoozeResume = isSnoozeResume
    }
}

/// 该检查点的策略：是否允许升级、合并优先级、是否参与门控。
public struct CheckpointPolicy: Equatable, Sendable {
    /// 饮水 true；护眼/起身 false（P1-06 默认不升级）
    public var allowsEscalation: Bool
    /// water 100 / standUp 60 / eyeRest 40
    public var mergePriority: Int
    /// 合并窗口（秒）
    public var mergeWindowSeconds: Int
    /// 饮水 true；护眼/起身 false（它们没有「缺口」概念）
    public var requiresShortfallGate: Bool
    /// nil = 不限
    public var maxPerDay: Int?

    public init(allowsEscalation: Bool,
                mergePriority: Int,
                mergeWindowSeconds: Int,
                requiresShortfallGate: Bool,
                maxPerDay: Int?) {
        self.allowsEscalation = allowsEscalation
        self.mergePriority = mergePriority
        self.mergeWindowSeconds = mergeWindowSeconds
        self.requiresShortfallGate = requiresShortfallGate
        self.maxPerDay = maxPerDay
    }

    public static let water = CheckpointPolicy(allowsEscalation: true,
                                               mergePriority: 100,
                                               mergeWindowSeconds: 90,
                                               requiresShortfallGate: true,
                                               maxPerDay: nil)

    public static let eyeRest = CheckpointPolicy(allowsEscalation: false,
                                                 mergePriority: 40,
                                                 mergeWindowSeconds: 90,
                                                 requiresShortfallGate: false,
                                                 maxPerDay: nil)

    public static let standUp = CheckpointPolicy(allowsEscalation: false,
                                                 mergePriority: 60,
                                                 mergeWindowSeconds: 90,
                                                 requiresShortfallGate: false,
                                                 maxPerDay: nil)
}

/// 进度快照（菜单栏 / Popover 副标题用）。
public struct TaskSnapshot: Equatable, Sendable {
    public let taskID: TaskID
    public let headline: String
    public let detail: String
    public let done: Int
    public let total: Int
}

/// 扩展点 1：可插拔任务。
///
/// 新增护眼 / 起身 / 自定义任务 = 实现本协议 + 在 `AppContainer` 注册一行，
/// **不需要修改 `ReminderCoordinator` / `ReminderEngine` / reducer**。
public protocol WellnessTask: AnyObject {
    var id: TaskID { get }
    var displayName: String { get }

    /// 该任务在某日生成的检查点（纯函数）。
    func checkpoints(for day: LocalDate,
                     schedule: WorkSchedule,
                     settings: AppSettings,
                     calendar: Calendar) -> [Checkpoint]

    /// 该检查点的策略。
    func policy(for checkpoint: Checkpoint, context: TaskContext) -> CheckpointPolicy

    /// 文案（解释性文案由任务自己负责）。
    func copy(for checkpoint: Checkpoint, context: TaskContext) -> NotificationCopy

    /// 进度快照。
    func snapshot(context: TaskContext) -> TaskSnapshot?
}
