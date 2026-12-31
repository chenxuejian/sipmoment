import Foundation

// MARK: - 定时免打扰（DND）窗口

/// 定时免打扰模式。
public enum DNDMode: String, Codable, Sendable, CaseIterable {
    /// 全部静默：时段内不再投递任何提醒（不打扰）
    case hard
    /// 仅屏蔽全屏：保留轻提示，但不升级全屏强弹窗
    case soft

    public var displayName: String {
        switch self {
        case .hard: return "全部静默"
        case .soft: return "仅屏蔽全屏"
        }
    }
}

/// 可循环的定时免打扰窗口（v3.0 专注优先）。
///
/// - `weekdays`：1=周日 … 7=周六（与 `Calendar.component(.weekday)` 一致）；空集合表示每天。
/// - `startMinute` / `endMinute`：当天分钟数 0..<1440；`start > end` 表示跨午夜。
public struct DNDWindow: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var weekdays: Set<Int>
    public var startMinute: Int
    public var endMinute: Int
    public var mode: DNDMode

    /// 内置「午间免打扰」窗口（12:00–13:30，每天）的稳定 ID。
    public static let lunchPresetID = "preset-lunch"

    public init(id: String = "dnd-\(UUID().uuidString.lowercased())",
                weekdays: Set<Int> = [],
                startMinute: Int,
                endMinute: Int,
                mode: DNDMode = .hard) {
        self.id = id
        self.weekdays = weekdays
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.mode = mode
    }

    /// 内置午间免打扰窗口：12:00–13:30，每天。
    public static func lunchPreset(mode: DNDMode = .hard) -> DNDWindow {
        DNDWindow(id: lunchPresetID, weekdays: [], startMinute: 12 * 60, endMinute: 13 * 60 + 30, mode: mode)
    }

    private enum CodingKeys: String, CodingKey {
        case id, weekdays, startMinute, endMinute, mode
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? "dnd-\(UUID().uuidString.lowercased())"
        weekdays = try c.decodeIfPresent(Set<Int>.self, forKey: .weekdays) ?? []
        startMinute = try c.decodeIfPresent(Int.self, forKey: .startMinute) ?? 0
        endMinute = try c.decodeIfPresent(Int.self, forKey: .endMinute) ?? 0
        mode = try c.decodeIfPresent(DNDMode.self, forKey: .mode) ?? .hard
    }

    /// 配置是否合法：时间在 0..<1440、起止不同（避免意外全天静默）、星期在 1...7。
    public var isValid: Bool {
        (0..<1440).contains(startMinute)
            && (0..<1440).contains(endMinute)
            && startMinute != endMinute
            && weekdays.allSatisfy { (1...7).contains($0) }
    }

    /// 指定时刻是否落在该窗口内（含跨午夜与按星期过滤，区间左闭右开）。
    public func isActive(at date: Date, calendar: Calendar) -> Bool {
        guard isValid else { return false }
        let minute = calendar.minuteOfDay(of: date)
        let weekday = calendar.component(.weekday, from: date)

        if startMinute < endMinute {
            guard minute >= startMinute && minute < endMinute else { return false }
            return weekdays.isEmpty || weekdays.contains(weekday)
        }

        // 跨午夜：start > end，前半段归属当天星期，后半段归属前一天星期
        if minute >= startMinute {
            return weekdays.isEmpty || weekdays.contains(weekday)
        }
        if minute < endMinute {
            let previous = calendar.date(byAdding: .day, value: -1, to: date) ?? date
            let previousWeekday = calendar.component(.weekday, from: previous)
            return weekdays.isEmpty || weekdays.contains(previousWeekday)
        }
        return false
    }
}

// MARK: - 专注策略设置

/// 提醒投递方式（单任务覆盖，v3.0）。`.auto` 沿用 `strongPopup` 语义。
public enum ReminderDeliveryMode: String, Codable, Sendable, CaseIterable {
    case auto
    case silent
    case badge
    case notification
    case fullScreen

