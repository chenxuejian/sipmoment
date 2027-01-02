import Foundation

// MARK: - 分组设置

/// 界面外观模式（跟随系统 / 明亮 / 暗黑）。
public enum AppearanceMode: String, Codable, Sendable, CaseIterable {
    case system
    case light
    case dark

    public var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "明亮"
        case .dark: return "暗黑"
        }
    }

    public var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon.stars"
        }
    }
}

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

/// 提醒呈现模式（v3.5）：单独提醒 vs 汇总弹窗提醒。
///
/// - `individual`（单独提醒）：每个事项到点各自触发提醒，互不合并展示；
/// - `digest`（汇总弹窗提醒）：升级全屏时把全部待处理事项集中到同一个弹窗，
///   逐项呈现标题、内容与操作按钮。
public enum ReminderPresentationMode: String, Codable, Sendable, CaseIterable {
    case individual
    case digest

    public var displayName: String {
        switch self {
        case .individual: return "单独提醒"
        case .digest: return "汇总弹窗提醒"
        }
    }

    /// 一句话说明（设置页副标题用）。
    public var detailText: String {
        switch self {
        case .individual: return "每个事项到点各自提醒，互不打扰合并"
        case .digest: return "全部待提醒事项集中到一个弹窗，逐项确认"
        }
    }
}

// MARK: - 健康提醒分层（A 强弹窗 / B 引导弹窗 / C 温和提示）

public enum ReminderTier: String, Codable, Sendable, CaseIterable {
    case strong
    case guided
    case gentle

    public var displayName: String {
        switch self {
        case .strong: return "强弹窗"
        case .guided: return "引导弹窗"
        case .gentle: return "温和提示"
        }
    }
}

