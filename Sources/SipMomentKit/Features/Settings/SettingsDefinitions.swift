import Foundation
import AppKit
import Combine
import UniformTypeIdentifiers

// MARK: - 内部辅助类型

/// 下拉选项：展示标题与写入 draft 的真实值分离，保证文案友好且数据精准。
struct ChoiceOption {
    let title: String
    let value: String
}

/// 全部预设下拉的唯一键，避免散落魔法值。
enum ChoiceKey: Hashable {
    case scheduleStart
    case scheduleLunchStart
    case scheduleAfternoonStart
    case scheduleEnd
    case interval
    case dailyGoalMl
    case cupCapacityMl
    case quickAdd
    case snoozeMinutes
    case snoozeLimit
    case escalationDelaySeconds
    case strictDailyCap
    case floatingCardSuppressHours
    case eyeRestInterval
    case eyeRestDuration
    case standUpInterval
    case standUpDuration
    case strongPopupMinInterval
    case mergeWindowMinutes
    case mergeMaxItems
    case mergeMinIntervalMinutes
    case taskInterval(TaskID)
    // v3.0 专注与免打扰
    case focusPreset
    case focusFullScreenDailyCap
    case focusFullScreenCooldown
    case focusNotificationDailyCap
    case focusNotificationMinGap
    case focusSessionMinutes
    case lunchDNDMode

    /// 与 SettingsValidator 字段的映射（部分字段无对应下拉）。
    init?(field: SettingsField) {
        switch field {
        case .scheduleStart: self = .scheduleStart
        case .scheduleLunchStart: self = .scheduleLunchStart
        case .scheduleAfternoonStart: self = .scheduleAfternoonStart
        case .scheduleEnd: self = .scheduleEnd
        case .interval: self = .interval
        case .dailyGoalMl: self = .dailyGoalMl
        case .cupCapacityMl: self = .cupCapacityMl
        case .markMl, .quickAdd: self = .quickAdd
        case .snoozeMinutes: self = .snoozeMinutes
        case .snoozeLimit: self = .snoozeLimit
        case .escalationDelaySeconds: self = .escalationDelaySeconds
        case .strictDailyCap: self = .strictDailyCap
        case .eyeRestInterval: self = .eyeRestInterval
        case .standUpInterval: self = .standUpInterval
        case .strongPopupMinInterval: self = .strongPopupMinInterval
        case .mergeWindowMinutes: self = .mergeWindowMinutes
        case .mergeMaxItems: self = .mergeMaxItems
        case .mergeMinIntervalMinutes: self = .mergeMinIntervalMinutes
        case .focusFullScreenDailyCap: self = .focusFullScreenDailyCap
        case .focusFullScreenCooldown: self = .focusFullScreenCooldown
        case .focusNotificationDailyCap: self = .focusNotificationDailyCap
        case .focusNotificationMinGap: self = .focusNotificationMinGap
        case .focusSessionMinutes: self = .focusSessionMinutes
        case .idleThresholdMinutes, .taskInterval, .taskImportance, .focusDNDWindow: return nil
        }
    }
}

enum ToggleKind: Hashable {
    case showDockIcon
    case launchAtLogin
    case mergeEnabled
    case soundEnabled
    case floatingCardEnabled
    case preNoticeEnabled
    case eyeRestEnabled
    case standUpEnabled
    case strongPopupsEnabled
    case suppressDuringMeetings
    case suppressDuringFocus
    case taskEnabled(TaskID)
    case taskStrongPopup(TaskID)
    case focusPolicyEnabled
    case lunchDNDEnabled
}

enum PopupKind: Hashable {
    case style
    case sound
    case retention
    case appearanceMode
}

/// 顶部「快速开始」三套预设：开箱即用，一键写入并保存全部选项。
enum PresetKind: String, CaseIterable {
    case standardOffice
    case sedentaryProtection
    case lightReminder

    var title: String {
        switch self {
        case .standardOffice: return "标准办公（推荐）"
        case .sedentaryProtection: return "久坐防护"
        case .lightReminder: return "轻量提醒"
        }
    }

    var subtitle: String {
        switch self {
        case .standardOffice: return "均衡作息 · 喝水 / 护眼 / 起身强弹窗"
        case .sedentaryProtection: return "45 分钟补水 · 护眼起身加密 · 拉伸与姿势"
        case .lightReminder: return "低频悬浮卡 · 不打断专注 · 仅保留喝水"
        }
    }

