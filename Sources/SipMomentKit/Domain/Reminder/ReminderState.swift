import Foundation

// MARK: - 原因枚举

public enum MissReason: String, Codable, Sendable, Equatable {
    case gateSuppressed       // shortfall < 门限
    case goalReached          // 已达标
    case manualPause
    case sleep
    case lock
    case idle
    case meetingWhitelist
    case lunch
    case responseWindow       // 通知后无人响应
    case snoozeLimit          // 稍后次数用尽
    case snoozeGate           // 稍后重排后门控不通过
    case pastWorkHours        // 稍后落在下班后
    case dayRollover          // 跨零点强制终结
    case mergedIntoPrimary    // 被合并进主任务通知，无独立动作
    case strictDailyCap       // 严格模式当日次数用尽（降级为普通通知）
    case clockJumped          // 手动改表跨越多个检查点
    case scheduleChanged      // 工作时段被修改后消失的检查点
    case scheduledDND         // v3.0：命中定时免打扰窗口（全部静默）
    case focusSession         // v3.0：专注会话期间静默（结束汇总为一条摘要）
    case focusSilent          // v3.0：任务投递方式为「仅记录」

    public var displayName: String {
        switch self {
        case .gateSuppressed: return "缺口未达门限"
        case .goalReached: return "已达标"
        case .manualPause: return "手动暂停"
        case .sleep: return "系统睡眠"
        case .lock: return "锁屏"
        case .idle: return "空闲"
        case .meetingWhitelist: return "会议白名单"
        case .lunch: return "午休"
        case .responseWindow: return "通知无响应"
        case .snoozeLimit: return "稍后次数用尽"
        case .snoozeGate: return "稍后重排后缺口不足"
        case .pastWorkHours: return "已过下班"
        case .dayRollover: return "跨零点"
        case .mergedIntoPrimary: return "已合并进主任务"
        case .strictDailyCap: return "严格模式日上限"
        case .clockJumped: return "系统时间跳变"
        case .scheduleChanged: return "工作时段变更"
        case .scheduledDND: return "定时免打扰"
        case .focusSession: return "专注会话"
        case .focusSilent: return "仅记录（静默层级）"
        }
    }
}

public enum SkipReason: String, Codable, Sendable, Equatable {
    case userAction
    case longPressExit
    case strictDegraded

    public var displayName: String {
        switch self {
        case .userAction: return "用户跳过"
        case .longPressExit: return "长按退出"
        case .strictDegraded: return "严格模式降级"
        }
    }
}

// MARK: - 七态（+ PreNotice 可选态）

public enum ReminderState: Equatable, Sendable {
    case planned
    case preNotice
    case notified(deliveryID: DeliveryID, notifiedAt: Date, snoozeCount: Int)
    case escalated(windowID: WindowID, shownAt: Date, unlockableAt: Date)
    case snoozed(until: Date, count: Int, originCheckpointID: String)
    case completed(entryID: String, amountMl: Int)
    case skipped(reason: SkipReason)
    case missed(reason: MissReason)

    /// 终态无出边（PRD 7.4(4)）。
    public var isTerminal: Bool {
        switch self {
        case .completed, .skipped, .missed: return true
        default: return false
        }
    }

    /// 正在占用用户注意力的状态（需要 dismiss 的）。
    public var isActive: Bool {
        switch self {
        case .notified, .escalated, .snoozed: return true
        default: return false
        }
    }

    /// 持久化 / 重放 / 诊断用的稳定标签。
    public var kindLabel: String {
        switch self {
        case .planned: return "planned"
        case .preNotice: return "preNotice"
        case .notified: return "notified"
        case .escalated: return "escalated"
        case .snoozed: return "snoozed"
        case .completed: return "completed"
        case .skipped: return "skipped"
        case .missed: return "missed"
        }
    }

    /// 合并时「仅同状态」的判据。
    public var mergeKind: String { kindLabel }

    public var displayName: String {
        switch self {
        case .planned: return "计划"
        case .preNotice: return "预告"
        case .notified: return "已通知"
        case .escalated: return "已升级"
        case .snoozed: return "稍后"
        case .completed: return "已完成"
        case .skipped: return "已跳过"
        case .missed(let reason): return "已错过（\(reason.displayName)）"
        }
    }
}