    public var displayName: String {
        switch self {
        case .auto: return "自动"
        case .silent: return "仅记录"
        case .badge: return "仅角标"
        case .notification: return "轻提示"
        case .fullScreen: return "全屏强弹窗"
        }
    }
}

/// 专注优先策略预设：一键写入分级投递与全局预算。
public enum FocusPreset: String, Codable, Sendable, CaseIterable {
    case custom
    case focusFirst
    case balanced
    case strictSelf

    public var displayName: String {
        switch self {
        case .custom: return "自定义"
        case .focusFirst: return "专注优先"
        case .balanced: return "均衡"
        case .strictSelf: return "严格自律"
        }
    }

    /// 预设是否可被用户直接应用（`custom` 仅作为手动配置后的状态标记）。
    public var isApplicable: Bool { self != .custom }

    /// 以当前设置为基础应用预设：只改专注策略与各任务的「全屏强弹窗」开关，
    /// 不动工作时段 / 目标 / 通用 / 静默等无关字段。
    public func apply(to settings: inout AppSettings) {
        guard isApplicable else { return }
        var policy = FocusPolicySettings()
        policy.preset = self
        switch self {
        case .focusFirst:
            policy.enabled = true
            policy.fullScreenDailyCap = 3
            policy.fullScreenCooldownMinutes = 60
            policy.notificationDailyCap = 12
            policy.notificationMinGapMinutes = 15
            policy.dndWindows = [.lunchPreset(mode: .hard)]
            applyStrongTasks([TaskIDs.water], to: &settings)
        case .balanced:
            policy.enabled = true
            policy.fullScreenDailyCap = 4
            policy.fullScreenCooldownMinutes = 45
            policy.notificationDailyCap = 16
            policy.notificationMinGapMinutes = 15
            policy.dndWindows = [.lunchPreset(mode: .hard)]
            applyStrongTasks([TaskIDs.water, TaskIDs.standUp], to: &settings)
        case .strictSelf:
            // 回退旧行为：不做全局预算与定时 DND，保留 4 个任务可全屏 + 旧严格模式日上限 8
            policy.enabled = false
            policy.fullScreenDailyCap = 8
            policy.fullScreenCooldownMinutes = 30
            policy.notificationDailyCap = 24
            policy.notificationMinGapMinutes = 10
            policy.dndWindows = []
            applyStrongTasks([TaskIDs.water, TaskIDs.eyeRest, TaskIDs.standUp, TaskIDs.pelvicFloor], to: &settings)
            settings.reminder.strictDailyCap = 8
        case .custom:
            return
        }
        settings.reminder.strongPopupsEnabled = true
        settings.reminder.focusPolicy = policy
    }

    private func applyStrongTasks(_ taskIDs: [TaskID], to settings: inout AppSettings) {
        let allowed = Set(taskIDs)
        for taskID in TaskReminderConfig.defaultOrder {
            guard var config = settings.reminder.taskConfigs[taskID] else { continue }
            config.strongPopup = allowed.contains(taskID)
            // 预设写入显式任务开关时，把非 auto 的投递方式归一，避免覆盖预设意图
            if config.deliveryMode != .auto { config.deliveryMode = .auto }
            settings.reminder.taskConfigs[taskID] = config
        }
    }
}

