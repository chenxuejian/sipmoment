import Foundation

// MARK: - 内置任务（P0 饮水 + P1 护眼 / 起身）

/// P0：饮水任务。
final class WaterTask: WellnessTask {

    let id: TaskID = TaskIDs.water
    let displayName: String = "饮水"

    func checkpoints(for day: LocalDate,
                     schedule: WorkSchedule,
                     settings: AppSettings,
                     calendar: Calendar) -> [Checkpoint] {
        CheckpointGenerator.checkpoints(
            for: day,
            schedule: schedule,
            interval: schedule.intervalMinutes,
            taskID: id,
            calendar: calendar
        )
    }

    func policy(for checkpoint: Checkpoint, context: TaskContext) -> CheckpointPolicy {
        .water
    }

    func copy(for checkpoint: Checkpoint, context: TaskContext) -> NotificationCopy {
        WaterCopy.make(
            kind: checkpoint.kind,
            expectedMl: context.expectedMl,
            drankMl: context.drankMl,
            shortfallMl: context.shortfallMl,
            goalMl: context.settings.goal.dailyGoalMl,
            isSnoozeResume: context.isSnoozeResume
        )
    }

    func snapshot(context: TaskContext) -> TaskSnapshot? {
        let goal = context.settings.goal.dailyGoalMl
        let percent = goal > 0 ? Int((Double(context.drankMl) / Double(goal) * 100).rounded()) : 0
        return TaskSnapshot(
            taskID: id,
            headline: "已喝 \(context.drankMl) / \(goal) ml",
            detail: "\(percent)%",
            done: context.drankMl,
            total: goal
        )
    }
}

/// P1-06：护眼任务（默认关闭）。验证「新增任务不修改 Coordinator / Engine / reducer」。
final class EyeRestTask: WellnessTask {

    let id: TaskID = TaskIDs.eyeRest
    let displayName: String = "护眼"

    func checkpoints(for day: LocalDate,
                     schedule: WorkSchedule,
                     settings: AppSettings,
                     calendar: Calendar) -> [Checkpoint] {
        guard settings.reminder.eyeRestEnabled else { return [] }
        return CheckpointGenerator.checkpoints(
            for: day,
            schedule: schedule,
            interval: settings.reminder.eyeRestIntervalMinutes,
            taskID: id,
            calendar: calendar
        )
    }

    func policy(for checkpoint: Checkpoint, context: TaskContext) -> CheckpointPolicy {
        .eyeRest
    }

    func copy(for checkpoint: Checkpoint, context: TaskContext) -> NotificationCopy {
        let seconds = context.settings.reminder.eyeRestDurationSeconds
        return NotificationCopy(
            title: "看看远处",
            body: "已连续用眼一段时间，看看 6 米外 \(seconds) 秒，让眼睛放松一下。"
        )
    }

    func snapshot(context: TaskContext) -> TaskSnapshot? {
        nil
    }
}

/// P1-06：起身任务（默认关闭）。
final class StandUpTask: WellnessTask {

    let id: TaskID = TaskIDs.standUp
    let displayName: String = "起身"

    func checkpoints(for day: LocalDate,
                     schedule: WorkSchedule,
                     settings: AppSettings,
                     calendar: Calendar) -> [Checkpoint] {
        guard settings.reminder.standUpEnabled else { return [] }
        return CheckpointGenerator.checkpoints(
            for: day,
            schedule: schedule,
            interval: settings.reminder.standUpIntervalMinutes,
            taskID: id,
            calendar: calendar
        )
    }

    func policy(for checkpoint: Checkpoint, context: TaskContext) -> CheckpointPolicy {
        .standUp
    }

    func copy(for checkpoint: Checkpoint, context: TaskContext) -> NotificationCopy {
        let seconds = context.settings.reminder.standUpDurationSeconds
        return NotificationCopy(
            title: "起来走两步",
            body: "坐得有点久了，起身活动 \(seconds) 秒。"
        )
    }

    func snapshot(context: TaskContext) -> TaskSnapshot? {
        nil
    }
}
