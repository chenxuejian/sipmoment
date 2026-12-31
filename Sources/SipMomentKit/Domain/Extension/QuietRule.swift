import Foundation

public enum QuietVerdict: Equatable, Sendable {
    case allow
    case suppress(MissReason)

    public var isAllowed: Bool {
        if case .allow = self { return true }
        return false
    }
}

/// 静默判定所需的全部输入（纯数据，无副作用）。
public struct QuietContext: Equatable, Sendable {
    public var now: Date
    public var schedule: WorkSchedule
    public var settings: AppSettings
    public var calendar: Calendar
    public var drankMl: Int
    public var pauseUntil: Date?
    public var sleepState: SleepState
    public var frontmostBundleID: String?
    public var idleSeconds: Double
    /// 正在评估的检查点分钟数（午休规则用）
    public var checkpointMinute: Int?
    /// 正在评估的检查点所属任务（达标静默只对饮水生效）
    public var taskID: TaskID
    /// v2：用户是否处于专注会话中（专注规则用）
    public var isFocusSessionActive: Bool

    public init(
        now: Date = Date(timeIntervalSince1970: 0),
        schedule: WorkSchedule = .default,
        settings: AppSettings = .default,
        calendar: Calendar = Calendar(identifier: .gregorian),
        drankMl: Int = 0,
        pauseUntil: Date? = nil,
        sleepState: SleepState = .awake,
        frontmostBundleID: String? = nil,
        idleSeconds: Double = 0,
        checkpointMinute: Int? = nil,
        taskID: TaskID = TaskIDs.water,
        isFocusSessionActive: Bool = false
    ) {
        self.now = now
        self.schedule = schedule
        self.settings = settings
        self.calendar = calendar
        self.drankMl = drankMl
        self.pauseUntil = pauseUntil
        self.sleepState = sleepState
        self.frontmostBundleID = frontmostBundleID
        self.idleSeconds = idleSeconds
        self.checkpointMinute = checkpointMinute
        self.taskID = taskID
        self.isFocusSessionActive = isFocusSessionActive
    }
}

/// 扩展点 3：静默规则。`priority` 数值越小优先级越高（对齐 PRD 7.4(7)）。
public protocol QuietRule {
    var id: String { get }
    var priority: Int { get }
    func evaluate(_ context: QuietContext) -> QuietVerdict
}

/// 有序静默链：先命中先返回。
public struct QuietPolicy {
    public let rules: [any QuietRule]

    public init(rules: [any QuietRule]) {
        self.rules = rules.sorted { $0.priority < $1.priority }
    }

    public func evaluate(_ context: QuietContext) -> QuietVerdict {
        for rule in rules {
            let verdict = rule.evaluate(context)
            if case .suppress = verdict { return verdict }
        }
        return .allow
    }

    /// 返回第一条命中的静默原因；全链通过返回 nil。
    public func firstSuppress(_ context: QuietContext) -> MissReason? {
        if case .suppress(let reason) = evaluate(context) { return reason }
        return nil
    }

    /// 诊断用：每条规则的评估结果。
    public func trace(_ context: QuietContext) -> [(id: String, priority: Int, verdict: QuietVerdict)] {
        rules.map { ($0.id, $0.priority, $0.evaluate(context)) }
    }
}

// MARK: - 内置规则（按 PRD 7.4(7) 的优先级 + v2 一键静默 / 专注抑制）

/// 0. 一键静默（全局）→ 全部静默，直到用户恢复或到期
public struct SilenceAllRule: QuietRule {
    public let id = "silenceAll"
    public let priority = 0
    public init() {}

    public func evaluate(_ context: QuietContext) -> QuietVerdict {
        if let until = context.settings.reminder.silenceAllUntil, until > context.now {
            return .suppress(.manualPause)
        }
        return .allow
    }
}

/// 1. 定时免打扰窗口（v3.0 专注优先）→ 命中 hard 窗口时全部静默（soft 仅屏蔽全屏，不在此链）
public struct ScheduledDNDRule: QuietRule {
    public let id = "scheduledDND"
    public let priority = 1
    public init() {}