/// 全局注意力预算与定时免打扰配置（v3.0）。
/// 默认 `enabled = false`：保持既有用户提醒节奏与既有行为完全不变，由用户在设置页显式启用预设。
public struct FocusPolicySettings: Codable, Equatable, Sendable {
    public var enabled: Bool = false
    public var preset: FocusPreset = .custom
    /// 全屏强弹窗每日上限（与 `strictDailyCap` 同时生效，取较小值），0 表示禁止全屏
    public var fullScreenDailyCap: Int = 3
    /// 跨任务全屏全局冷却（分钟）
    public var fullScreenCooldownMinutes: Int = 60
    /// 系统通知（轻提示）每日上限，超出后降级为角标（T1），不丢弃
    public var notificationDailyCap: Int = 12
    /// 两次系统通知之间的最小间隔（分钟），间隔内到期项降级为角标
    public var notificationMinGapMinutes: Int = 15
    /// 主面板「专注」按钮一键开启的默认时长（分钟）
    public var focusSessionMinutes: Int = 50
    public var dndWindows: [DNDWindow] = []

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled, preset, fullScreenDailyCap, fullScreenCooldownMinutes
        case notificationDailyCap, notificationMinGapMinutes, focusSessionMinutes, dndWindows
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = FocusPolicySettings()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        preset = try c.decodeIfPresent(FocusPreset.self, forKey: .preset) ?? d.preset
        fullScreenDailyCap = try c.decodeIfPresent(Int.self, forKey: .fullScreenDailyCap) ?? d.fullScreenDailyCap
        fullScreenCooldownMinutes = try c.decodeIfPresent(Int.self, forKey: .fullScreenCooldownMinutes) ?? d.fullScreenCooldownMinutes
        notificationDailyCap = try c.decodeIfPresent(Int.self, forKey: .notificationDailyCap) ?? d.notificationDailyCap
        notificationMinGapMinutes = try c.decodeIfPresent(Int.self, forKey: .notificationMinGapMinutes) ?? d.notificationMinGapMinutes
        focusSessionMinutes = try c.decodeIfPresent(Int.self, forKey: .focusSessionMinutes) ?? d.focusSessionMinutes
        dndWindows = try c.decodeIfPresent([DNDWindow].self, forKey: .dndWindows) ?? d.dndWindows
    }
}

// MARK: - 分级投递（T0–T3）

/// 调度层级：摩擦成本从低到高。
public enum DeliveryTier: String, Codable, Sendable, CaseIterable {
    /// T0 仅记录：不投递 UI，仅写事件
    case silent
    /// T1 角标 / 列表
    case badge
    /// T2 系统通知 / 悬浮卡
    case notification
    /// T3 全屏强弹窗
    case fullScreen

    public var displayName: String {
        switch self {
        case .silent: return "仅记录"
        case .badge: return "角标"
        case .notification: return "轻提示"
        case .fullScreen: return "全屏强弹窗"
        }
    }
}

/// 路由器：把「任务配置 + 专注策略」映射为投递层级与定时免打扰判定（纯函数）。
public enum ReminderRouter {

    /// 任务当前生效的投递层级。
    /// - 专注策略关闭：沿用旧语义（开启全屏强弹窗 → T3，否则 T2）。
    /// - 专注策略开启：`deliveryMode` 非 `.auto` 时以显式配置为准；`.auto` 沿用旧语义。
    public static func tier(for taskID: TaskID, settings: AppSettings) -> DeliveryTier {
        let reminder = settings.reminder
        let legacyStrong = reminder.isStrongPopupEnabled(for: taskID)
        guard reminder.focusPolicy.enabled else {
            return legacyStrong ? .fullScreen : .notification
        }
        switch reminder.taskConfigs[taskID]?.deliveryMode ?? .auto {
        case .silent: return .silent
        case .badge: return .badge
        case .notification: return .notification
        case .fullScreen: return reminder.strongPopupsEnabled ? .fullScreen : .notification
        case .auto: return legacyStrong ? .fullScreen : .notification
        }
    }

    /// 当前时刻命中的定时免打扰窗口（仅专注策略开启时生效；hard 优先于 soft）。
    public static func activeDNDWindow(at now: Date, settings: AppSettings, calendar: Calendar) -> DNDWindow? {
        let focus = settings.reminder.focusPolicy
        guard focus.enabled, !focus.dndWindows.isEmpty else { return nil }
        let active = focus.dndWindows.filter { $0.isActive(at: now, calendar: calendar) }
        return active.first { $0.mode == .hard } ?? active.first
    }