/// 单类健康提醒的独立配置（12 类任务通用）。
public struct TaskReminderConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var intervalMinutes: Int
    public var tier: ReminderTier
    /// 单条提醒的「全屏强弹窗」开关（未开启时使用默认提醒方式：系统通知 / 悬浮卡）
    public var strongPopup: Bool
    /// v3.0：投递方式覆盖（`.auto` 沿用 `strongPopup` 语义；仅在专注策略开启时生效）
    public var deliveryMode: ReminderDeliveryMode
    /// v3.0：任务重要度（1–3 星），供分级路由与公平仲裁参考
    public var importance: Int

    public init(enabled: Bool, intervalMinutes: Int, tier: ReminderTier, strongPopup: Bool) {
        self.init(enabled: enabled, intervalMinutes: intervalMinutes, tier: tier,
                  strongPopup: strongPopup, deliveryMode: .auto, importance: 2)
    }

    public init(enabled: Bool,
                intervalMinutes: Int,
                tier: ReminderTier,
                strongPopup: Bool,
                deliveryMode: ReminderDeliveryMode,
                importance: Int = 2) {
        self.enabled = enabled
        self.intervalMinutes = intervalMinutes
        self.tier = tier
        self.strongPopup = strongPopup
        self.deliveryMode = deliveryMode
        self.importance = importance
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, intervalMinutes, tier, strongPopup, deliveryMode, importance
    }

    // 向后兼容：旧版 JSON 缺少 strongPopup 时回落 false（默认提醒方式），
    // 缺少 deliveryMode / importance 时回落 `.auto` / 2，避免单个字段缺失导致整组 taskConfigs 解码失败。
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        intervalMinutes = try c.decodeIfPresent(Int.self, forKey: .intervalMinutes) ?? 60
        tier = try c.decodeIfPresent(ReminderTier.self, forKey: .tier) ?? .guided
        strongPopup = try c.decodeIfPresent(Bool.self, forKey: .strongPopup) ?? false
        deliveryMode = try c.decodeIfPresent(ReminderDeliveryMode.self, forKey: .deliveryMode) ?? .auto
        importance = try c.decodeIfPresent(Int.self, forKey: .importance) ?? 2
    }

    /// 12 类提醒的稳定展示顺序（用于派生 `strongPopupTaskIDs` 等列表，避免字典遍历顺序不稳定）。
    public static let defaultOrder: [TaskID] = [
        TaskIDs.water, TaskIDs.eyeRest, TaskIDs.standUp, TaskIDs.stretch,
        TaskIDs.posture, TaskIDs.breathing, TaskIDs.microBreak, TaskIDs.pomodoro,
        TaskIDs.bedtime, TaskIDs.screenTime, TaskIDs.sunlight, TaskIDs.pelvicFloor
    ]

    /// 默认只开启 A 级 3 类强弹窗（喝水 / 护眼 / 起身），其余默认关闭、可按需开启。
    public static func defaults() -> [TaskID: TaskReminderConfig] {
        [
            TaskIDs.water: TaskReminderConfig(enabled: true, intervalMinutes: 30, tier: .strong, strongPopup: true),
            TaskIDs.eyeRest: TaskReminderConfig(enabled: true, intervalMinutes: 20, tier: .strong, strongPopup: true),
            TaskIDs.standUp: TaskReminderConfig(enabled: true, intervalMinutes: 60, tier: .strong, strongPopup: true),
            TaskIDs.stretch: TaskReminderConfig(enabled: false, intervalMinutes: 90, tier: .guided, strongPopup: false),
            TaskIDs.posture: TaskReminderConfig(enabled: false, intervalMinutes: 45, tier: .guided, strongPopup: false),
            TaskIDs.breathing: TaskReminderConfig(enabled: false, intervalMinutes: 120, tier: .guided, strongPopup: false),
            TaskIDs.microBreak: TaskReminderConfig(enabled: false, intervalMinutes: 90, tier: .guided, strongPopup: false),
            TaskIDs.pomodoro: TaskReminderConfig(enabled: false, intervalMinutes: 25, tier: .gentle, strongPopup: false),
            TaskIDs.bedtime: TaskReminderConfig(enabled: false, intervalMinutes: 180, tier: .gentle, strongPopup: false),
            TaskIDs.screenTime: TaskReminderConfig(enabled: false, intervalMinutes: 120, tier: .gentle, strongPopup: false),
            TaskIDs.sunlight: TaskReminderConfig(enabled: false, intervalMinutes: 180, tier: .gentle, strongPopup: false),
            TaskIDs.pelvicFloor: TaskReminderConfig(enabled: false, intervalMinutes: 60, tier: .guided, strongPopup: false)
        ]
    }
}

public struct GoalSettings: Codable, Equatable, Sendable {
    public var dailyGoalMl: Int = 2000
    public var cupCapacityMl: Int = 1000
    public var markMl: Int = 850
    public var quickAddMl: [Int] = ReminderConstants.quickAddAmounts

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
    /// P1-06 护眼模块（v2 起默认开启，作为 A 级强弹窗之一）
    public var eyeRestEnabled: Bool = true
    public var eyeRestIntervalMinutes: Int = 20
    public var eyeRestDurationSeconds: Int = 20
    /// P1-06 起身模块（v2 起默认开启，作为 A 级强弹窗之一）
    public var standUpEnabled: Bool = true
    public var standUpIntervalMinutes: Int = 60
    public var standUpDurationSeconds: Int = 60
    /// 悬浮卡关闭后静默小时数（P1-03）
    public var floatingCardSuppressHours: Int = 24

    // MARK: v2.12：融合提醒（合并窗口 / 单次最多合并条数 / 合并提醒最小间隔）

    /// 合并时间窗口（分钟）：候选检查点相差 ≤ 此窗口才可合并为一次展示。
    public var mergeWindowMinutes: Int = 90
    /// 单次最多合并条数：组内超过此数量的部分不丢弃，各自单独成组。
    public var mergeMaxItems: Int = 3
    /// 合并提醒最小间隔（分钟）：两次合并展示之间的最小间隔，避免频繁聚合打断。
    public var mergeMinIntervalMinutes: Int = 30

    // MARK: v3.5：提醒呈现模式