    public func evaluate(_ context: QuietContext) -> QuietVerdict {
        let focus = context.settings.reminder.focusPolicy
        guard focus.enabled, !focus.dndWindows.isEmpty else { return .allow }
        for window in focus.dndWindows where window.mode == .hard {
            if window.isActive(at: context.now, calendar: context.calendar) {
                return .suppress(.scheduledDND)
            }
        }
        return .allow
    }
}

/// 2. 用户手动暂停 → 全部静默
public struct ManualPauseRule: QuietRule {
    public let id = "manualPause"
    public let priority = 2
    public init() {}

    public func evaluate(_ context: QuietContext) -> QuietVerdict {
        if let until = context.pauseUntil, until > context.now {
            return .suppress(.manualPause)
        }
        return .allow
    }
}

/// 2. 系统睡眠 / 锁屏 → 不提醒，唤醒后不补发
public struct SleepLockRule: QuietRule {
    public let id = "sleepLock"
    public let priority = 3
    public init() {}

    public func evaluate(_ context: QuietContext) -> QuietVerdict {
        switch context.sleepState {
        case .asleep: return .suppress(.sleep)
        case .locked: return .suppress(.lock)
        case .awake: return .allow
        }
    }
}

/// 3. 会议 / 演示白名单（前台应用 Bundle ID 命中）→ 静默，不顺延、不补发
public struct MeetingWhitelistRule: QuietRule {
    public let id = "meetingWhitelist"
    public let priority = 4
    public init() {}

    public func evaluate(_ context: QuietContext) -> QuietVerdict {
        guard context.settings.reminder.suppressDuringMeetings else { return .allow }
        guard let bundleID = context.frontmostBundleID, !bundleID.isEmpty else { return .allow }
        if context.settings.quiet.meetingWhitelist.contains(bundleID) {
            return .suppress(.meetingWhitelist)
        }
        return .allow
    }
}

/// 4. 空闲（连续无输入 ≥ 阈值）→ 静默，不补发
public struct IdleRule: QuietRule {
    public let id = "idle"
    public let priority = 5
    public init() {}

    public func evaluate(_ context: QuietContext) -> QuietVerdict {
        let thresholdSeconds = Double(max(1, context.settings.quiet.idleThresholdMinutes)) * 60
        if context.idleSeconds >= thresholdSeconds {
            return .suppress(.idle)
        }
        return .allow
    }
}

/// 5. 午休 → 静默（硬静默区间）
public struct LunchRule: QuietRule {
    public let id = "lunch"
    public let priority = 6
    public init() {}

    public func evaluate(_ context: QuietContext) -> QuietVerdict {
        let minute = context.checkpointMinute ?? context.calendar.minuteOfDay(of: context.now)
        if context.schedule.isLunch(minute: minute) {
            return .suppress(.lunch)
        }
        return .allow
    }
}

/// 6. 达标 → 静默（只对饮水生效；护眼/起身没有「达标」概念）
public struct GoalReachedRule: QuietRule {
    public let id = "goalReached"
    public let priority = 7
    public init() {}

    public func evaluate(_ context: QuietContext) -> QuietVerdict {
        guard context.taskID == TaskIDs.water else { return .allow }
        let goal = context.settings.goal.dailyGoalMl
        if goal > 0 && context.drankMl >= goal {
            return .suppress(.goalReached)
        }
        return .allow
    }
}

/// 7. 专注 / 深度工作 → 静默（用户开启专注会话，或前台为专注类应用）
public struct FocusRule: QuietRule {
    public let id = "focus"
    public let priority = 8
    public init() {}

    public func evaluate(_ context: QuietContext) -> QuietVerdict {
        guard context.settings.reminder.suppressDuringFocus else { return .allow }
        if context.isFocusSessionActive {
            return .suppress(.focusSession)
        }
        if let bundleID = context.frontmostBundleID, !bundleID.isEmpty,
           context.settings.quiet.focusAppWhitelist.contains(bundleID) {
            return .suppress(.meetingWhitelist)
        }
        return .allow
    }
}
