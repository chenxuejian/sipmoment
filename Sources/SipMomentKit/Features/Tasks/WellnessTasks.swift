import Foundation

// MARK: - 内置任务（A 级：饮水 / 护眼 / 起身；默认开启全屏强弹窗）

/// 单条提醒是否按「全屏强弹窗」生效：总开关开启且该任务自身的 `strongPopup` 开关开启。
private func strongPopupEnabled(for taskID: TaskID, settings: AppSettings) -> Bool {
    settings.reminder.isStrongPopupEnabled(for: taskID)
}

/// P0：饮水任务。
public final class WaterTask: WellnessTask {

    public init() {}

    public let id: TaskID = TaskIDs.water
    public let displayName: String = "饮水"

    public func checkpoints(for day: LocalDate,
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

    public func policy(for checkpoint: Checkpoint, context: TaskContext) -> CheckpointPolicy {
        var policy = CheckpointPolicy.water
        policy.strongPopup = strongPopupEnabled(for: id, settings: context.settings)
        policy.fullScreenCopy = policy.strongPopup ? fullScreenCopy(for: checkpoint, context: context) : nil
        return policy
    }

    public func copy(for checkpoint: Checkpoint, context: TaskContext) -> NotificationCopy {
        WaterCopy.make(
            kind: checkpoint.kind,
            expectedMl: context.expectedMl,
            drankMl: context.drankMl,
            shortfallMl: context.shortfallMl,
            goalMl: context.settings.goal.dailyGoalMl,
            isSnoozeResume: context.isSnoozeResume
        )
    }

    public func fullScreenCopy(for checkpoint: Checkpoint, context: TaskContext) -> FullScreenCopy? {
        let goal = context.settings.goal.dailyGoalMl
        return FullScreenCopy(
            headline: "喝口水，休息 10 秒",
            detail: WaterCopy.statusLine(drankMl: context.drankMl,
                                         expectedMl: context.expectedMl,
                                         goalMl: goal),
            // 三档模式下不显示单一确认按钮；此文案仅作回退兜底，使用第一档统一标题（+30 ml）
            confirmButtonTitle: ReminderConstants.quickAddTitle(ReminderConstants.quickAddAmounts[0]),
            shouldLogWater: true,
            countdownSeconds: Int(ReminderConstants.strictUnlockDelaySeconds)
        )
    }

    public func snapshot(context: TaskContext) -> TaskSnapshot? {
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

/// P1-06：护眼任务（v2 起默认开启，A 级强弹窗）。
public final class EyeRestTask: WellnessTask {

    public init() {}

    public let id: TaskID = TaskIDs.eyeRest
    public let displayName: String = "护眼"

    public func checkpoints(for day: LocalDate,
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

    public func policy(for checkpoint: Checkpoint, context: TaskContext) -> CheckpointPolicy {
        var policy = CheckpointPolicy.eyeRest
        policy.strongPopup = strongPopupEnabled(for: id, settings: context.settings)
        policy.fullScreenCopy = policy.strongPopup ? fullScreenCopy(for: checkpoint, context: context) : nil
        return policy
    }

    public func copy(for checkpoint: Checkpoint, context: TaskContext) -> NotificationCopy {
        let seconds = context.settings.reminder.eyeRestDurationSeconds
        return NotificationCopy(
            title: "看看远处",
            body: "已连续用眼一段时间，看看 6 米外 \(seconds) 秒，让眼睛放松一下。"
        )
    }

    public func fullScreenCopy(for checkpoint: Checkpoint, context: TaskContext) -> FullScreenCopy? {
        let seconds = context.settings.reminder.eyeRestDurationSeconds
        return FullScreenCopy(
            headline: "看看远处，放松眼睛",
            detail: "看看 6 米外 \(seconds) 秒，让眼睛休息一下。",
            confirmButtonTitle: "已完成，继续工作",
            shouldLogWater: false,
            countdownSeconds: Int(ReminderConstants.strictUnlockDelaySeconds)
        )
    }

    public func snapshot(context: TaskContext) -> TaskSnapshot? {
        nil
    }
}

/// P1-06：起身任务（v2 起默认开启，A 级强弹窗）。
public final class StandUpTask: WellnessTask {

    public init() {}

    public let id: TaskID = TaskIDs.standUp
    public let displayName: String = "起身"

    public func checkpoints(for day: LocalDate,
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

    public func policy(for checkpoint: Checkpoint, context: TaskContext) -> CheckpointPolicy {
        var policy = CheckpointPolicy.standUp
        policy.strongPopup = strongPopupEnabled(for: id, settings: context.settings)
        policy.fullScreenCopy = policy.strongPopup ? fullScreenCopy(for: checkpoint, context: context) : nil
        return policy
    }

    public func copy(for checkpoint: Checkpoint, context: TaskContext) -> NotificationCopy {
        let seconds = context.settings.reminder.standUpDurationSeconds
        return NotificationCopy(
            title: "起来走两步",
            body: "坐得有点久了，起身活动 \(seconds) 秒。"
        )
    }

    public func fullScreenCopy(for checkpoint: Checkpoint, context: TaskContext) -> FullScreenCopy? {
        let seconds = context.settings.reminder.standUpDurationSeconds
        return FullScreenCopy(
            headline: "起来活动一下",
            detail: "起身走动 \(seconds) 秒，舒展颈肩。",
            confirmButtonTitle: "已完成，继续工作",
            shouldLogWater: false,
            countdownSeconds: Int(ReminderConstants.strictUnlockDelaySeconds)
        )
    }

    public func snapshot(context: TaskContext) -> TaskSnapshot? {
        nil
    }
}

// MARK: - B/C 级可配置健康提醒（默认关闭，独立开关）

public struct WellnessTaskSpec: Sendable {
    public let id: TaskID
    public let displayName: String
    public let title: String
    public let body: String
    public let mergePriority: Int

    public init(id: TaskID, displayName: String, title: String, body: String, mergePriority: Int) {
        self.id = id
        self.displayName = displayName
        self.title = title
        self.body = body
        self.mergePriority = mergePriority
    }
}

/// B/C 级任务通用实现：读取 `settings.reminder.taskConfigs[id]` 的开关、间隔与「全屏强弹窗」开关。
/// 默认不开启全屏强弹窗（使用系统通知 / 悬浮卡 / 角标等默认提醒方式），
/// 单条提醒可在设置中独立开启「全屏强弹窗」；新增提醒类型只需继承并覆盖 `spec`。
public class ConfigurableWellnessTask: WellnessTask {

    public init() {}

    public var spec: WellnessTaskSpec {
        preconditionFailure("ConfigurableWellnessTask subclass must override spec")
    }

    public var id: TaskID { spec.id }
    public var displayName: String { spec.displayName }

    public func checkpoints(for day: LocalDate,
                     schedule: WorkSchedule,
                     settings: AppSettings,
                     calendar: Calendar) -> [Checkpoint] {
        guard let config = settings.reminder.taskConfigs[spec.id], config.enabled else { return [] }
        return CheckpointGenerator.checkpoints(
            for: day,
            schedule: schedule,
            interval: max(5, config.intervalMinutes),
            taskID: spec.id,
            calendar: calendar
        )
    }

    public func policy(for checkpoint: Checkpoint, context: TaskContext) -> CheckpointPolicy {
        let strong = strongPopupEnabled(for: spec.id, settings: context.settings)
        return CheckpointPolicy(allowsEscalation: false,
                                mergePriority: spec.mergePriority,
                                mergeWindowSeconds: 90,
                                requiresShortfallGate: false,
                                maxPerDay: nil,
                                strongPopup: strong,
                                fullScreenCopy: strong ? fullScreenCopy(for: checkpoint, context: context) : nil)
    }

    public func copy(for checkpoint: Checkpoint, context: TaskContext) -> NotificationCopy {
        NotificationCopy(title: spec.title, body: spec.body)
    }

    /// 单条提醒开启「全屏强弹窗」后使用该任务自身的标题与说明；确认仅标记完成，不记录饮水量。
    public func fullScreenCopy(for checkpoint: Checkpoint, context: TaskContext) -> FullScreenCopy? {
        FullScreenCopy(headline: spec.title,
                       detail: spec.body,
                       confirmButtonTitle: "已完成，继续工作",
                       shouldLogWater: false,
                       countdownSeconds: Int(ReminderConstants.strictUnlockDelaySeconds))
    }

    public func snapshot(context: TaskContext) -> TaskSnapshot? {
        nil
    }
}

/// B 级：拉伸与微运动
public final class StretchTask: ConfigurableWellnessTask {
    public override var spec: WellnessTaskSpec {
        WellnessTaskSpec(id: TaskIDs.stretch,
                         displayName: "拉伸与微运动",
                         title: "拉伸一下",
                         body: "起来做 1 分钟肩颈与腰背拉伸，缓解肌肉紧张。",
                         mergePriority: 50)
    }
}

/// B 级：颈肩姿势 / 人体工学
public final class PostureTask: ConfigurableWellnessTask {
    public override var spec: WellnessTaskSpec {
        WellnessTaskSpec(id: TaskIDs.posture,
                         displayName: "颈肩姿势",
                         title: "调整一下坐姿",
                         body: "收下巴、沉肩、背部挺直，让屏幕顶部与视线平齐。",
                         mergePriority: 45)
    }
}

/// B 级：呼吸放松 / 减压
public final class BreathingTask: ConfigurableWellnessTask {
    public override var spec: WellnessTaskSpec {
        WellnessTaskSpec(id: TaskIDs.breathing,
                         displayName: "呼吸放松",
                         title: "做几次深呼吸",
                         body: "吸气 4 秒、屏息 4 秒、呼气 6 秒，重复 3 轮，给大脑补点氧。",
                         mergePriority: 35)
    }
}

/// B 级：通用微休息 / 长休息
public final class MicroBreakTask: ConfigurableWellnessTask {
    public override var spec: WellnessTaskSpec {
        WellnessTaskSpec(id: TaskIDs.microBreak,
                         displayName: "微休息",
                         title: "离开屏幕一会儿",
                         body: "起身倒杯水或看看窗外，让注意力重启 2 分钟。",
                         mergePriority: 30)
    }
}

/// C 级：专注与番茄钟
public final class PomodoroTask: ConfigurableWellnessTask {
    public override var spec: WellnessTaskSpec {
        WellnessTaskSpec(id: TaskIDs.pomodoro,
                         displayName: "专注与番茄钟",
                         title: "专注时段结束",
                         body: "完成一个专注周期，休息 5 分钟再开始下一轮。",
                         mergePriority: 20)
    }
}

/// C 级：下班 / 作息 / 睡前护眼
public final class BedtimeTask: ConfigurableWellnessTask {
    public override var spec: WellnessTaskSpec {
        WellnessTaskSpec(id: TaskIDs.bedtime,
                         displayName: "作息与睡前护眼",
                         title: "准备收尾",
                         body: "距离休息还有一段时间，记得调暗屏幕、减少蓝光。",
                         mergePriority: 15)
    }
}

/// C 级：屏幕使用时间 / 数字健康
public final class ScreenTimeTask: ConfigurableWellnessTask {
    public override var spec: WellnessTaskSpec {
        WellnessTaskSpec(id: TaskIDs.screenTime,
                         displayName: "屏幕使用时间",
                         title: "留意屏幕时间",
                         body: "已经连续使用屏幕较久，适当远眺并眨眼放松。",
                         mergePriority: 10)
    }
}

/// C 级：户外与自然光照
public final class SunlightTask: ConfigurableWellnessTask {
    public override var spec: WellnessTaskSpec {
        WellnessTaskSpec(id: TaskIDs.sunlight,
                         displayName: "户外与光照",
                         title: "去晒晒太阳",
                         body: "如果方便，到户外走一走，接触自然光有助于调节生物钟。",
                         mergePriority: 5)
    }
}

/// B 级：提肛运动 / 盆底肌训练（久坐时可悄悄完成，默认关闭）。
public final class PelvicFloorTask: ConfigurableWellnessTask {
    public override var spec: WellnessTaskSpec {
        WellnessTaskSpec(id: TaskIDs.pelvicFloor,
                         displayName: "提肛运动",
                         title: "做一组提肛运动",
                         body: "收紧盆底肌 3 秒、放松 3 秒，重复 10 次；坐姿即可完成，缓解久坐不适。",
                         mergePriority: 38)
    }
}
