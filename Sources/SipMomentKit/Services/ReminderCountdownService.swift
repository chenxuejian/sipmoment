import Foundation

// MARK: - 单个提醒事项的倒计时

/// 某个提醒事项距离下一次触发的倒计时（纯数据，UI 只读）。
public struct ReminderCountdown: Equatable, Sendable {
    public let taskID: TaskID
    public let displayName: String
    /// 下一个未终结检查点的触发时刻；nil 表示今日已无后续安排。
    public let nextFireAt: Date?
    /// 距离下次触发的剩余秒数（向上取整）；nil 表示今日已无后续安排。
    public let secondsRemaining: Int?

    public var isFinishedToday: Bool { secondsRemaining == nil }

    public init(taskID: TaskID,
                displayName: String,
                nextFireAt: Date?,
                secondsRemaining: Int?) {
        self.taskID = taskID
        self.displayName = displayName
        self.nextFireAt = nextFireAt
        self.secondsRemaining = secondsRemaining
    }
}

// MARK: - 倒计时计算（纯函数）

/// 从当日真实检查点推导每个启用提醒事项的实时倒计时。
///
/// 设计要点：
/// - 数据源为 `stateStore.checkpoints`，与提醒引擎完全同源，设置变更、饮水记录、
///   检查点状态变化后重建检查点即自动同步，不引入第二套调度逻辑；
/// - 只统计「有检查点」的任务（即当前启用的任务），禁用任务不会出现；
/// - 忽略已终结（completed / skipped / missed）与已过期的检查点；
/// - 剩余秒数向上取整，保证显示与实际触发一致，不会提前归零。
public enum ReminderCountdownService {

    /// 计算各提醒事项的下次倒计时。
    /// - Parameters:
    ///   - now: 当前时刻
    ///   - checkpoints: 当日全部检查点（来自 `ReminderStateStore`）
    ///   - terminalIDs: 已终结检查点 ID 集合
    ///   - taskOrder: 任务展示顺序
    ///   - displayNames: 任务展示名称映射
    public static func countdowns(now: Date,
                                  checkpoints: [Checkpoint],
                                  terminalIDs: Set<String>,
                                  taskOrder: [TaskID],
                                  displayNames: [TaskID: String]) -> [ReminderCountdown] {
        var byTask: [TaskID: [Checkpoint]] = [:]
        for cp in checkpoints {
            byTask[cp.taskID, default: []].append(cp)
        }

        var result: [ReminderCountdown] = []
        for taskID in taskOrder {
            guard let list = byTask[taskID], !list.isEmpty else { continue }
            let next = list
                .filter { $0.at > now && !terminalIDs.contains($0.id) }
                .min { $0.at < $1.at }
            let seconds = next.map { max(0, Int(ceil($0.at.timeIntervalSince(now)))) }
            result.append(ReminderCountdown(
                taskID: taskID,
                displayName: displayNames[taskID] ?? taskID,
                nextFireAt: next?.at,
                secondsRemaining: seconds
            ))
        }
        return result
    }

    /// 从检查点状态表提取已终结的 ID 集合。
    public static func terminalIDs(from states: [String: ReminderState]) -> Set<String> {
        Set(states.compactMap { $0.value.isTerminal ? $0.key : nil })
    }

    /// 把剩余秒数格式化为 `MM:SS` / `H:MM:SS`（实时刷新时位数稳定，不跳动）。
    public static func format(seconds: Int) -> String {
        let s = max(0, seconds)
        let hours = s / 3600
        let minutes = (s % 3600) / 60
        let secs = s % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }
}
