import Foundation

// MARK: - 分组设置

public enum ReminderStyle: String, Codable, Sendable, CaseIterable {
    case gentle
    case strict

    public var displayName: String {
        switch self {
        case .gentle: return "温和"
        case .strict: return "严格"
        }
    }
}

public struct GoalSettings: Codable, Equatable, Sendable {
    public var dailyGoalMl: Int = 2000
    public var cupCapacityMl: Int = 1000
    public var markMl: Int = 850
    public var quickAddMl: [Int] = [50, 100, 250, 500]

    public init() {}

    public init(dailyGoalMl: Int, cupCapacityMl: Int, markMl: Int, quickAddMl: [Int]) {
        self.dailyGoalMl = dailyGoalMl
        self.cupCapacityMl = cupCapacityMl
        self.markMl = markMl
        self.quickAddMl = quickAddMl
    }
}

public struct ReminderSettings: Codable, Equatable, Sendable {
    public var style: ReminderStyle = .gentle
    public var snoozeMinutes: Int = 15
    public var snoozeLimit: Int = 2
    public var mergeEnabled: Bool = true
    public var soundEnabled: Bool = true
    /// 系统提示音名（NSSound）：Glass / Bottle / Ping / none
    public var soundName: String = "Glass"
    public var floatingCardEnabled: Bool = false
    /// P0 默认关闭（可选态）
    public var preNoticeEnabled: Bool = false
    /// [架构决策 D4] 先温和通知 60 秒，无响应再升级
    public var escalationDelaySeconds: Int = 60
    /// P1-01：每日严格模式触发上限
    public var strictDailyCap: Int = 8
    /// 连续长按跳过 2 次后自动降级到期时刻
    public var strictModeDegradedUntil: Date? = nil
    /// P1-06 护眼模块（默认关闭）
    public var eyeRestEnabled: Bool = false
    public var eyeRestIntervalMinutes: Int = 20
    public var eyeRestDurationSeconds: Int = 20
    /// P1-06 起身模块（默认关闭）
    public var standUpEnabled: Bool = false
    public var standUpIntervalMinutes: Int = 60
    public var standUpDurationSeconds: Int = 60
    /// 悬浮卡关闭后静默小时数（P1-03）
    public var floatingCardSuppressHours: Int = 24

    public init() {}
}

public struct QuietSettings: Codable, Equatable, Sendable {
    public var idleThresholdMinutes: Int = 15
    public var meetingWhitelist: [String] = QuietSettings.fallbackWhitelist

    /// 资源文件读不到时的兜底常量（与 Resources/meeting_whitelist.json 一致）。
    /// 诚实说明：这些 Bundle ID 未经目标机实测，用户可在设置页用「从当前前台应用添加」校正。
    public static let fallbackWhitelist: [String] = [
        "us.zoom.xos",
        "com.microsoft.teams2",
        "com.microsoft.teams",
        "com.tencent.tencentmeeting",
        "com.bytedance.lark"
    ]

    public init() {}

    public init(idleThresholdMinutes: Int, meetingWhitelist: [String]) {
        self.idleThresholdMinutes = idleThresholdMinutes
        self.meetingWhitelist = meetingWhitelist
    }
}

public struct GeneralSettings: Codable, Equatable, Sendable {
    public var showDockIcon: Bool = false
    /// 仅缓存显示值，真实状态永远以 `SMAppService.mainApp.status` 为准（P0-10）
    public var launchAtLogin: Bool = false
    public var onboardingCompleted: Bool = false
    /// 0 = 永久（默认）；可选 365 / 730
    public var retentionDays: Int = 0

    public init() {}
}

public struct PauseSettings: Codable, Equatable, Sendable {
    public var pauseUntil: Date? = nil
    public var lastScope: PauseScope? = nil

    public init() {}
}

public enum PauseScope: String, Codable, Sendable, CaseIterable {
    case oneHour
    case today

    public var displayName: String {
        switch self {
        case .oneHour: return "暂停 1 小时"
        case .today: return "暂停今天"
        }
    }

    /// 暂停到什么时候。`.today` 若已过下班则暂停到次日零点。
    public func pauseUntil(now: Date, schedule: WorkSchedule, calendar: Calendar) -> Date {
        switch self {
        case .oneHour:
            return now.addingTimeInterval(3600)
        case .today:
            let day = LocalDate(date: now, calendar: calendar)
            let endOfWork = calendar.date(on: day, minuteOfDay: schedule.endMinute)
            if endOfWork > now { return endOfWork }
            return day.nextDay(in: calendar).startOfDay(in: calendar)
        }
    }
}

// MARK: - 聚合设置

/// 全量设置。分组持久化到 `settings` 表（每组一行 JSON）。
/// 注：架构文档称其为 `Settings`，此处改名 `AppSettings` 以避免与 SwiftUI 的 `Settings` 场景同名。
public struct AppSettings: Codable, Equatable, Sendable {
    public var schedule: WorkSchedule = .default
    public var goal: GoalSettings = GoalSettings()
    public var reminder: ReminderSettings = ReminderSettings()
    public var quiet: QuietSettings = QuietSettings()
    public var general: GeneralSettings = GeneralSettings()
    public var pause: PauseSettings = PauseSettings()