    /// 提醒呈现模式（默认单独提醒，保持既有行为；汇总模式把待处理事项集中到一个弹窗）。
    public var presentationMode: ReminderPresentationMode = .individual

    // MARK: v2：健康提醒（A/B/C 分层 + 强弹窗限流 + 一键静默）

    /// 全屏强弹窗总开关（默认开启；关闭后所有提醒均使用默认提醒方式）
    public var strongPopupsEnabled: Bool = true
    /// 两次全屏强弹窗之间的跨任务最小间隔（20–45 分钟）
    public var strongPopupMinIntervalMinutes: Int = 30
    /// 一键静默截止时刻（nil 或已过期表示未静默）
    public var silenceAllUntil: Date? = nil
    /// 会议 / 演示时自动抑制提醒
    public var suppressDuringMeetings: Bool = true
    /// 专注会话 / 专注类应用前台时自动抑制强弹窗
    public var suppressDuringFocus: Bool = true
    /// 12 类健康提醒的独立配置（含每条提醒的 `strongPopup` 开关，为唯一事实源）
    public var taskConfigs: [TaskID: TaskReminderConfig] = TaskReminderConfig.defaults()

    // MARK: v3.0：专注优先策略（全局预算 / 分级路由 / 定时免打扰 / 限时专注会话）

    /// 专注优先策略配置（默认关闭，保持既有提醒节奏不变）
    public var focusPolicy: FocusPolicySettings = FocusPolicySettings()
    /// 当前/最近一次限时专注会话的开始时刻（仅用于结束摘要统计）
    public var focusSessionStartedAt: Date? = nil
    /// 限时专注会话的结束时刻（nil 表示未在限时专注中）
    public var focusSessionUntil: Date? = nil

    /// 允许全屏强弹窗的任务（由 `taskConfigs[id].strongPopup` 派生）。
    /// setter 会同步回写每条提醒配置，保证两处状态不会漂移。
    public var strongPopupTaskIDs: [TaskID] {
        get {
            TaskReminderConfig.defaultOrder.filter { taskConfigs[$0]?.strongPopup ?? false }
        }
        set {
            let enabled = Set(newValue)
            for (taskID, var config) in taskConfigs {
                config.strongPopup = enabled.contains(taskID)
                taskConfigs[taskID] = config
            }
        }
    }

    /// 该任务当前是否按「全屏强弹窗」生效（总开关开启且该条提醒开关开启）。
    /// 未开启时使用默认提醒方式（系统通知 / 悬浮卡）。
    public func isStrongPopupEnabled(for taskID: TaskID) -> Bool {
        strongPopupsEnabled && (taskConfigs[taskID]?.strongPopup ?? false)
    }

    public init() {}

