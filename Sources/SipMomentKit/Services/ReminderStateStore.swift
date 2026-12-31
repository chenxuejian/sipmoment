import Foundation

/// 当日所有检查点的状态：内存 + 事件重放重建（B14 / T42）。
/// **缺口数字不入状态**（C8）—— 只存状态与时间戳。
@MainActor
public final class ReminderStateStore {

    public private(set) var states: [String: ReminderState] = [:]
    public private(set) var checkpoints: [Checkpoint] = []
    public private(set) var currentDay: LocalDate

    public init(day: LocalDate) {
        self.currentDay = day
    }

    // MARK: 读写

    public func replaceStates(_ newStates: [String: ReminderState]) {
        states = newStates
    }

    public func replaceCheckpoints(_ newCheckpoints: [Checkpoint]) {
        checkpoints = newCheckpoints
    }

    public func setDay(_ day: LocalDate) {
        currentDay = day
    }

    public func state(of checkpointID: String) -> ReminderState {
        states[checkpointID] ?? .planned
    }

    public func checkpoints(for taskID: TaskID) -> [Checkpoint] {
        checkpoints.filter { $0.taskID == taskID }.sorted { $0.at < $1.at }
    }

    /// 下一个尚未终结的检查点。
    public func nextCheckpoint(after now: Date, taskID: TaskID? = nil) -> Checkpoint? {
        checkpoints
            .filter { cp in
                guard cp.at > now else { return false }
                if let taskID = taskID, cp.taskID != taskID { return false }
                return !state(of: cp.id).isTerminal
            }
            .min { $0.at < $1.at }
    }

    /// 当前正在「占用注意力」的检查点（notified / escalated / snoozed），最近的优先。
    public func activeCheckpoint() -> Checkpoint? {
        let active = states.filter { $0.value.isActive }.map { $0.key }
        return checkpoints.filter { active.contains($0.id) }.sorted { $0.at > $1.at }.first
    }

    // MARK: 统计

    public func stats(for taskID: TaskID? = nil) -> CheckpointStats {
        var stats = CheckpointStats()
        for cp in checkpoints {
            if let taskID = taskID, cp.taskID != taskID { continue }
            stats.total += 1
            switch state(of: cp.id) {
            case .completed: stats.completed += 1
            case .skipped: stats.skipped += 1
            case .missed: stats.missed += 1
            default: break
            }
        }
        return stats
    }

    // MARK: 事件重放

    /// 由 `reminder_events` 重放重建当日状态。
    ///
    /// - `snoozed.until` 从 `reason` 列里的 ISO8601 读回（写入时写的就是它），
    ///   读不到则回退到 `occurredAt + settings.snoozeMinutes`。
    public static func rebuild(from events: [EventRecord], settings: AppSettings) -> [String: ReminderState] {
        var out: [String: ReminderState] = [:]
        let ordered = events.sorted {
            if $0.occurredAtUTC != $1.occurredAtUTC { return $0.occurredAtUTC < $1.occurredAtUTC }
            return $0.id < $1.id
        }

        for event in ordered {
            guard let checkpointID = event.checkpointID else { continue }
            switch event.kind {
            case "planned":
                out[checkpointID] = .planned
            case "preNotice":
                out[checkpointID] = .preNotice
            case "notified":
                out[checkpointID] = .notified(
                    deliveryID: event.id,
                    notifiedAt: event.occurredAtUTC,
                    snoozeCount: event.snoozeCount ?? 0
                )
            case "escalated":
                out[checkpointID] = .escalated(
                    windowID: "win-\(event.id)",
                    shownAt: event.occurredAtUTC,
                    unlockableAt: event.occurredAtUTC.addingTimeInterval(ReminderConstants.strictUnlockDelaySeconds)
                )
            case "snoozed":
                let until = event.reason.flatMap { ISODate.date(from: $0) }
                    ?? event.occurredAtUTC.addingTimeInterval(TimeInterval(settings.reminder.snoozeMinutes * 60))
                out[checkpointID] = .snoozed(
                    until: until,
                    count: event.snoozeCount ?? 0,
                    originCheckpointID: checkpointID
                )
            case "completed":
                out[checkpointID] = .completed(
                    entryID: event.reason ?? "",
                    amountMl: event.drankMl ?? 0
                )
            case "skipped":
                out[checkpointID] = .skipped(
                    reason: SkipReason(rawValue: event.reason ?? "") ?? .userAction
                )
            case "missed":
                out[checkpointID] = .missed(
                    reason: MissReason(rawValue: event.reason ?? "") ?? .responseWindow
                )
            default:
                break
            }
        }
        return out
    }

    /// 由事件记录推算某日的检查点统计（历史页用）。
    public static func stats(fromEvents events: [EventRecord]) -> CheckpointStats {
        var lastKind: [String: String] = [:]
        var strictTriggered = 0
        for event in events.sorted(by: { $0.occurredAtUTC < $1.occurredAtUTC }) {
            // 开发预览（reason = devPreview）的强弹窗不计入当日强弹窗次数
            if event.kind == "escalated", !DevPreview.isDevPreviewEscalation(reason: event.reason) {
                strictTriggered += 1
            }
            guard let checkpointID = event.checkpointID else { continue }
            switch event.kind {
            case "completed", "skipped", "missed":
                lastKind[checkpointID] = event.kind
            default:
                break
            }
        }
        var stats = CheckpointStats()
        stats.total = lastKind.count
        stats.completed = lastKind.values.filter { $0 == "completed" }.count
        stats.skipped = lastKind.values.filter { $0 == "skipped" }.count
        stats.missed = lastKind.values.filter { $0 == "missed" }.count
        stats.strictTriggered = strictTriggered
        return stats
    }
}
