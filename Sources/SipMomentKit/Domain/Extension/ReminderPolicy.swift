import Foundation

public enum PolicyDecision: Equatable, Sendable {
    case proceed
    case suppress(MissReason)
}

/// 策略评估上下文。
public struct ReminderContext {
    public let now: Date
    public let schedule: WorkSchedule
    public let settings: AppSettings
    public let calendar: Calendar
    public let drankMl: Int
    public let quietContext: QuietContext
    public let strictEscalationsToday: Int
    public let isSnoozeResume: Bool

    public init(now: Date,
                schedule: WorkSchedule,
                settings: AppSettings,
                calendar: Calendar,
                drankMl: Int,
                quietContext: QuietContext,
                strictEscalationsToday: Int,
                isSnoozeResume: Bool) {
        self.now = now
        self.schedule = schedule
        self.settings = settings
        self.calendar = calendar
        self.drankMl = drankMl
        self.quietContext = quietContext
        self.strictEscalationsToday = strictEscalationsToday
        self.isSnoozeResume = isSnoozeResume
    }
}

/// 扩展点 4：策略管道阶段。
public protocol ReminderPolicy: AnyObject {
    func evaluate(_ checkpoint: Checkpoint, context: ReminderContext) -> PolicyDecision
}

/// 有序策略管道：顺序即优先级，第一个非 `.proceed` 的结果生效。
///
/// 说明：运行期真正的判定路径在 `ReminderStateMachine.reduce`（它直接调用
/// `QuietPolicy` 与 `ShortfallGate`，避免两处逻辑漂移）。本管道用于诊断页展示
/// 「现在会不会提醒」以及未来接入新策略阶段；两个阶段都直接委托给同一份纯函数。
public final class PolicyPipeline: ReminderPolicy {
    public let stages: [ReminderPolicy]

    public init(stages: [ReminderPolicy]) {
        self.stages = stages
    }

    public func evaluate(_ checkpoint: Checkpoint, context: ReminderContext) -> PolicyDecision {
        for stage in stages {
            let decision = stage.evaluate(checkpoint, context: context)
            if decision != .proceed { return decision }
        }
        return .proceed
    }
}

/// 阶段 1：静默链
public final class QuietStage: ReminderPolicy {
    private let policy: QuietPolicy

    public init(rules: [any QuietRule]) {
        self.policy = QuietPolicy(rules: rules)
    }

    public func evaluate(_ checkpoint: Checkpoint, context: ReminderContext) -> PolicyDecision {
        var quiet = context.quietContext
        quiet.taskID = checkpoint.taskID
        quiet.checkpointMinute = checkpoint.minuteOfDay(in: context.calendar)
        if let reason = policy.firstSuppress(quiet) {
            return .suppress(reason)
        }
        return .proceed
    }
}

/// 阶段 2：进度门控
public final class GateStage: ReminderPolicy {
    private let requiresGate: Bool

    public init(requiresGate: Bool = true) {
        self.requiresGate = requiresGate
    }

    public func evaluate(_ checkpoint: Checkpoint, context: ReminderContext) -> PolicyDecision {
        guard requiresGate else { return .proceed }
        let goal = context.settings.goal.dailyGoalMl
        let expected = ExpectedIntakeCalculator.expected(
            at: context.now,
            goalMl: goal,
            schedule: context.schedule,
            calendar: context.calendar
        )
        let shortfall = ExpectedIntakeCalculator.shortfall(expectedMl: expected, drankMl: context.drankMl)
        return ShortfallGate.evaluate(shortfallMl: shortfall, goalMl: goal) == .proceed
            ? .proceed
            : .suppress(.gateSuppressed)
    }
}
