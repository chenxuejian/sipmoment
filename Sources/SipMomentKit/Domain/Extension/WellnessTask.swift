import Foundation

/// 任务上下文：任务自己算文案 / 快照时需要的全部输入（纯数据）。
struct TaskContext {
    let now: Date
    let schedule: WorkSchedule
    let settings: AppSettings
    let calendar: Calendar
    let drankMl: Int
    let expectedMl: Int
    let shortfallMl: Int
    let isSnoozeResume: Bool
}

/// 该检查点的策略：是否允许升级、合并优先级、是否参与门控。
struct CheckpointPolicy: Equatable, Sendable {
    /// 饮水 true；护眼/起身 false（P1-06 默认不升级）
    var allowsEscalation: Bool
    /// water 100 / standUp 60 / eyeRest 40
    var mergePriority: Int
    /// 合并窗口（秒）
    var mergeWindowSeconds: Int
    /// 饮水 true；护眼/起身 false（它们没有「缺口」概念）
    var requiresShortfallGate: Bool
    /// nil = 不限
    var maxPerDay: Int?

    static let water = CheckpointPolicy(allowsEscalation: true,
                                        mergePriority: 100,
                                        mergeWindowSeconds: 90,
                                        requiresShortfallGate: true,
                                        maxPerDay: nil)

    static let eyeRest = CheckpointPolicy(allowsEscalation: false,
                                          mergePriority: 40,
                                          mergeWindowSeconds: 90,
                                          requiresShortfallGate: false,
                                          maxPerDay: nil)

    static let standUp = CheckpointPolicy(allowsEscalation: false,
                                          mergePriority: 60,
                                          mergeWindowSeconds: 90,
                                          requiresShortfallGate: false,
                                          maxPerDay: nil)
}

/// 进度快照（菜单栏 / Popover 副标题用）。
struct TaskSnapshot: Equatable, Sendable {
    let taskID: TaskID
    let headline: String
    let detail: String
    let done: Int
    let total: Int
}

/// 扩展点 1：可插拔任务。
///
/// 新增护眼 / 起身 / 自定义任务 = 实现本协议 + 在 `AppContainer` 注册一行，
/// **不需要修改 `ReminderCoordinator` / `ReminderEngine` / reducer**。
protocol WellnessTask: AnyObject {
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
