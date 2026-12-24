import Foundation
import AppKit
import Combine
import UniformTypeIdentifiers

// MARK: - 内部辅助类型

/// 下拉选项：展示标题与写入 draft 的真实值分离，保证文案友好且数据精准。
private struct ChoiceOption {
    let title: String
    let value: String
}

/// 全部预设下拉的唯一键，避免散落魔法值。
private enum ChoiceKey: Hashable {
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
    case taskInterval(TaskID)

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
        case .idleThresholdMinutes, .taskInterval: return nil
        }
    }
}

private enum ToggleKind: Hashable {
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
}

private enum PopupKind: Hashable {
    case style
    case sound
    case retention
}

/// 顶部「快速开始」三套预设：开箱即用，一键写入并保存全部选项。
private enum PresetKind: String, CaseIterable {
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
            intervalMinutes: 60
        )
        settings.goal = GoalSettings(
            dailyGoalMl: 2000,
            cupCapacityMl: 1000,
            markMl: autoMarkMl(for: 1000),
            quickAddMl: [50, 100, 250, 500]
        )
        // ReminderSettings() 默认值即「温和 / 15 分钟稍后 / 升级 60 秒 /
        // 护眼 20×20 / 起身 60×60 / 强弹窗开且仅喝水护眼起身」。
        settings.reminder = ReminderSettings()

        switch self {
        case .standardOffice:
            break

        case .sedentaryProtection:
            settings.schedule.intervalMinutes = 45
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
private func autoMarkMl(for cupCapacityMl: Int) -> Int {
    Int((Double(cupCapacityMl) * 0.85).rounded())
}

/// 顶部预设按钮卡片：Apple 分组卡片观感，整卡可点击。
private final class PresetButton: NSButton {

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
private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// 纯 AppKit 实现：设置窗口。
@MainActor
final class SettingsView: NSViewController {

    // MARK: - 状态

    private let model: AppModel
    private var draft: AppSettings
    /// 最近一次从 model.settings 载入控件时的快照，用于判断是否存在未保存编辑。
    private var lastLoadedSettings: AppSettings

    private var tabView: NSTabView?
    private var saveButton: NSButton?
    private var saveMessageLabel: NSTextField?

    // 预设下拉注册表（唯一事实源：ChoiceKey → 候选值表 + 控件 + 反向索引）
    private static var choiceTable: [ChoiceKey: [ChoiceOption]] = buildChoiceTable()
    private var choicePopups: [ChoiceKey: NSPopUpButton] = [:]
    private var choiceKinds: [ObjectIdentifier: ChoiceKey] = [:]
    private var errorLabels: [ChoiceKey: NSTextField] = [:]

    // 其他控件注册表
    private var stylePopup: NSPopUpButton?
    private var soundPopup: NSPopUpButton?
    private var retentionPopup: NSPopUpButton?
    private var popupKinds: [ObjectIdentifier: PopupKind] = [:]
    private var presetButtons: [PresetKind: PresetButton] = [:]

    private var checkboxes: [ToggleKind: NSButton] = [:]
    private var toggleKinds: [ObjectIdentifier: ToggleKind] = [:]
    /// 健康提醒 Tab 的行容器（关闭时整行降透明度）。
    private var wellnessRowContainers: [TaskID: NSView] = [:]

    /// 高级选项折叠区（默认收起）。
    private var advancedDisclosure: NSButton?
    private var advancedSection: NSView?

    // 只读信息行
    private var checkpointsLabel: NSTextField?
    private var nextCheckpointLabel: NSTextField?
    private var markInfoLabel: NSTextField?
    private var launchAtLoginStatusLabel: NSTextField?
    private var notificationStatusLabel: NSTextField?
    private var requestNotificationButton: NSButton?
    private var openNotificationSettingsButton: NSButton?

    // 嵌入的子视图控制器（强引用，避免控制器被释放后按钮失效）
    private var historyController: HistoryView?
    private var diagnosticsController: DiagnosticsView?

    private var cancellables = Set<AnyCancellable>()

    private let soundNames = ["Glass", "Bottle", "Ping", "none"]
    private let soundTitles = ["Glass", "Bottle", "Ping", "none"]
    private let retentionValues = [0, 365, 730]
    private let retentionTitles = ["永久", "365 天", "730 天"]

    // MARK: - 候选值表

    /// 07:00–22:00 每 30 分钟一档，共 31 档（覆盖默认 08:30/12:00/13:30/18:00）。
    private static let timeOptions: [ChoiceOption] = (0..<31).map { index in
        let text = String(format: "%02d:%02d", 7 + index / 2, (index % 2) * 30)
        return ChoiceOption(title: text, value: text)
    }

    private static func options(_ pairs: [(String, String)]) -> [ChoiceOption] {
        pairs.map { ChoiceOption(title: $0.0, value: $0.1) }
    }

    private static func numberOptions(_ values: [Int], unit: String) -> [ChoiceOption] {
        values.map { ChoiceOption(title: "\($0) \(unit)", value: String($0)) }
    }

    private static func buildChoiceTable() -> [ChoiceKey: [ChoiceOption]] {
        var table: [ChoiceKey: [ChoiceOption]] = [:]
        for key in [ChoiceKey.scheduleStart, .scheduleLunchStart, .scheduleAfternoonStart, .scheduleEnd] {
            table[key] = timeOptions
        }
        table[.interval] = numberOptions([30, 45, 60, 90, 120], unit: "分钟")
        table[.dailyGoalMl] = numberOptions([1500, 1800, 2000, 2500, 3000], unit: "ml")
        table[.cupCapacityMl] = numberOptions([200, 250, 300, 500, 750, 1000], unit: "ml")
        table[.quickAdd] = options([
            ("50, 100, 250, 500（推荐）", "50,100,250,500"),
            ("100, 200, 300, 500", "100,200,300,500"),
            ("100, 250, 500", "100,250,500"),
            ("150, 300, 450", "150,300,450"),
        ])
        table[.snoozeMinutes] = numberOptions([5, 10, 15, 30], unit: "分钟")
        table[.snoozeLimit] = numberOptions([1, 2, 3, 5], unit: "次")
        table[.escalationDelaySeconds] = numberOptions([30, 60, 120, 180], unit: "秒")
        table[.strictDailyCap] = numberOptions([3, 5, 8, 12], unit: "次")
        table[.floatingCardSuppressHours] = numberOptions([1, 2, 6, 24], unit: "小时")
        table[.eyeRestInterval] = numberOptions([15, 20, 30, 45], unit: "分钟")
        table[.eyeRestDuration] = numberOptions([10, 20, 30, 45], unit: "秒")
        table[.standUpInterval] = numberOptions([30, 45, 60, 90], unit: "分钟")
        table[.standUpDuration] = numberOptions([30, 60, 90, 120], unit: "秒")
        table[.strongPopupMinInterval] = numberOptions([20, 30, 45], unit: "分钟")

        let taskOptions = numberOptions([15, 20, 25, 30, 45, 60, 90, 120, 180, 240], unit: "分钟")
        for (taskID, _) in wellnessTaskOrder {
            table[.taskInterval(taskID)] = taskOptions
        }
        return table
    }

    // MARK: - 生命周期

    init(model: AppModel) {
        self.model = model
        self.draft = model.settings
        self.lastLoadedSettings = model.settings
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let frame = NSRect(x: 0, y: 0, width: 760, height: 660)
        view = NSView(frame: frame)
        view.wantsLayer = true
        view.layer?.backgroundColor = SipTheme.Color.surfaceWindow.cgColor

        setupUI()
        reloadFromSettings()
        subscribe()
    }

    // MARK: - 整体布局

    private func setupUI() {
        // 常驻「快速开始」预设条
        let presetBar = buildPresetBar()
        view.addSubview(presetBar)

        // Tab 容器
        let tabView = NSTabView()
        tabView.translatesAutoresizingMaskIntoConstraints = false
        self.tabView = tabView
        view.addSubview(tabView)

        let tabItems: [(String, NSView)] = [
            ("节奏", buildScheduleTab()),
            ("目标", buildGoalTab()),
            ("提醒", buildReminderTab()),
            ("健康提醒", buildWellnessTab()),
            ("数据", buildDataTab()),
            ("通用", buildGeneralTab()),
        ]

        for (title, content) in tabItems {
            let item = NSTabViewItem(identifier: NSUserInterfaceItemIdentifier(title))
            item.label = title
            content.frame = NSRect(x: 0, y: 0, width: 720, height: 560)
            content.autoresizingMask = [.width, .height]
            item.view = content
            tabView.addTabViewItem(item)
        }
        tabView.selectTabViewItem(at: 0)
        // 调试入口：SIPMOMENT_DEBUG_TAB=0..5 启动时直接选中对应 Tab
        if let raw = ProcessInfo.processInfo.environment["SIPMOMENT_DEBUG_TAB"],
           let idx = Int(raw), idx >= 0, idx < tabView.numberOfTabViewItems {
            tabView.selectTabViewItem(at: idx)
        }

        // 分隔线
        let divider = NSView()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.wantsLayer = true
        divider.layer?.backgroundColor = SipTheme.Color.separator.cgColor
        view.addSubview(divider)

        // 底部：保存提示 + 还原 / 保存
        let messageLabel = NSTextField(labelWithString: "")
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.font = SipTheme.Font.caption
        messageLabel.textColor = SipTheme.Color.textSecondary
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.saveMessageLabel = messageLabel

        let revertButton = SipButton.make("还原", style: .secondary, target: self, action: #selector(revertClicked))

        let saveButton = SipButton.make("保存", style: .primary, target: self, action: #selector(saveClicked))
        saveButton.keyEquivalent = "s"
        saveButton.keyEquivalentModifierMask = [.command]
        self.saveButton = saveButton

        let footer = NSStackView(views: [messageLabel, revertButton, saveButton])
        footer.orientation = .horizontal
        footer.alignment = .centerY
        footer.distribution = .fill
        footer.spacing = 8
        footer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(footer)

        NSLayoutConstraint.activate([
            presetBar.topAnchor.constraint(equalTo: view.topAnchor, constant: SipTheme.Space.s3),
            presetBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: SipTheme.Space.s3),
            presetBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -SipTheme.Space.s3),

            tabView.topAnchor.constraint(equalTo: presetBar.bottomAnchor, constant: SipTheme.Space.s3),
            tabView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: SipTheme.Space.s3),
            tabView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -SipTheme.Space.s3),
            tabView.bottomAnchor.constraint(equalTo: divider.topAnchor, constant: -SipTheme.Space.s2),

            divider.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: SipTheme.Space.s3),
            divider.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -SipTheme.Space.s3),
            divider.heightAnchor.constraint(equalToConstant: 1),
            divider.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),

            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: SipTheme.Space.s4),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -SipTheme.Space.s4),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -SipTheme.Space.s3),
            footer.heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    // MARK: - 顶部「快速开始」预设条

    private func buildPresetBar() -> NSView {
        let bar = NSView()
        bar.translatesAutoresizingMaskIntoConstraints = false

        let title = textLabel("快速开始", font: SipTheme.Font.headline, color: SipTheme.Color.textPrimary)
        let subtitle = textLabel(
            "选择预设，自动配置好全部选项",
            font: SipTheme.Font.caption,
            color: SipTheme.Color.textSecondary
        )
        let header = makeStack(orientation: .horizontal, spacing: SipTheme.Space.s2, alignment: .centerY)
        header.addArrangedSubview(title)
        header.addArrangedSubview(subtitle)

        let cards = makeStack(orientation: .horizontal, spacing: SipTheme.Space.s3, alignment: .top)
        cards.distribution = .fillEqually
        for kind in PresetKind.allCases {
            let button = PresetButton(kind: kind, target: self, action: #selector(presetClicked(_:)))
            presetButtons[kind] = button
            cards.addArrangedSubview(button)
        }

        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s2, alignment: .leading)
        stack.addArrangedSubview(header)
        stack.addArrangedSubview(cards)
        bar.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: bar.topAnchor),
            stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            cards.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        return bar
    }

    // MARK: - 通用控件工厂

    private func makeStack(
        orientation: NSUserInterfaceLayoutOrientation,
        spacing: CGFloat,
        alignment: NSLayoutConstraint.Attribute
    ) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = orientation
        stack.alignment = alignment
        stack.distribution = .fill
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func textLabel(
        _ text: String,
        font: NSFont = SipTheme.Font.body,
        color: NSColor = SipTheme.Color.textPrimary
    ) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = font
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    private func sectionHeader(_ title: String) -> NSTextField {
        let label = textLabel(title, font: SipTheme.Font.headline, color: SipTheme.Color.textSecondary)
        return label
    }

    private func makeButton(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.font = SipTheme.Font.body
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    private func makeCheckbox(title: String, kind: ToggleKind) -> NSButton {
        let button = NSButton(checkboxWithTitle: title, target: self, action: #selector(toggleChanged(_:)))
        button.translatesAutoresizingMaskIntoConstraints = false
        button.font = SipTheme.Font.body
        checkboxes[kind] = button
        toggleKinds[ObjectIdentifier(button)] = kind
        return button
    }

    private func makePopup(kind: PopupKind, titles: [String], width: CGFloat) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.font = SipTheme.Font.body
        popup.addItems(withTitles: titles)
        popup.target = self
        popup.action = #selector(popupChanged(_:))
        popup.widthAnchor.constraint(equalToConstant: width).isActive = true
        popupKinds[ObjectIdentifier(popup)] = kind
        return popup
    }

    /// 预设下拉工厂：从 choiceTable 读取候选值，并注册到 choicePopups / choiceKinds。
    private func makeChoicePopup(key: ChoiceKey, width: CGFloat) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.font = SipTheme.Font.body
        popup.addItems(withTitles: (Self.choiceTable[key] ?? []).map(\.title))
        popup.target = self
        popup.action = #selector(popupChanged(_:))
        popup.widthAnchor.constraint(equalToConstant: width).isActive = true
        choicePopups[key] = popup
        choiceKinds[ObjectIdentifier(popup)] = key
        return popup
    }

    /// 选中指定值；若既有持久化值不在预设表内则动态追加，避免改变既有行为。
    private func selectChoice(_ key: ChoiceKey, value: String) {
        guard let popup = choicePopups[key] else { return }
        var options = Self.choiceTable[key] ?? []
        var index = options.firstIndex { $0.value == value }
        if index == nil {
            options.append(ChoiceOption(title: value, value: value))
            Self.choiceTable[key] = options
            popup.addItem(withTitle: value)
            index = options.count - 1
        }
        if let index = index {
            popup.selectItem(at: index)
        }
    }

    /// 表单行：左侧标题（固定宽度 160、右对齐）+ 右侧控件（下方可挂红色错误提示，4pt 间距）。
    private func formRow(_ title: String, control: NSView, key: ChoiceKey? = nil) -> NSStackView {
        let titleLabel = textLabel(title, font: SipTheme.Font.body, color: SipTheme.Color.textSecondary)
        titleLabel.alignment = .right
        titleLabel.widthAnchor.constraint(equalToConstant: 160).isActive = true
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)

        let controlStack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s1, alignment: .leading)
        controlStack.addArrangedSubview(control)

        if let key = key {
            let errorLabel = textLabel("", font: SipTheme.Font.caption, color: SipTheme.Color.danger)
            errorLabel.isHidden = true
            errorLabel.maximumNumberOfLines = 2
            errorLabel.lineBreakMode = .byWordWrapping
            errorLabel.preferredMaxLayoutWidth = 420
            errorLabels[key] = errorLabel
            controlStack.addArrangedSubview(errorLabel)
        }

        let row = makeStack(orientation: .horizontal, spacing: SipTheme.Space.s3, alignment: .top)
        row.addArrangedSubview(titleLabel)
        row.addArrangedSubview(controlStack)
        return row
    }

    /// 分组卡片：surfaceCard + Radius.md + 1px 描边，组标题用 headline。
    private func makeGroupCard(
        _ title: String,
        _ content: [NSView],
        fillWidth: Bool = true,
        spacing: CGFloat = SipTheme.Space.s3
    ) -> NSView {
        let card = NSView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.wantsLayer = true
        card.layer?.cornerRadius = SipTheme.Radius.md
        card.layer?.borderWidth = 1
        card.layer?.backgroundColor = SipTheme.Color.surfaceCard.cgColor
        card.layer?.borderColor = SipTheme.Color.separatorStrong.cgColor

        let stack = makeStack(orientation: .vertical, spacing: spacing, alignment: .leading)
        if !title.isEmpty {
            stack.addArrangedSubview(sectionHeader(title))
        }
        for view in content {
            stack.addArrangedSubview(view)
            if fillWidth {
                view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: SipTheme.Space.s4),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: SipTheme.Space.s4),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -SipTheme.Space.s4),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -SipTheme.Space.s4),
        ])
        return card
    }

    @discardableResult
    private func addGroupCard(
        _ title: String,
        _ content: [NSView],
        to stack: NSStackView,
        fillWidth: Bool = true,
        spacing: CGFloat = SipTheme.Space.s3
    ) -> NSView {
        let card = makeGroupCard(title, content, fillWidth: fillWidth, spacing: spacing)
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return card
    }

    /// 可滚动 Tab 容器：分组卡片置于 surfaceWindow 背景上，窗口缩小时仍可滚动查看。
    private func makeScrollTab(_ content: NSStackView) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = SipTheme.Color.surfaceWindow.cgColor

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let documentView = FlippedDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        content.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(content)
        container.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: container.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),

            content.topAnchor.constraint(equalTo: documentView.topAnchor, constant: SipTheme.Space.s4),
            content.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: SipTheme.Space.s4),
            content.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -SipTheme.Space.s4),
            content.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -SipTheme.Space.s4),
        ])
        return container
    }

    // MARK: - Tab 1：节奏

    private func buildScheduleTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s4, alignment: .leading)

        addGroupCard("工作时段", [
            formRow("上午开始", control: makeChoicePopup(key: .scheduleStart, width: 130), key: .scheduleStart),
            formRow("午休开始", control: makeChoicePopup(key: .scheduleLunchStart, width: 130), key: .scheduleLunchStart),
            formRow("下午开始", control: makeChoicePopup(key: .scheduleAfternoonStart, width: 130), key: .scheduleAfternoonStart),
            formRow("下班", control: makeChoicePopup(key: .scheduleEnd, width: 130), key: .scheduleEnd),
            formRow("饮水间隔", control: makeChoicePopup(key: .interval, width: 130), key: .interval),
        ], to: stack)

        let checkpoints = textLabel("今日检查点数：—", font: SipTheme.Font.subhead)
        let nextCheckpoint = textLabel(
            "下一个检查点：—",
            font: SipTheme.Font.caption,
            color: SipTheme.Color.textSecondary
        )
        self.checkpointsLabel = checkpoints
        self.nextCheckpointLabel = nextCheckpoint
        addGroupCard("今日节奏（只读）", [checkpoints, nextCheckpoint], to: stack, spacing: SipTheme.Space.s2)

        stack.addArrangedSubview(textLabel(
            "时间使用 24 小时制；修改后点击右下角「保存」生效。",
            font: SipTheme.Font.caption,
            color: SipTheme.Color.textSecondary
        ))
        return makeScrollTab(stack)
    }

    // MARK: - Tab 2：目标

    private func buildGoalTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s4, alignment: .leading)

        let markInfo = textLabel("刻度：—", font: SipTheme.Font.caption, color: SipTheme.Color.textSecondary)
        self.markInfoLabel = markInfo

        addGroupCard("每日目标", [
            formRow("每日目标", control: makeChoicePopup(key: .dailyGoalMl, width: 140), key: .dailyGoalMl),
            formRow("杯容量", control: makeChoicePopup(key: .cupCapacityMl, width: 140), key: .cupCapacityMl),
            formRow("刻度（自动）", control: markInfo),
        ], to: stack)

        addGroupCard("快捷按钮", [
            formRow("快捷加水", control: makeChoicePopup(key: .quickAdd, width: 250), key: .quickAdd),
            textLabel(
                "选择一组常用加水量，刻度自动按杯容量 85% 计算。",
                font: SipTheme.Font.caption,
                color: SipTheme.Color.textSecondary
            ),
        ], to: stack, spacing: SipTheme.Space.s2)

        return makeScrollTab(stack)
    }

    // MARK: - Tab 3：提醒

    private func buildReminderTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s3, alignment: .leading)

        let stylePopup = makePopup(kind: .style, titles: ["温和", "严格"], width: 130)
        self.stylePopup = stylePopup

        let soundPopup = makePopup(kind: .sound, titles: soundTitles, width: 120)
        self.soundPopup = soundPopup
        let soundRow = makeStack(orientation: .horizontal, spacing: SipTheme.Space.s3, alignment: .centerY)
        soundRow.addArrangedSubview(makeCheckbox(title: "开启提示音", kind: .soundEnabled))
        soundRow.addArrangedSubview(soundPopup)

        addGroupCard("提醒方式", [
            formRow("提醒风格", control: stylePopup),
            formRow("稍后时长", control: makeChoicePopup(key: .snoozeMinutes, width: 130), key: .snoozeMinutes),
            formRow("", control: makeCheckbox(title: "合并同类提醒", kind: .mergeEnabled)),
            formRow("提示音", control: soundRow),
            formRow("", control: makeCheckbox(title: "启用悬浮卡提醒", kind: .floatingCardEnabled)),
        ], to: stack)

        addGroupCard("护眼提醒", [
            formRow("", control: makeCheckbox(title: "启用护眼提醒", kind: .eyeRestEnabled)),
            formRow("护眼间隔", control: makeChoicePopup(key: .eyeRestInterval, width: 130), key: .eyeRestInterval),
        ], to: stack, spacing: SipTheme.Space.s2)

        addGroupCard("起身提醒", [
            formRow("", control: makeCheckbox(title: "启用起身提醒", kind: .standUpEnabled)),
            formRow("起身间隔", control: makeChoicePopup(key: .standUpInterval, width: 130), key: .standUpInterval),
        ], to: stack, spacing: SipTheme.Space.s2)

        // 高级选项折叠：默认收起，首屏只保留核心项
        let disclosure = NSButton(title: "高级选项", target: self, action: #selector(toggleAdvancedOptions(_:)))
        disclosure.setButtonType(.toggle)
        disclosure.bezelStyle = .roundedDisclosure
        disclosure.state = .off
        disclosure.font = SipTheme.Font.bodyMedium
        disclosure.translatesAutoresizingMaskIntoConstraints = false
        self.advancedDisclosure = disclosure
        stack.addArrangedSubview(disclosure)

        let advancedCard = makeGroupCard("低频与进阶参数", [
            formRow("稍后次数上限", control: makeChoicePopup(key: .snoozeLimit, width: 130), key: .snoozeLimit),
            formRow("升级延迟", control: makeChoicePopup(key: .escalationDelaySeconds, width: 130), key: .escalationDelaySeconds),
            formRow("严格模式日上限", control: makeChoicePopup(key: .strictDailyCap, width: 130), key: .strictDailyCap),
            formRow("悬浮卡静默时长", control: makeChoicePopup(key: .floatingCardSuppressHours, width: 130), key: .floatingCardSuppressHours),
            formRow("护眼时长", control: makeChoicePopup(key: .eyeRestDuration, width: 130), key: .eyeRestDuration),
            formRow("起身时长", control: makeChoicePopup(key: .standUpDuration, width: 130), key: .standUpDuration),
            formRow("", control: makeCheckbox(title: "提前预告（提醒前先轻提示）", kind: .preNoticeEnabled)),
        ], spacing: SipTheme.Space.s3)
        advancedCard.isHidden = true
        self.advancedSection = advancedCard
        stack.addArrangedSubview(advancedCard)
        advancedCard.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        return makeScrollTab(stack)
    }

    @objc private func toggleAdvancedOptions(_ sender: NSButton) {
        // 以 isHidden 为唯一事实源，避免不同 buttonType / bezelStyle 的状态切换差异
        let shouldShow = advancedSection?.isHidden ?? false
        advancedSection?.isHidden = !shouldShow
        sender.state = shouldShow ? .on : .off
    }

    // MARK: - Tab：健康提醒（11 类 + 强弹窗规则）

    private static let wellnessTaskOrder: [(TaskID, String)] = [
        (TaskIDs.water, "喝水 / 补水"),
        (TaskIDs.eyeRest, "护眼远眺"),
        (TaskIDs.standUp, "久坐起身活动"),
        (TaskIDs.stretch, "拉伸与微运动"),
        (TaskIDs.posture, "颈肩姿势 / 人体工学"),
        (TaskIDs.breathing, "呼吸放松 / 减压"),
        (TaskIDs.microBreak, "通用微休息 / 长休息"),
        (TaskIDs.pomodoro, "专注与番茄钟"),
        (TaskIDs.bedtime, "下班 / 作息 / 睡前护眼"),
        (TaskIDs.screenTime, "屏幕使用时间 / 数字健康"),
        (TaskIDs.sunlight, "户外与自然光照"),
    ]

    private static func symbol(for taskID: TaskID) -> String {
        switch taskID {
        case TaskIDs.water: return "drop.fill"
        case TaskIDs.eyeRest: return "eye"
        case TaskIDs.standUp: return "figure.stand"
        case TaskIDs.stretch: return "figure.flexibility"
        case TaskIDs.posture: return "figure.seated.side"
        case TaskIDs.breathing: return "wind"
        case TaskIDs.microBreak: return "cup.and.saucer"
        case TaskIDs.pomodoro: return "timer"
        case TaskIDs.bedtime: return "moon.stars"
        case TaskIDs.screenTime: return "desktopcomputer"
        case TaskIDs.sunlight: return "sun.max"
        default: return "bell"
        }
    }

    private static func tierTint(for tier: ReminderTier) -> NSColor {
        switch tier {
        case .strong: return SipTheme.Color.danger
        case .guided: return SipTheme.Color.warning
        case .gentle: return SipTheme.Color.textSecondary
        }
    }

    private func buildWellnessTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s4, alignment: .leading)

        // 表头说明条
        let hint = NSTextField(wrappingLabelWithString: "强弹窗默认只开喝水 / 护眼 / 起身三类，两次全屏之间至少间隔 20–45 分钟；其余类型可在下方逐项开启并选择间隔。")
        hint.font = SipTheme.Font.caption
        hint.textColor = SipTheme.Color.textSecondary
        hint.maximumNumberOfLines = 2
        hint.translatesAutoresizingMaskIntoConstraints = false
        let hintBox = NSView()
        hintBox.translatesAutoresizingMaskIntoConstraints = false
        hintBox.wantsLayer = true
        hintBox.layer?.cornerRadius = SipTheme.Radius.sm
        hintBox.layer?.backgroundColor = SipTheme.Color.surfaceSunken.cgColor
        hintBox.addSubview(hint)
        NSLayoutConstraint.activate([
            hint.topAnchor.constraint(equalTo: hintBox.topAnchor, constant: SipTheme.Space.s2),
            hint.bottomAnchor.constraint(equalTo: hintBox.bottomAnchor, constant: -SipTheme.Space.s2),
            hint.leadingAnchor.constraint(equalTo: hintBox.leadingAnchor, constant: SipTheme.Space.s3),
            hint.trailingAnchor.constraint(equalTo: hintBox.trailingAnchor, constant: -SipTheme.Space.s3),
        ])

        let silenceButton = SipButton.make("静默 2 小时", style: .secondary, target: self, action: #selector(silenceTwoHoursFromSettings))
        let resumeButton = SipButton.make("恢复静默", style: .ghost, target: self, action: #selector(resumeSilenceFromSettings))
        let silenceRow = makeStack(orientation: .horizontal, spacing: SipTheme.Space.s2, alignment: .centerY)
        silenceRow.addArrangedSubview(silenceButton)
        silenceRow.addArrangedSubview(resumeButton)

        addGroupCard("全屏强弹窗（A 级）", [
            hintBox,
            formRow("", control: makeCheckbox(title: "启用全屏强弹窗（默认只开喝水 / 起身 / 护眼）", kind: .strongPopupsEnabled)),
            formRow("最小间隔", control: makeChoicePopup(key: .strongPopupMinInterval, width: 120), key: .strongPopupMinInterval),
            formRow("", control: makeCheckbox(title: "会议 / 演示时自动抑制", kind: .suppressDuringMeetings)),
            formRow("", control: makeCheckbox(title: "专注时自动抑制（专注会话 / IDE 前台）", kind: .suppressDuringFocus)),
            formRow("一键静默", control: silenceRow),
        ], to: stack)

        let defaults = TaskReminderConfig.defaults()
        var taskRows: [NSView] = []
        for (taskID, name) in Self.wellnessTaskOrder {
            let tier = defaults[taskID]?.tier ?? .gentle

            let row = makeStack(orientation: .horizontal, spacing: SipTheme.Space.s2, alignment: .centerY)

            let icon = SipIcon.make(Self.symbol(for: taskID))
            icon.contentTintColor = tier == .strong ? SipTheme.Color.brand : SipTheme.Color.textSecondary
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            row.addArrangedSubview(icon)

            let nameLabel = textLabel(name, font: SipTheme.Font.body)
            nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(nameLabel)

            row.addArrangedSubview(SipPillView(text: tier.displayName, tint: Self.tierTint(for: tier)))

            if tier == .strong {
                row.addArrangedSubview(SipPillView(text: "全屏", tint: SipTheme.Color.brand))
            }

            row.addArrangedSubview(makeSpacerForRow())

            let intervalPopup = makeChoicePopup(key: .taskInterval(taskID), width: 96)
            intervalPopup.font = SipTheme.Font.subhead
            row.addArrangedSubview(intervalPopup)
            row.addArrangedSubview(textLabel("分钟", font: SipTheme.Font.caption, color: SipTheme.Color.textSecondary))

            let enabled = makeCheckbox(title: "", kind: .taskEnabled(taskID))
            enabled.setAccessibilityLabel("\(name) 启用")
            row.addArrangedSubview(enabled)

            let container = NSView()
            container.translatesAutoresizingMaskIntoConstraints = false
            container.wantsLayer = true
            container.layer?.cornerRadius = SipTheme.Radius.sm
            container.layer?.backgroundColor = SipTheme.Color.surfaceSunken.cgColor
            container.addSubview(row)
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: SipTheme.Space.s3),
                row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -SipTheme.Space.s3),
                row.topAnchor.constraint(equalTo: container.topAnchor),
                row.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                container.heightAnchor.constraint(equalToConstant: 44),
            ])
            wellnessRowContainers[taskID] = container
            taskRows.append(container)
        }

        addGroupCard("提醒类型（11 类，可独立开关与设置间隔）", taskRows, to: stack, spacing: SipTheme.Space.s2)
        return makeScrollTab(stack)
    }

    private func makeSpacerForRow() -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return spacer
    }

    // MARK: - Tab 4：数据

    private func buildDataTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s4, alignment: .leading)

        let histVC = HistoryView(model: model)
        historyController = histVC
        let histView = histVC.view
        histView.translatesAutoresizingMaskIntoConstraints = false
        histView.heightAnchor.constraint(equalToConstant: 360).isActive = true
        addGroupCard("历史记录", [histView], to: stack)

        let exportRow = makeStack(orientation: .horizontal, spacing: 8, alignment: .centerY)
        exportRow.addArrangedSubview(makeButton("导出 JSON", action: #selector(exportJSONClicked)))
        exportRow.addArrangedSubview(makeButton("导出 CSV", action: #selector(exportCSVClicked)))
        exportRow.addArrangedSubview(makeButton("导入 JSON", action: #selector(importJSONClicked)))

        let manageRow = makeStack(orientation: .horizontal, spacing: 8, alignment: .centerY)
        manageRow.addArrangedSubview(makeButton("在 Finder 中显示数据目录", action: #selector(revealDataClicked)))
        manageRow.addArrangedSubview(makeButton("清空全部数据", action: #selector(clearAllDataClicked)))
        manageRow.addArrangedSubview(makeButton("查看隐私说明", action: #selector(openPrivacyClicked)))

        addGroupCard("导入 / 导出", [
            exportRow,
            manageRow,
            textLabel(
                "所有数据仅保存在本机；导出/导入文件由你自行保管。",
                font: SipTheme.Font.caption,
                color: SipTheme.Color.textSecondary
            ),
        ], to: stack, fillWidth: false, spacing: SipTheme.Space.s3)

        return makeScrollTab(stack)
    }

    // MARK: - Tab 5：通用

    private func buildGeneralTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s4, alignment: .leading)

        let launchStatus = textLabel(
            "登录项状态：—",
            font: SipTheme.Font.caption,
            color: SipTheme.Color.textSecondary
        )
        self.launchAtLoginStatusLabel = launchStatus

        let retentionPopup = makePopup(kind: .retention, titles: retentionTitles, width: 120)
        self.retentionPopup = retentionPopup

        let actionRow = makeStack(orientation: .horizontal, spacing: 8, alignment: .centerY)
        actionRow.addArrangedSubview(makeButton("重新打开引导", action: #selector(openOnboardingClicked)))
        actionRow.addArrangedSubview(makeButton("复制诊断信息", action: #selector(copyDiagnosticsClicked)))
        actionRow.addArrangedSubview(makeButton("检查更新", action: #selector(openReleasePageClicked)))

        addGroupCard("通用", [
            formRow("", control: makeCheckbox(title: "显示 Dock 图标", kind: .showDockIcon)),
            formRow("", control: makeCheckbox(title: "登录时启动", kind: .launchAtLogin)),
            formRow("", control: launchStatus),
            formRow("数据保留", control: retentionPopup),
            actionRow,
        ], to: stack, fillWidth: false)

        let notifLabel = textLabel("通知权限：—", font: SipTheme.Font.subhead)
        self.notificationStatusLabel = notifLabel
        let requestButton = makeButton("请求通知权限", action: #selector(requestNotificationClicked))
        let settingsButton = makeButton("去系统设置", action: #selector(openNotificationSettingsClicked))
        self.requestNotificationButton = requestButton
        self.openNotificationSettingsButton = settingsButton
        let notifRow = makeStack(orientation: .horizontal, spacing: 8, alignment: .centerY)
        notifRow.addArrangedSubview(requestButton)
        notifRow.addArrangedSubview(settingsButton)
        addGroupCard("通知权限", [notifLabel, notifRow], to: stack, fillWidth: false, spacing: SipTheme.Space.s2)

        let diagVC = DiagnosticsView(model: model)
        diagnosticsController = diagVC
        let diagView = diagVC.view
        diagView.translatesAutoresizingMaskIntoConstraints = false
        diagView.heightAnchor.constraint(equalToConstant: 480).isActive = true
        addGroupCard("诊断信息", [diagView], to: stack)

        return makeScrollTab(stack)
    }

    // MARK: - 订阅

    private func subscribe() {
        model.progressPublisher
            .sink { [weak self] snapshot in
                self?.updateProgressInfo(snapshot)
            }
            .store(in: &cancellables)

        model.settingsPublisher
            .sink { [weak self] _ in
                guard let self = self else { return }
                // 仅在没有未保存编辑时跟随外部设置刷新
                if self.draft == self.lastLoadedSettings {
                    self.reloadFromSettings()
                }
            }
            .store(in: &cancellables)

        model.launchAtLoginStatusPublisher
            .sink { [weak self] _ in
                self?.updateLaunchAtLoginRow()
            }
            .store(in: &cancellables)

        model.notificationAuthorizationPublisher
            .sink { [weak self] _ in
                self?.updateNotificationRow()
            }
            .store(in: &cancellables)
    }

    // MARK: - 载入 / 刷新控件

    private func reloadFromSettings() {
        var loaded = model.settings
        loaded.goal.markMl = autoMarkMl(for: loaded.goal.cupCapacityMl)
        draft = loaded
        lastLoadedSettings = loaded
        refreshControls()
        revalidate()
    }

    private func currentChoiceValue(_ key: ChoiceKey) -> String {
        switch key {
        case .scheduleStart: return draft.schedule.startHHmm
        case .scheduleLunchStart: return draft.schedule.lunchStartHHmm
        case .scheduleAfternoonStart: return draft.schedule.afternoonStartHHmm
        case .scheduleEnd: return draft.schedule.endHHmm
        case .interval: return String(draft.schedule.intervalMinutes)
        case .dailyGoalMl: return String(draft.goal.dailyGoalMl)
        case .cupCapacityMl: return String(draft.goal.cupCapacityMl)
        case .quickAdd: return draft.goal.quickAddMl.map(String.init).joined(separator: ",")
        case .snoozeMinutes: return String(draft.reminder.snoozeMinutes)
        case .snoozeLimit: return String(draft.reminder.snoozeLimit)
        case .escalationDelaySeconds: return String(draft.reminder.escalationDelaySeconds)
        case .strictDailyCap: return String(draft.reminder.strictDailyCap)
        case .floatingCardSuppressHours: return String(draft.reminder.floatingCardSuppressHours)
        case .eyeRestInterval: return String(draft.reminder.eyeRestIntervalMinutes)
        case .eyeRestDuration: return String(draft.reminder.eyeRestDurationSeconds)
        case .standUpInterval: return String(draft.reminder.standUpIntervalMinutes)
        case .standUpDuration: return String(draft.reminder.standUpDurationSeconds)
        case .strongPopupMinInterval: return String(draft.reminder.strongPopupMinIntervalMinutes)
        case .taskInterval(let taskID):
            return String(draft.reminder.taskConfigs[taskID]?.intervalMinutes ?? 60)
        }
    }

    private func refreshControls() {
        // 全部预设下拉
        for (key, _) in choicePopups {
            selectChoice(key, value: currentChoiceValue(key))
        }
        markInfoLabel?.stringValue = "\(draft.goal.markMl) ml（杯容量 85%）"

        // 复选框
        checkboxes[.showDockIcon]?.state = draft.general.showDockIcon ? .on : .off
        checkboxes[.mergeEnabled]?.state = draft.reminder.mergeEnabled ? .on : .off
        checkboxes[.soundEnabled]?.state = draft.reminder.soundEnabled ? .on : .off
        checkboxes[.floatingCardEnabled]?.state = draft.reminder.floatingCardEnabled ? .on : .off
        checkboxes[.preNoticeEnabled]?.state = draft.reminder.preNoticeEnabled ? .on : .off
        checkboxes[.eyeRestEnabled]?.state = draft.reminder.eyeRestEnabled ? .on : .off
        checkboxes[.standUpEnabled]?.state = draft.reminder.standUpEnabled ? .on : .off

        // v2：健康提醒 Tab
        for (taskID, _) in Self.wellnessTaskOrder {
            let cfg = draft.reminder.taskConfigs[taskID]
            checkboxes[.taskEnabled(taskID)]?.state = (cfg?.enabled ?? false) ? .on : .off
            checkboxes[.taskStrongPopup(taskID)]?.state = draft.reminder.strongPopupTaskIDs.contains(taskID) ? .on : .off
            wellnessRowContainers[taskID]?.alphaValue = (cfg?.enabled ?? false) ? 1.0 : 0.55
        }
        checkboxes[.strongPopupsEnabled]?.state = draft.reminder.strongPopupsEnabled ? .on : .off
        checkboxes[.suppressDuringMeetings]?.state = draft.reminder.suppressDuringMeetings ? .on : .off
        checkboxes[.suppressDuringFocus]?.state = draft.reminder.suppressDuringFocus ? .on : .off

        // 下拉选择
        stylePopup?.selectItem(at: draft.reminder.style == .strict ? 1 : 0)
        soundPopup?.selectItem(at: soundNames.firstIndex(of: draft.reminder.soundName) ?? 0)
        retentionPopup?.selectItem(at: retentionValues.firstIndex(of: draft.general.retentionDays) ?? 0)

        updatePresetHighlight()
        // 只读状态行
        updateProgressInfo(model.progress)
        updateLaunchAtLoginRow()
        updateNotificationRow()
    }

    private func updatePresetHighlight() {
        for (kind, button) in presetButtons {
            var expected = model.settings
            kind.apply(to: &expected)
            expected.goal.markMl = autoMarkMl(for: expected.goal.cupCapacityMl)
            button.isSelected = (draft == expected)
        }
    }

    private func updateProgressInfo(_ snapshot: ProgressSnapshot) {
        checkpointsLabel?.stringValue = "今日检查点数：\(snapshot.checkpointsTotal)"
        if let next = snapshot.nextCheckpoint {
            let hhmm = MinuteOfDay(clamping: next.minuteOfDay(in: Calendar.sipMoment)).hhmm
            var text = "下一个检查点：\(hhmm) · \(next.kind.displayName)"
            if let minutes = snapshot.minutesToNextCheckpoint {
                text += " · 还有 \(minutes) 分钟"
            }
            nextCheckpointLabel?.stringValue = text
        } else {
            nextCheckpointLabel?.stringValue = "下一个检查点：今日没有更多检查点"
        }
    }

    private func updateLaunchAtLoginRow() {
        let status = model.launchAtLoginStatus
        checkboxes[.launchAtLogin]?.state = status.isEnabled ? .on : .off
        launchAtLoginStatusLabel?.stringValue = "登录项状态：\(status.displayName)"
        if status == .requiresApproval {
            launchAtLoginStatusLabel?.textColor = SipTheme.Color.warning
        } else {
            launchAtLoginStatusLabel?.textColor = SipTheme.Color.textSecondary
        }
    }

    private func updateNotificationRow() {
        let auth = model.notificationAuthorization
        notificationStatusLabel?.stringValue = "通知权限：\(auth.displayName)"
        notificationStatusLabel?.textColor = auth.canDeliver ? SipTheme.Color.textSecondary : SipTheme.Color.warning
        let needsAuthorization = !auth.canDeliver
        requestNotificationButton?.isHidden = !needsAuthorization
        openNotificationSettingsButton?.isHidden = !needsAuthorization
    }

    // MARK: - 实时校验

    private func revalidate() {
        let validationErrors = SettingsValidator.validate(draft)
        var errors: [ChoiceKey: String] = [:]
        for (field, message) in validationErrors {
            if let key = ChoiceKey(field: field) {
                errors[key] = message
            }
        }
        if let taskIntervalError = validationErrors[.taskInterval] {
            for (taskID, _) in Self.wellnessTaskOrder {
                errors[.taskInterval(taskID)] = taskIntervalError
            }
        }

        for (key, label) in errorLabels {
            if let message = errors[key] {
                label.stringValue = message
                label.isHidden = false
            } else {
                label.stringValue = ""
                label.isHidden = true
            }
        }
        for (key, popup) in choicePopups {
            popup.contentTintColor = errors[key] != nil ? SipTheme.Color.danger : SipTheme.Color.textPrimary
        }
        saveButton?.isEnabled = errors.isEmpty
    }

    // MARK: - 预设 / 复选框 / 下拉处理

    @objc private func presetClicked(_ sender: NSButton) {
        guard let kind = presetButtons.first(where: { $0.value === sender })?.key else { return }
        var candidate = model.settings
        kind.apply(to: &candidate)
        candidate.goal.markMl = autoMarkMl(for: candidate.goal.cupCapacityMl)
        draft = candidate
        refreshControls()
        revalidate()

        guard model.saveSettings(draft) else {
            revalidate()
            saveMessageLabel?.stringValue = "预设未生效：请稍后重试"
            saveMessageLabel?.textColor = SipTheme.Color.danger
            return
        }
        reloadFromSettings()
        saveMessageLabel?.stringValue = "已应用「\(kind.title)」预设并保存"
        saveMessageLabel?.textColor = SipTheme.Color.textSecondary
    }

    @objc private func toggleChanged(_ sender: NSButton) {
        guard let kind = toggleKinds[ObjectIdentifier(sender)] else { return }
        let isOn = sender.state == .on

        switch kind {
        case .showDockIcon:
            draft.general.showDockIcon = isOn
        case .launchAtLogin:
            // 登录启动不走 draft，直接调用系统服务，并用状态发布者刷新文案
            model.setLaunchAtLogin(isOn)
            draft.general.launchAtLogin = model.launchAtLoginStatus.isEnabled
            updateLaunchAtLoginRow()
            return
        case .mergeEnabled:
            draft.reminder.mergeEnabled = isOn
        case .soundEnabled:
            draft.reminder.soundEnabled = isOn
        case .floatingCardEnabled:
            draft.reminder.floatingCardEnabled = isOn
        case .preNoticeEnabled:
            draft.reminder.preNoticeEnabled = isOn
        case .eyeRestEnabled:
            draft.reminder.eyeRestEnabled = isOn
            if var config = draft.reminder.taskConfigs[TaskIDs.eyeRest] {
                config.enabled = isOn
                draft.reminder.taskConfigs[TaskIDs.eyeRest] = config
            }
        case .standUpEnabled:
            draft.reminder.standUpEnabled = isOn
            if var config = draft.reminder.taskConfigs[TaskIDs.standUp] {
                config.enabled = isOn
                draft.reminder.taskConfigs[TaskIDs.standUp] = config
            }
        case .strongPopupsEnabled:
            draft.reminder.strongPopupsEnabled = isOn
        case .suppressDuringMeetings:
            draft.reminder.suppressDuringMeetings = isOn
        case .suppressDuringFocus:
            draft.reminder.suppressDuringFocus = isOn
        case .taskEnabled(let taskID):
            if var config = draft.reminder.taskConfigs[taskID] {
                config.enabled = isOn
                draft.reminder.taskConfigs[taskID] = config
            }
            if taskID == TaskIDs.eyeRest { draft.reminder.eyeRestEnabled = isOn }
            if taskID == TaskIDs.standUp { draft.reminder.standUpEnabled = isOn }
        case .taskStrongPopup(let taskID):
            if var config = draft.reminder.taskConfigs[taskID] {
                config.strongPopup = isOn
                draft.reminder.taskConfigs[taskID] = config
            }
            if isOn {
                if !draft.reminder.strongPopupTaskIDs.contains(taskID) {
                    draft.reminder.strongPopupTaskIDs.append(taskID)
                }
            } else {
                draft.reminder.strongPopupTaskIDs.removeAll { $0 == taskID }
            }
        }

        updatePresetHighlight()
        revalidate()
    }

    @objc private func popupChanged(_ sender: NSPopUpButton) {
        let oid = ObjectIdentifier(sender)
        if let kind = popupKinds[oid] {
            let index = sender.indexOfSelectedItem
            switch kind {
            case .style:
                draft.reminder.style = index == 1 ? .strict : .gentle
            case .sound:
                if index >= 0 && index < soundNames.count {
                    draft.reminder.soundName = soundNames[index]
                }
            case .retention:
                if index >= 0 && index < retentionValues.count {
                    draft.general.retentionDays = retentionValues[index]
                }
            }
        } else if let key = choiceKinds[oid],
                  let options = Self.choiceTable[key],
                  sender.indexOfSelectedItem >= 0,
                  sender.indexOfSelectedItem < options.count {
            applyChoice(key, value: options[sender.indexOfSelectedItem].value)
        }

        updatePresetHighlight()
        revalidate()
    }

    private func applyChoice(_ key: ChoiceKey, value: String) {
        switch key {
        case .scheduleStart:
            if let minute = MinuteOfDay(hhmm: value) { draft.schedule.startMinute = minute.value }
        case .scheduleLunchStart:
            if let minute = MinuteOfDay(hhmm: value) { draft.schedule.lunchStartMinute = minute.value }
        case .scheduleAfternoonStart:
            if let minute = MinuteOfDay(hhmm: value) { draft.schedule.afternoonStartMinute = minute.value }
        case .scheduleEnd:
            if let minute = MinuteOfDay(hhmm: value) { draft.schedule.endMinute = minute.value }
        case .interval:
            if let v = Int(value) { draft.schedule.intervalMinutes = v }
        case .dailyGoalMl:
            if let v = Int(value) { draft.goal.dailyGoalMl = v }
        case .cupCapacityMl:
            if let v = Int(value) {
                draft.goal.cupCapacityMl = v
                draft.goal.markMl = autoMarkMl(for: v)
                markInfoLabel?.stringValue = "\(draft.goal.markMl) ml（杯容量 85%）"
            }
        case .quickAdd:
            let values = value.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            if !values.isEmpty { draft.goal.quickAddMl = values }
        case .snoozeMinutes:
            if let v = Int(value) { draft.reminder.snoozeMinutes = v }
        case .snoozeLimit:
            if let v = Int(value) { draft.reminder.snoozeLimit = v }
        case .escalationDelaySeconds:
            if let v = Int(value) { draft.reminder.escalationDelaySeconds = v }
        case .strictDailyCap:
            if let v = Int(value) { draft.reminder.strictDailyCap = v }
        case .floatingCardSuppressHours:
            if let v = Int(value) { draft.reminder.floatingCardSuppressHours = v }
        case .eyeRestInterval:
            if let v = Int(value) { draft.reminder.eyeRestIntervalMinutes = v }
        case .eyeRestDuration:
            if let v = Int(value) { draft.reminder.eyeRestDurationSeconds = v }
        case .standUpInterval:
            if let v = Int(value) { draft.reminder.standUpIntervalMinutes = v }
        case .standUpDuration:
            if let v = Int(value) { draft.reminder.standUpDurationSeconds = v }
        case .strongPopupMinInterval:
            if let v = Int(value) { draft.reminder.strongPopupMinIntervalMinutes = v }
        case .taskInterval(let taskID):
            if let v = Int(value), var config = draft.reminder.taskConfigs[taskID] {
                config.intervalMinutes = v
                draft.reminder.taskConfigs[taskID] = config
            }
        }
    }

    // MARK: - 底部按钮

    @objc private func revertClicked() {
        reloadFromSettings()
        model.resetValidationErrors()
        saveMessageLabel?.stringValue = ""
        saveMessageLabel?.textColor = SipTheme.Color.textSecondary
    }

    @objc private func silenceTwoHoursFromSettings() {
        model.silenceAll(hours: 2)
    }

    @objc private func resumeSilenceFromSettings() {
        model.resumeSilence()
    }

    @objc private func saveClicked() {
        // 保存前显式执行校验器，保证 draft 合法（下拉天然合法，无解析错误）
        guard SettingsValidator.validate(draft).isEmpty else {
            revalidate()
            saveMessageLabel?.stringValue = "未保存：请修正标红项"
            saveMessageLabel?.textColor = SipTheme.Color.danger
            return
        }

        if model.saveSettings(draft) {
            reloadFromSettings()
            saveMessageLabel?.stringValue = "已保存"
            saveMessageLabel?.textColor = SipTheme.Color.textSecondary
        } else {
            revalidate()
            saveMessageLabel?.stringValue = "未保存：请修正标红项"
            saveMessageLabel?.textColor = SipTheme.Color.danger
        }
    }

    // MARK: - 数据 Tab 动作

    @objc private func exportJSONClicked() {
        let panel = NSSavePanel()
        panel.title = "导出 JSON"
        panel.nameFieldStringValue = "sipmoment-export.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.exportJSON(to: url, includeEvents: false)
    }

    @objc private func exportCSVClicked() {
        let panel = NSSavePanel()
        panel.title = "导出 CSV"
        panel.nameFieldStringValue = "sipmoment-export.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.exportCSV(to: url)
    }

    @objc private func importJSONClicked() {
        let panel = NSOpenPanel()
        panel.title = "导入 JSON"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.importJSON(from: url)
    }

    @objc private func revealDataClicked() {
        model.revealDatabaseInFinder()
    }

    @objc private func clearAllDataClicked() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确定清空全部本地数据？"
        alert.informativeText = "将删除所有饮水记录、提醒事件与统计摘要，此操作不可撤销。"
        alert.addButton(withTitle: "清空")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.clearAllData()
    }

    @objc private func openPrivacyClicked() {
        model.openPrivacy()
    }

    // MARK: - 通用 Tab 动作

    @objc private func openOnboardingClicked() {
        model.openOnboarding()
    }

    @objc private func copyDiagnosticsClicked() {
        model.copyDiagnostics()
    }

    @objc private func openReleasePageClicked() {
        model.openReleasePage()
    }

    @objc private func requestNotificationClicked() {
        model.requestNotificationAuthorization()
    }

    @objc private func openNotificationSettingsClicked() {
        model.openNotificationSettings()
    }
}

// MARK: - 设置窗口

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {

    private var window: NSWindow?
    private var settingsVC: SettingsView?
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func show() {
        if let window = window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let settingsVC = SettingsView(model: model)
        self.settingsVC = settingsVC
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "饮刻 设置"
        newWindow.contentView = settingsVC.view
        newWindow.contentMinSize = NSSize(width: 680, height: 560)
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        // Esc 关闭设置窗口（收起到后台，不退出程序）
        newWindow.standardWindowButton(.closeButton)?.keyEquivalent = "\u{1b}"
        newWindow.center()
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = newWindow
    }

    func close() {
        window?.close()
    }
}