    // 向后兼容：旧版本设置 JSON 缺少 v2 字段时回落到默认值，避免整组设置被重置。
    private enum CodingKeys: String, CodingKey {
        case style, snoozeMinutes, snoozeLimit, mergeEnabled, soundEnabled, soundName
        case floatingCardEnabled, preNoticeEnabled, escalationDelaySeconds, strictDailyCap
        case strictModeDegradedUntil
        case eyeRestEnabled, eyeRestIntervalMinutes, eyeRestDurationSeconds
        case standUpEnabled, standUpIntervalMinutes, standUpDurationSeconds
        case floatingCardSuppressHours
        case mergeWindowMinutes, mergeMaxItems, mergeMinIntervalMinutes
        case presentationMode
        case strongPopupsEnabled, strongPopupMinIntervalMinutes, strongPopupTaskIDs
        case silenceAllUntil, suppressDuringMeetings, suppressDuringFocus, taskConfigs
        case focusPolicy, focusSessionStartedAt, focusSessionUntil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ReminderSettings()
        style = try c.decodeIfPresent(ReminderStyle.self, forKey: .style) ?? d.style
        snoozeMinutes = try c.decodeIfPresent(Int.self, forKey: .snoozeMinutes) ?? d.snoozeMinutes
        snoozeLimit = try c.decodeIfPresent(Int.self, forKey: .snoozeLimit) ?? d.snoozeLimit
        mergeEnabled = try c.decodeIfPresent(Bool.self, forKey: .mergeEnabled) ?? d.mergeEnabled
        soundEnabled = try c.decodeIfPresent(Bool.self, forKey: .soundEnabled) ?? d.soundEnabled
        soundName = try c.decodeIfPresent(String.self, forKey: .soundName) ?? d.soundName
        floatingCardEnabled = try c.decodeIfPresent(Bool.self, forKey: .floatingCardEnabled) ?? d.floatingCardEnabled
        preNoticeEnabled = try c.decodeIfPresent(Bool.self, forKey: .preNoticeEnabled) ?? d.preNoticeEnabled
        escalationDelaySeconds = try c.decodeIfPresent(Int.self, forKey: .escalationDelaySeconds) ?? d.escalationDelaySeconds
        strictDailyCap = try c.decodeIfPresent(Int.self, forKey: .strictDailyCap) ?? d.strictDailyCap
        strictModeDegradedUntil = try c.decodeIfPresent(Date.self, forKey: .strictModeDegradedUntil)
        eyeRestEnabled = try c.decodeIfPresent(Bool.self, forKey: .eyeRestEnabled) ?? d.eyeRestEnabled
        eyeRestIntervalMinutes = try c.decodeIfPresent(Int.self, forKey: .eyeRestIntervalMinutes) ?? d.eyeRestIntervalMinutes
        eyeRestDurationSeconds = try c.decodeIfPresent(Int.self, forKey: .eyeRestDurationSeconds) ?? d.eyeRestDurationSeconds
        standUpEnabled = try c.decodeIfPresent(Bool.self, forKey: .standUpEnabled) ?? d.standUpEnabled
        standUpIntervalMinutes = try c.decodeIfPresent(Int.self, forKey: .standUpIntervalMinutes) ?? d.standUpIntervalMinutes
        standUpDurationSeconds = try c.decodeIfPresent(Int.self, forKey: .standUpDurationSeconds) ?? d.standUpDurationSeconds
        floatingCardSuppressHours = try c.decodeIfPresent(Int.self, forKey: .floatingCardSuppressHours) ?? d.floatingCardSuppressHours
        mergeWindowMinutes = try c.decodeIfPresent(Int.self, forKey: .mergeWindowMinutes) ?? d.mergeWindowMinutes
        mergeMaxItems = try c.decodeIfPresent(Int.self, forKey: .mergeMaxItems) ?? d.mergeMaxItems
        mergeMinIntervalMinutes = try c.decodeIfPresent(Int.self, forKey: .mergeMinIntervalMinutes) ?? d.mergeMinIntervalMinutes
        presentationMode = try c.decodeIfPresent(ReminderPresentationMode.self, forKey: .presentationMode) ?? d.presentationMode
        strongPopupsEnabled = try c.decodeIfPresent(Bool.self, forKey: .strongPopupsEnabled) ?? d.strongPopupsEnabled
        strongPopupMinIntervalMinutes = try c.decodeIfPresent(Int.self, forKey: .strongPopupMinIntervalMinutes) ?? d.strongPopupMinIntervalMinutes
        silenceAllUntil = try c.decodeIfPresent(Date.self, forKey: .silenceAllUntil)
        suppressDuringMeetings = try c.decodeIfPresent(Bool.self, forKey: .suppressDuringMeetings) ?? d.suppressDuringMeetings
        suppressDuringFocus = try c.decodeIfPresent(Bool.self, forKey: .suppressDuringFocus) ?? d.suppressDuringFocus
        let decodedConfigs = try c.decodeIfPresent([TaskID: TaskReminderConfig].self, forKey: .taskConfigs) ?? [:]
        var merged = TaskReminderConfig.defaults()
        for (key, value) in decodedConfigs { merged[key] = value }
        // 旧版 JSON 以 strongPopupTaskIDs 为权威（且 taskConfigs 内可能缺少 strongPopup 字段）：
        // 存在该字段时覆盖回 taskConfigs，统一以 taskConfigs[id].strongPopup 为唯一事实源。
        if let legacyIDs = try c.decodeIfPresent([TaskID].self, forKey: .strongPopupTaskIDs) {
            let enabled = Set(legacyIDs)
            for (taskID, var config) in merged {
                config.strongPopup = enabled.contains(taskID)
                merged[taskID] = config
            }
        }
        taskConfigs = merged
        focusPolicy = try c.decodeIfPresent(FocusPolicySettings.self, forKey: .focusPolicy) ?? d.focusPolicy
        focusSessionStartedAt = try c.decodeIfPresent(Date.self, forKey: .focusSessionStartedAt)
        focusSessionUntil = try c.decodeIfPresent(Date.self, forKey: .focusSessionUntil)
    }

