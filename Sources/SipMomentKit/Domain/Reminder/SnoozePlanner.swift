import Foundation

public struct SnoozePlan: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// 重排到新时刻（count 已 +1）
        case reschedule(at: Date, count: Int)
        /// 晚于/等于下一检查点 → 合并，不再单独排期
        case mergeIntoNext(Checkpoint)
        /// 次数用尽 → Missed(.snoozeLimit)
        case exhausted
        /// 落在下班后 → Missed(.pastWorkHours)
        case pastWorkHours
    }

    public let outcome: Outcome

    public init(outcome: Outcome) {
        self.outcome = outcome
    }
}

/// 稍后重排规则（PRD 7.4(5)）。不读时钟，`now` 由参数传入。
///
/// 三条不变式：
/// 1. 不累加缺口 —— 只存 until 与 count，到点重新 expected(now) − drank(now)；
/// 2. 次数上限（默认 2，可配 0–5），用尽即 Missed；
/// 3. 晚于下一检查点则合并 —— 不额外制造一次打扰。
public enum SnoozePlanner {

    public static func planSnooze(checkpoint cp: Checkpoint,
                           now: Date,
                           minutes: Int,
                           count: Int,
                           limit: Int,
                           schedule: WorkSchedule,
                           checkpoints: [Checkpoint],
                           calendar: Calendar) -> SnoozePlan {

        guard count < limit else {
            return SnoozePlan(outcome: .exhausted)
        }

        let target = now.addingTimeInterval(TimeInterval(max(0, minutes) * 60))

        // 下班后不再提醒
        let endOfDay = calendar.date(on: cp.localDate, minuteOfDay: schedule.endMinute)
        guard target < endOfDay else {
            return SnoozePlan(outcome: .pastWorkHours)
        }

        // 晚于/等于下一检查点 → 合并到下一检查点
        if let next = checkpoints
            .filter({ $0.taskID == cp.taskID && $0.at > cp.at && $0.at > now })
            .min(by: { $0.at < $1.at }),
           target >= next.at {
            return SnoozePlan(outcome: .mergeIntoNext(next))
        }

        return SnoozePlan(outcome: .reschedule(at: target, count: count + 1))
    }
}