    /// 该任务当前是否允许升级为全屏强弹窗（总开关开启 + 专注策略下的投递方式允许）。
    /// `policyStrongPopup` 为任务策略层给出的「该任务允许强弹窗」结论（沿用旧语义，便于兼容旧测试）。
    public static func allowsFullScreen(policyStrongPopup: Bool, taskID: TaskID, settings: AppSettings) -> Bool {
        let reminder = settings.reminder
        guard reminder.strongPopupsEnabled else { return false }
        guard reminder.focusPolicy.enabled else { return policyStrongPopup }
        switch reminder.taskConfigs[taskID]?.deliveryMode ?? .auto {
        case .fullScreen: return true
        case .auto: return policyStrongPopup
        default: return false
        }
    }

    /// 旧严格模式升级路径是否被允许（专注策略开启时，仅 `.auto` / `.fullScreen` 投递方式可升级）。
    public static func allowsLegacyEscalation(taskID: TaskID, settings: AppSettings) -> Bool {
        guard settings.strictMode else { return false }
        guard settings.reminder.focusPolicy.enabled else { return true }
        let mode = settings.reminder.taskConfigs[taskID]?.deliveryMode ?? .auto
        return mode == .auto || mode == .fullScreen
    }
}

// MARK: - 全局注意力预算

/// 预算不足的原因。
public enum AttentionBudgetDenial: Equatable, Sendable {
    case dailyCap
    case cooldown(remainingSeconds: TimeInterval)

    public var eventReason: String {
        switch self {
        case .dailyCap: return "dailyCap"
        case .cooldown: return "cooldown"
        }
    }
}

public enum AttentionBudgetDecision: Equatable, Sendable {
    case allowed
    case denied(AttentionBudgetDenial)

    public var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }
}

/// 当日已消耗的注意力预算（由协调器从事件表恢复并注入 reducer）。
public struct AttentionBudget: Equatable, Sendable {
    /// 今日已发生的全屏强弹窗次数（含聚合组内各成员）
    public var fullScreenCount: Int
    /// 今日最近一次全屏强弹窗时间（跨任务全局）
    public var lastFullScreenAt: Date?
    /// 今日已投递的系统通知（轻提示）次数（角标降级不计入）
    public var notificationCount: Int
    /// 今日最近一次系统通知时间
    public var lastNotificationAt: Date?

    public init(fullScreenCount: Int = 0,
                lastFullScreenAt: Date? = nil,
                notificationCount: Int = 0,
                lastNotificationAt: Date? = nil) {
        self.fullScreenCount = fullScreenCount
        self.lastFullScreenAt = lastFullScreenAt
        self.notificationCount = notificationCount
        self.lastNotificationAt = lastNotificationAt
    }

    /// 全屏预算判定：日上限取 `strictDailyCap` 与 `fullScreenDailyCap` 的较小值；跨任务全局冷却。
    /// 专注策略关闭时始终允许（保持旧行为由 reducer 的旧上限逻辑处理）。
    public func fullScreenDecision(settings: AppSettings, now: Date) -> AttentionBudgetDecision {
        let focus = settings.reminder.focusPolicy
        guard focus.enabled else { return .allowed }
        let cap = min(settings.reminder.strictDailyCap, focus.fullScreenDailyCap)
        if fullScreenCount >= cap { return .denied(.dailyCap) }
        if let last = lastFullScreenAt {
            let remaining = TimeInterval(focus.fullScreenCooldownMinutes * 60) - now.timeIntervalSince(last)
            if remaining > 1.0 { return .denied(.cooldown(remainingSeconds: remaining)) }
        }
        return .allowed
    }

    /// 通知预算判定：日上限 + 两次通知最小间隔；不满足时由调用方降级为角标（T1），不丢弃。
    public func notificationDecision(settings: AppSettings, now: Date) -> AttentionBudgetDecision {
        let focus = settings.reminder.focusPolicy
        guard focus.enabled else { return .allowed }
        if notificationCount >= focus.notificationDailyCap { return .denied(.dailyCap) }
        if let last = lastNotificationAt {
            let remaining = TimeInterval(focus.notificationMinGapMinutes * 60) - now.timeIntervalSince(last)
            if remaining > 1.0 { return .denied(.cooldown(remainingSeconds: remaining)) }
        }
        return .allowed
    }
}