    // strongPopupTaskIDs 为计算属性，需显式编码以保持导出/备份 JSON 的向后兼容。
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(style, forKey: .style)
        try c.encode(snoozeMinutes, forKey: .snoozeMinutes)
        try c.encode(snoozeLimit, forKey: .snoozeLimit)
        try c.encode(mergeEnabled, forKey: .mergeEnabled)
        try c.encode(soundEnabled, forKey: .soundEnabled)
        try c.encode(soundName, forKey: .soundName)
        try c.encode(floatingCardEnabled, forKey: .floatingCardEnabled)
        try c.encode(preNoticeEnabled, forKey: .preNoticeEnabled)
        try c.encode(escalationDelaySeconds, forKey: .escalationDelaySeconds)
        try c.encode(strictDailyCap, forKey: .strictDailyCap)
        try c.encodeIfPresent(strictModeDegradedUntil, forKey: .strictModeDegradedUntil)
        try c.encode(eyeRestEnabled, forKey: .eyeRestEnabled)
        try c.encode(eyeRestIntervalMinutes, forKey: .eyeRestIntervalMinutes)
        try c.encode(eyeRestDurationSeconds, forKey: .eyeRestDurationSeconds)
        try c.encode(standUpEnabled, forKey: .standUpEnabled)
        try c.encode(standUpIntervalMinutes, forKey: .standUpIntervalMinutes)
        try c.encode(standUpDurationSeconds, forKey: .standUpDurationSeconds)
        try c.encode(floatingCardSuppressHours, forKey: .floatingCardSuppressHours)
        try c.encode(mergeWindowMinutes, forKey: .mergeWindowMinutes)
        try c.encode(mergeMaxItems, forKey: .mergeMaxItems)
        try c.encode(mergeMinIntervalMinutes, forKey: .mergeMinIntervalMinutes)
        try c.encode(presentationMode, forKey: .presentationMode)
        try c.encode(strongPopupsEnabled, forKey: .strongPopupsEnabled)
        try c.encode(strongPopupMinIntervalMinutes, forKey: .strongPopupMinIntervalMinutes)
        try c.encode(strongPopupTaskIDs, forKey: .strongPopupTaskIDs)
        try c.encodeIfPresent(silenceAllUntil, forKey: .silenceAllUntil)
        try c.encode(suppressDuringMeetings, forKey: .suppressDuringMeetings)
        try c.encode(suppressDuringFocus, forKey: .suppressDuringFocus)
        try c.encode(taskConfigs, forKey: .taskConfigs)
        try c.encode(focusPolicy, forKey: .focusPolicy)
        try c.encodeIfPresent(focusSessionStartedAt, forKey: .focusSessionStartedAt)
        try c.encodeIfPresent(focusSessionUntil, forKey: .focusSessionUntil)
    }
}

public struct QuietSettings: Codable, Equatable, Sendable {
    public var idleThresholdMinutes: Int = 15
    public var meetingWhitelist: [String] = QuietSettings.fallbackWhitelist
    /// 专注类应用白名单：这些应用在前台时自动抑制强弹窗（配合 suppressDuringFocus）
    public var focusAppWhitelist: [String] = QuietSettings.fallbackFocusWhitelist