    var isRecommended: Bool { self == .standardOffice }

    /// 以当前设置为基础应用整套预设，保留通用 / 静默 / 暂停等无关字段。
    func apply(to settings: inout AppSettings) {
        settings.schedule = WorkSchedule(
            startMinute: 510,
            lunchStartMinute: 720,
            afternoonStartMinute: 810,
            endMinute: 1080,
            intervalMinutes: 30
        )
        settings.goal = GoalSettings(
            dailyGoalMl: 2000,
            cupCapacityMl: 1000,
            markMl: autoMarkMl(for: 1000),
            quickAddMl: ReminderConstants.quickAddAmounts
        )
        // ReminderSettings() 默认值即「温和 / 15 分钟稍后 / 升级 60 秒 /
        // 护眼 20×20 / 起身 60×60 / 强弹窗开且仅喝水护眼起身」。
        settings.reminder = ReminderSettings()

        switch self {
        case .standardOffice:
            break

        case .sedentaryProtection:
            settings.schedule.intervalMinutes = 45
            settings.reminder.taskConfigs[TaskIDs.water]?.intervalMinutes = 45
            settings.reminder.eyeRestIntervalMinutes = 20
            settings.reminder.standUpIntervalMinutes = 45
            for taskID in [TaskIDs.standUp, TaskIDs.stretch, TaskIDs.posture] {
                guard var config = settings.reminder.taskConfigs[taskID] else { continue }
                if taskID == TaskIDs.standUp { config.intervalMinutes = 45 }
                config.enabled = true
                settings.reminder.taskConfigs[taskID] = config
            }

        case .lightReminder:
            settings.schedule.intervalMinutes = 90
            settings.goal.dailyGoalMl = 1800
            settings.reminder.strongPopupsEnabled = false
            settings.reminder.floatingCardEnabled = true
            settings.reminder.strongPopupTaskIDs = [TaskIDs.water]
            settings.reminder.eyeRestEnabled = false
            settings.reminder.standUpEnabled = false
            for (taskID, var config) in settings.reminder.taskConfigs {
                config.enabled = (taskID == TaskIDs.water)
                if taskID == TaskIDs.water { config.intervalMinutes = 90 }
                settings.reminder.taskConfigs[taskID] = config
            }
        }

        settings.goal.markMl = autoMarkMl(for: settings.goal.cupCapacityMl)
    }
}

/// 杯容量 → 刻度自动计算（85%，默认 1000 → 850）。
func autoMarkMl(for cupCapacityMl: Int) -> Int {
    Int((Double(cupCapacityMl) * 0.85).rounded())
}

/// 顶部预设按钮卡片：Apple 分组卡片观感，整卡可点击。
final class PresetButton: NSButton {

    var isSelected: Bool = false {
        didSet { applyColors() }
    }

    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(wrappingLabelWithString: "")

    init(kind: PresetKind, target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        isBordered = false
        bezelStyle = .rounded
        title = ""
        self.target = target
        self.action = action
        setAccessibilityLabel(kind.title)
        wantsLayer = true
        layer?.cornerRadius = SipTheme.Radius.md
        layer?.borderWidth = 1

        titleLabel.stringValue = kind.title
        titleLabel.font = SipTheme.Font.bodyMedium
        titleLabel.textColor = SipTheme.Color.textPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleLabel.stringValue = kind.subtitle
        subtitleLabel.font = SipTheme.Font.caption
        subtitleLabel.textColor = SipTheme.Color.textSecondary
        subtitleLabel.maximumNumberOfLines = 2
        subtitleLabel.lineBreakMode = .byWordWrapping

        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = SipTheme.Space.s2
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addArrangedSubview(titleLabel)
        if kind.isRecommended {
            header.addArrangedSubview(SipPillView(text: "推荐", tint: SipTheme.Color.brand))
        }

        let stack = NSStackView(views: [header, subtitleLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = SipTheme.Space.s1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: SipTheme.Space.s3),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SipTheme.Space.s3),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SipTheme.Space.s3),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -SipTheme.Space.s3),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 72),
        ])
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = isSelected
                ? SipTheme.Color.brandSoft.cgColor
                : SipTheme.Color.surfaceCard.cgColor
            layer?.borderColor = isSelected
                ? SipTheme.Color.brand.cgColor
                : SipTheme.Color.separatorStrong.cgColor
        }
    }
}

/// 滚动视图文档视图：flipped 让内容从顶部开始排布。
final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}