    public init() {}

    public static let `default` = AppSettings()

    /// 严格模式单一开关（PRD C4：强制行为必须由它门控）。
    public var strictMode: Bool {
        get { reminder.style == .strict }
        set { reminder.style = newValue ? .strict : .gentle }
    }

    /// 当前是否处于暂停。
    public func isPaused(at now: Date) -> Bool {
        guard let until = pause.pauseUntil else { return false }
        return until > now
    }

    /// 严格模式当前是否已被降级（连续跳过 2 次）。
    public func isStrictDegraded(at now: Date) -> Bool {
        guard let until = reminder.strictModeDegradedUntil else { return false }
        return until > now
    }
}

// MARK: - 设置校验（P0-11）

public enum SettingsField: String, Hashable, Sendable, CaseIterable {
    case scheduleStart
    case scheduleLunchStart
    case scheduleAfternoonStart
    case scheduleEnd
    case interval
    case dailyGoalMl
    case cupCapacityMl
    case markMl
    case quickAdd
    case snoozeMinutes
    case snoozeLimit
    case idleThresholdMinutes
    case escalationDelaySeconds
    case strictDailyCap
    case eyeRestInterval
    case standUpInterval

    public var displayName: String {
        switch self {
        case .scheduleStart: return "上午开始"
        case .scheduleLunchStart: return "午休开始"
        case .scheduleAfternoonStart: return "下午开始"
        case .scheduleEnd: return "下班"
        case .interval: return "饮水间隔"
        case .dailyGoalMl: return "每日目标"
        case .cupCapacityMl: return "杯容量"
        case .markMl: return "刻度"
        case .quickAdd: return "快捷按钮数值"
        case .snoozeMinutes: return "稍后间隔"
        case .snoozeLimit: return "稍后次数上限"
        case .idleThresholdMinutes: return "空闲阈值"
        case .escalationDelaySeconds: return "升级延迟"
        case .strictDailyCap: return "严格模式日上限"
        case .eyeRestInterval: return "护眼间隔"
        case .standUpInterval: return "起身间隔"
        }
    }
}

/// 纯函数校验（可单测）。写入前必须过这里。
public enum SettingsValidator {

    public static func validate(_ settings: AppSettings) -> [SettingsField: String] {
        var errors: [SettingsField: String] = [:]

        // 工作时段
        let schedule = settings.schedule.validate()
        for (field, message) in schedule.errors {
            switch field {
            case .start: errors[.scheduleStart] = message
            case .lunchStart: errors[.scheduleLunchStart] = message
            case .afternoonStart: errors[.scheduleAfternoonStart] = message
            case .end: errors[.scheduleEnd] = message
            case .interval: errors[.interval] = message
            }
        }

        // 目标 / 杯子
        let goal = settings.goal
        if !(250...10000).contains(goal.dailyGoalMl) {
            errors[.dailyGoalMl] = "每日目标必须在 250–10000 ml 之间"
        }
        if !(100...5000).contains(goal.cupCapacityMl) {
            errors[.cupCapacityMl] = "杯容量必须在 100–5000 ml 之间"
        }
        if !(goal.markMl > 50 && goal.markMl < goal.cupCapacityMl) {
            errors[.markMl] = "刻度必须大于 50 且小于杯容量"
        }
        if goal.quickAddMl.isEmpty || goal.quickAddMl.count > 8 {
            errors[.quickAdd] = "快捷按钮数值需为 1–8 个"
        } else if goal.quickAddMl.contains(where: { !(1...2000).contains($0) }) {
            errors[.quickAdd] = "快捷按钮数值必须在 1–2000 ml 之间"
        }

        // 提醒
        let reminder = settings.reminder
        if !(5...120).contains(reminder.snoozeMinutes) {
            errors[.snoozeMinutes] = "稍后间隔必须在 5–120 分钟之间"
        }
        if !(0...5).contains(reminder.snoozeLimit) {
            errors[.snoozeLimit] = "稍后次数上限必须在 0–5 之间"
        }
        if !(0...300).contains(reminder.escalationDelaySeconds) {
            errors[.escalationDelaySeconds] = "升级延迟必须在 0–300 秒之间"
        }
        if !(1...20).contains(reminder.strictDailyCap) {
            errors[.strictDailyCap] = "严格模式日上限必须在 1–20 之间"
        }
        if !(5...180).contains(reminder.eyeRestIntervalMinutes) {
            errors[.eyeRestInterval] = "护眼间隔必须在 5–180 分钟之间"
        }
        if !(5...180).contains(reminder.standUpIntervalMinutes) {
            errors[.standUpInterval] = "起身间隔必须在 5–180 分钟之间"
        }

        // 静默
        if !(5...60).contains(settings.quiet.idleThresholdMinutes) {
            errors[.idleThresholdMinutes] = "空闲阈值必须在 5–60 分钟之间"
        }

        return errors
    }
}