    /// 资源文件读不到时的兜底常量（与 Resources/meeting_whitelist.json 一致）。
    /// 诚实说明：这些 Bundle ID 未经目标机实测，用户可在设置页用「从当前前台应用添加」校正。
    public static let fallbackWhitelist: [String] = [
        "us.zoom.xos",
        "com.microsoft.teams2",
        "com.microsoft.teams",
        "com.tencent.tencentmeeting",
        "com.bytedance.lark"
    ]

    /// 常见专注 / 深度工作类应用（IDE、编辑器、写作工具）。
    public static let fallbackFocusWhitelist: [String] = [
        "com.apple.dt.Xcode",
        "com.microsoft.VSCode",
        "com.jetbrains.intellij",
        "com.jetbrains.WebStorm",
        "com.apple.Terminal",
        "com.sublimetext.4",
        "md.obsidian"
    ]

    public init() {}

    public init(idleThresholdMinutes: Int, meetingWhitelist: [String]) {
        self.idleThresholdMinutes = idleThresholdMinutes
        self.meetingWhitelist = meetingWhitelist
    }

    private enum CodingKeys: String, CodingKey {
        case idleThresholdMinutes, meetingWhitelist, focusAppWhitelist
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = QuietSettings()
        idleThresholdMinutes = try c.decodeIfPresent(Int.self, forKey: .idleThresholdMinutes) ?? d.idleThresholdMinutes
        meetingWhitelist = try c.decodeIfPresent([String].self, forKey: .meetingWhitelist) ?? d.meetingWhitelist
        focusAppWhitelist = try c.decodeIfPresent([String].self, forKey: .focusAppWhitelist) ?? d.focusAppWhitelist
    }
}

public struct GeneralSettings: Codable, Equatable, Sendable {
    public var showDockIcon: Bool = false
    /// 仅缓存显示值，真实状态永远以 `SMAppService.mainApp.status` 为准（P0-10）
    public var launchAtLogin: Bool = false
    public var onboardingCompleted: Bool = false
    /// 0 = 永久（默认）；可选 365 / 730
    public var retentionDays: Int = 0
    /// 界面外观模式（跟随系统 / 明亮 / 暗黑），默认跟随系统
    public var appearanceMode: AppearanceMode = .system
    /// 一次性配置迁移版本（旧 JSON 缺省解码为 0；3 = 30 分钟默认间隔 + 30/50/100 ml 三档快捷容量）
    public var settingsVersion: Int = 3

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case showDockIcon, launchAtLogin, onboardingCompleted, retentionDays, appearanceMode, settingsVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = GeneralSettings()
        showDockIcon = try c.decodeIfPresent(Bool.self, forKey: .showDockIcon) ?? d.showDockIcon
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        onboardingCompleted = try c.decodeIfPresent(Bool.self, forKey: .onboardingCompleted) ?? d.onboardingCompleted
        retentionDays = try c.decodeIfPresent(Int.self, forKey: .retentionDays) ?? d.retentionDays
        appearanceMode = try c.decodeIfPresent(AppearanceMode.self, forKey: .appearanceMode) ?? d.appearanceMode
        // 旧版 JSON 缺字段时记 0，由 SettingsStore 执行一次配置迁移
        settingsVersion = try c.decodeIfPresent(Int.self, forKey: .settingsVersion) ?? 0
    }
}

public struct PauseSettings: Codable, Equatable, Sendable {
    public var pauseUntil: Date? = nil
    public var lastScope: PauseScope? = nil

    public init() {}
}

public enum PauseScope: String, Codable, Sendable, CaseIterable {
    case oneHour
    case twoHours
    case today

    public var displayName: String {
        switch self {
        case .oneHour: return "暂停 1 小时"
        case .twoHours: return "暂停 2 小时"
        case .today: return "暂停今天"
        }
    }

    /// 暂停到什么时候。`.today` 若已过下班则暂停到次日零点。
    public func pauseUntil(now: Date, schedule: WorkSchedule, calendar: Calendar) -> Date {
        switch self {
        case .oneHour:
            return now.addingTimeInterval(3600)
        case .twoHours:
            return now.addingTimeInterval(7200)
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
    case strongPopupMinInterval
    case mergeWindowMinutes
    case mergeMaxItems
    case mergeMinIntervalMinutes
    case taskInterval
    case taskImportance
    case focusFullScreenDailyCap
    case focusFullScreenCooldown
    case focusNotificationDailyCap
    case focusNotificationMinGap
    case focusSessionMinutes
    case focusDNDWindow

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
        case .strongPopupMinInterval: return "同任务弹窗间隔"
        case .mergeWindowMinutes: return "合并时间窗口"
        case .mergeMaxItems: return "单次最多合并"
        case .mergeMinIntervalMinutes: return "全局弹窗间隔"
        case .taskInterval: return "提醒间隔"
        case .taskImportance: return "提醒重要度"
        case .focusFullScreenDailyCap: return "全屏每日上限"
        case .focusFullScreenCooldown: return "全屏全局冷却"
        case .focusNotificationDailyCap: return "通知每日上限"
        case .focusNotificationMinGap: return "通知最小间隔"
        case .focusSessionMinutes: return "默认专注时长"
        case .focusDNDWindow: return "定时免打扰"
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
        if goal.quickAddMl != ReminderConstants.quickAddAmounts {
            errors[.quickAdd] = "快捷加水为 30 / 50 / 100 ml"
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
        if !(20...45).contains(reminder.strongPopupMinIntervalMinutes) {
            errors[.strongPopupMinInterval] = "强弹窗最小间隔必须在 20–45 分钟之间"
        }
        if !(5...180).contains(reminder.mergeWindowMinutes) {
            errors[.mergeWindowMinutes] = "合并时间窗口必须在 5–180 分钟之间"
        }
        if !(1...10).contains(reminder.mergeMaxItems) {
            errors[.mergeMaxItems] = "单次最多合并必须在 1–10 之间"
        }
        if !(10...120).contains(reminder.mergeMinIntervalMinutes) {
            errors[.mergeMinIntervalMinutes] = "全局弹窗间隔必须在 10–120 分钟之间"
        }
        if let offending = reminder.taskConfigs.first(where: { !(5...240).contains($0.value.intervalMinutes) }) {
            errors[.taskInterval] = "提醒间隔必须在 5–240 分钟之间（\(offending.key)）"
        }
        if let offending = reminder.taskConfigs.first(where: { !(1...3).contains($0.value.importance) }) {
            errors[.taskImportance] = "重要度必须在 1–3 星之间（\(offending.key)）"
        }

        // 专注优先策略（v3.0）
        let focus = reminder.focusPolicy
        if !(0...10).contains(focus.fullScreenDailyCap) {
            errors[.focusFullScreenDailyCap] = "全屏每日上限必须在 0–10 次之间"
        }
        if !(20...120).contains(focus.fullScreenCooldownMinutes) {
            errors[.focusFullScreenCooldown] = "全屏全局冷却必须在 20–120 分钟之间"
        }
        if !(1...50).contains(focus.notificationDailyCap) {
            errors[.focusNotificationDailyCap] = "通知每日上限必须在 1–50 次之间"
        }
        if !(5...120).contains(focus.notificationMinGapMinutes) {
            errors[.focusNotificationMinGap] = "通知最小间隔必须在 5–120 分钟之间"
        }
        if !(5...180).contains(focus.focusSessionMinutes) {
            errors[.focusSessionMinutes] = "默认专注时长必须在 5–180 分钟之间"
        }
        if focus.dndWindows.contains(where: { !$0.isValid }) {
            errors[.focusDNDWindow] = "免打扰时段配置无效（时间 00:00–23:59、起止不同、星期 1–7）"
        }

        // 静默
        if !(5...60).contains(settings.quiet.idleThresholdMinutes) {
            errors[.idleThresholdMinutes] = "空闲阈值必须在 5–60 分钟之间"
        }

        return errors
    }
}
