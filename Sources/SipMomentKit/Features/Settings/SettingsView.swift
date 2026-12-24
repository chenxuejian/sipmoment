import Foundation
import AppKit
import Combine
import UniformTypeIdentifiers

// MARK: - 内部辅助类型

/// 文本输入框 / 错误提示的唯一键。除校验器字段外，还包含几个仅需解析校验的数值字段。
private enum ControlKey: Hashable {
    case settings(SettingsField)
    case eyeRestDuration
    case standUpDuration
    case floatingCardSuppressHours
    case taskInterval(TaskID)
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

/// 滚动视图文档视图：flipped 让内容从顶部开始排布。
private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// 纯 AppKit 实现：设置窗口。
@MainActor
final class SettingsView: NSViewController, NSTextFieldDelegate {

    // MARK: - 状态

    private let model: AppModel
    private var draft: AppSettings
    /// 最近一次从 model.settings 载入控件时的快照，用于判断是否存在未保存编辑。
    private var lastLoadedSettings: AppSettings

    private var tabView: NSTabView?
    private var saveButton: NSButton?
    private var saveMessageLabel: NSTextField?

    // 文本控件注册表
    private var textFields: [ControlKey: NSTextField] = [:]
    private var errorLabels: [ControlKey: NSTextField] = [:]
    private var textFieldKeys: [ObjectIdentifier: ControlKey] = [:]
    private var parseErrors: [ControlKey: String] = [:]

    // 其他控件注册表
    private var stylePopup: NSPopUpButton?
    private var soundPopup: NSPopUpButton?
    private var retentionPopup: NSPopUpButton?
    private var popupKinds: [ObjectIdentifier: PopupKind] = [:]

    private var checkboxes: [ToggleKind: NSButton] = [:]
    private var toggleKinds: [ObjectIdentifier: ToggleKind] = [:]
    /// 健康提醒 Tab 的行容器（关闭时整行降透明度）。
    private var wellnessRowContainers: [TaskID: NSView] = [:]

    // 只读信息行
    private var checkpointsLabel: NSTextField?
    private var nextCheckpointLabel: NSTextField?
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
        // 调试入口：SIPMOMENT_DEBUG_TAB=0..4 启动时直接选中对应 Tab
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
            tabView.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            tabView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            tabView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            tabView.bottomAnchor.constraint(equalTo: divider.topAnchor, constant: -8),

            divider.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            divider.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            divider.heightAnchor.constraint(equalToConstant: 1),
            divider.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),

            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
            footer.heightAnchor.constraint(equalToConstant: 28),
        ])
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

    private func textLabel(_ text: String, size: CGFloat = 13, color: NSColor = SipTheme.Color.textPrimary) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = SipTheme.Font.forSize(size)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    private func sectionHeader(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = SipTheme.Font.headline
        label.textColor = SipTheme.Color.textSecondary
        return label
    }

    private func makeButton(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    private func makeTextField(key: ControlKey, width: CGFloat, placeholder: String = "") -> NSTextField {
        let field = NSTextField()
        field.translatesAutoresizingMaskIntoConstraints = false
        field.font = SipTheme.Font.body
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.placeholderString = placeholder
        field.delegate = self
        field.target = self
        field.action = #selector(textFieldAction(_:))
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        textFields[key] = field
        textFieldKeys[ObjectIdentifier(field)] = key
        return field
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

    /// 表单行：左侧标题（固定宽度右对齐）+ 右侧控件（下方可挂红色错误提示）。
    private func formRow(_ title: String, control: NSView, key: ControlKey? = nil) -> NSStackView {
        let titleLabel = textLabel(title, color: SipTheme.Color.textSecondary)
        titleLabel.alignment = .right
        titleLabel.widthAnchor.constraint(equalToConstant: 160).isActive = true
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)

        let controlStack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s1, alignment: .leading)
        controlStack.addArrangedSubview(control)

        if let key = key {
            let errorLabel = textLabel("", size: 11, color: SipTheme.Color.danger)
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

    /// 普通 Tab 容器：内容顶部对齐，内边距 16。
    private func makePlainTab(_ stack: NSStackView) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = SipTheme.Color.surfaceCard.cgColor

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: container.bottomAnchor, constant: -16),
        ])
        return container
    }

    /// 可滚动 Tab 容器：内容放在 flipped 文档视图中，窗口缩小时仍可滚动查看。
    private func makeScrollTab(_ content: NSStackView) -> NSView {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = SipTheme.Color.surfaceCard.cgColor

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

            content.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 16),
            content.leadingAnchor.constraint(equalTo: documentView.leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -16),
            content.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -16),
        ])
        return container
    }

    // MARK: - Tab 1：节奏

    private func buildScheduleTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s3, alignment: .leading)
        stack.addArrangedSubview(sectionHeader("工作时段"))

        stack.addArrangedSubview(formRow(
            "上午开始（HH:mm）",
            control: makeTextField(key: .settings(.scheduleStart), width: 110, placeholder: "08:30"),
            key: .settings(.scheduleStart)
        ))
        stack.addArrangedSubview(formRow(
            "午休开始（HH:mm）",
            control: makeTextField(key: .settings(.scheduleLunchStart), width: 110, placeholder: "12:00"),
            key: .settings(.scheduleLunchStart)
        ))
        stack.addArrangedSubview(formRow(
            "下午开始（HH:mm）",
            control: makeTextField(key: .settings(.scheduleAfternoonStart), width: 110, placeholder: "13:30"),
            key: .settings(.scheduleAfternoonStart)
        ))
        stack.addArrangedSubview(formRow(
            "下班（HH:mm）",
            control: makeTextField(key: .settings(.scheduleEnd), width: 110, placeholder: "18:00"),
            key: .settings(.scheduleEnd)
        ))
        let intervalRow = formRow(
            "饮水间隔（分钟）",
            control: makeTextField(key: .settings(.interval), width: 110),
            key: .settings(.interval)
        )
        stack.addArrangedSubview(intervalRow)
        stack.setCustomSpacing(20, after: intervalRow)

        stack.addArrangedSubview(sectionHeader("今日节奏（只读）"))
        let checkpoints = textLabel("今日检查点数：—", size: 12)
        let nextCheckpoint = textLabel("下一个检查点：—", size: 12, color: SipTheme.Color.textSecondary)
        self.checkpointsLabel = checkpoints
        self.nextCheckpointLabel = nextCheckpoint
        stack.addArrangedSubview(checkpoints)
        stack.addArrangedSubview(nextCheckpoint)

        stack.setCustomSpacing(18, after: nextCheckpoint)
        stack.addArrangedSubview(textLabel(
            "时间使用 24 小时制 HH:mm；修改后点击右下角「保存」生效。",
            size: 11,
            color: SipTheme.Color.textSecondary
        ))

        return makeScrollTab(stack)
    }

    // MARK: - Tab 2：目标

    private func buildGoalTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s3, alignment: .leading)
        stack.addArrangedSubview(sectionHeader("每日目标"))

        stack.addArrangedSubview(formRow(
            "每日目标（ml）",
            control: makeTextField(key: .settings(.dailyGoalMl), width: 120),
            key: .settings(.dailyGoalMl)
        ))
        stack.addArrangedSubview(formRow(
            "杯容量（ml）",
            control: makeTextField(key: .settings(.cupCapacityMl), width: 120),
            key: .settings(.cupCapacityMl)
        ))
        let markRow = formRow(
            "刻度（ml）",
            control: makeTextField(key: .settings(.markMl), width: 120),
            key: .settings(.markMl)
        )
        stack.addArrangedSubview(markRow)
        stack.setCustomSpacing(20, after: markRow)

        stack.addArrangedSubview(sectionHeader("快捷按钮"))
        stack.addArrangedSubview(formRow(
            "快捷按钮数值（逗号分隔）",
            control: makeTextField(key: .settings(.quickAdd), width: 280, placeholder: "50,100,250,500"),
            key: .settings(.quickAdd)
        ))
        stack.addArrangedSubview(textLabel(
            "1–8 个整数，用英文逗号分隔，每个取值 1–2000 ml。",
            size: 11,
            color: SipTheme.Color.textSecondary
        ))

        return makeScrollTab(stack)
    }

    // MARK: - Tab 3：提醒

    private func buildReminderTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s3, alignment: .leading)
        stack.addArrangedSubview(sectionHeader("提醒方式"))

        let stylePopup = makePopup(kind: .style, titles: ["温和", "严格"], width: 130)
        self.stylePopup = stylePopup
        stack.addArrangedSubview(formRow("提醒风格", control: stylePopup))

        stack.addArrangedSubview(formRow(
            "稍后间隔（分钟）",
            control: makeTextField(key: .settings(.snoozeMinutes), width: 110),
            key: .settings(.snoozeMinutes)
        ))
        stack.addArrangedSubview(formRow(
            "稍后次数上限",
            control: makeTextField(key: .settings(.snoozeLimit), width: 110),
            key: .settings(.snoozeLimit)
        ))
        stack.addArrangedSubview(formRow(
            "升级延迟（秒）",
            control: makeTextField(key: .settings(.escalationDelaySeconds), width: 110),
            key: .settings(.escalationDelaySeconds)
        ))
        stack.addArrangedSubview(formRow(
            "严格模式日上限",
            control: makeTextField(key: .settings(.strictDailyCap), width: 110),
            key: .settings(.strictDailyCap)
        ))
        stack.addArrangedSubview(formRow(
            "",
            control: makeCheckbox(title: "合并同类提醒", kind: .mergeEnabled)
        ))

        let soundPopup = makePopup(kind: .sound, titles: soundTitles, width: 120)
        self.soundPopup = soundPopup
        let soundRow = makeStack(orientation: .horizontal, spacing: 12, alignment: .centerY)
        soundRow.addArrangedSubview(makeCheckbox(title: "开启提示音", kind: .soundEnabled))
        soundRow.addArrangedSubview(soundPopup)
        stack.addArrangedSubview(formRow("提示音", control: soundRow))

        stack.addArrangedSubview(formRow(
            "",
            control: makeCheckbox(title: "启用悬浮卡提醒", kind: .floatingCardEnabled)
        ))
        stack.addArrangedSubview(formRow(
            "悬浮卡关闭静默（小时）",
            control: makeTextField(key: .floatingCardSuppressHours, width: 110),
            key: .floatingCardSuppressHours
        ))
        let preNoticeRow = formRow(
            "",
            control: makeCheckbox(title: "提前预告（提醒前先轻提示）", kind: .preNoticeEnabled)
        )
        stack.addArrangedSubview(preNoticeRow)
        stack.setCustomSpacing(20, after: preNoticeRow)

        stack.addArrangedSubview(sectionHeader("护眼提醒"))
        stack.addArrangedSubview(formRow(
            "",
            control: makeCheckbox(title: "启用护眼提醒", kind: .eyeRestEnabled)
        ))
        stack.addArrangedSubview(formRow(
            "护眼间隔（分钟）",
            control: makeTextField(key: .settings(.eyeRestInterval), width: 110),
            key: .settings(.eyeRestInterval)
        ))
        let eyeRestDurationRow = formRow(
            "护眼时长（秒）",
            control: makeTextField(key: .eyeRestDuration, width: 110),
            key: .eyeRestDuration
        )
        stack.addArrangedSubview(eyeRestDurationRow)
        stack.setCustomSpacing(20, after: eyeRestDurationRow)

        stack.addArrangedSubview(sectionHeader("起身提醒"))
        stack.addArrangedSubview(formRow(
            "",
            control: makeCheckbox(title: "启用起身提醒", kind: .standUpEnabled)
        ))
        stack.addArrangedSubview(formRow(
            "起身间隔（分钟）",
            control: makeTextField(key: .settings(.standUpInterval), width: 110),
            key: .settings(.standUpInterval)
        ))
        stack.addArrangedSubview(formRow(
            "起身时长（秒）",
            control: makeTextField(key: .standUpDuration, width: 110),
            key: .standUpDuration
        ))

        return makeScrollTab(stack)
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
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s3, alignment: .leading)

        // 表头说明条
        let hint = NSTextField(wrappingLabelWithString: "强弹窗默认只开喝水 / 护眼 / 起身三类，两次全屏之间至少间隔 20–45 分钟；其余类型可在下方逐项开启并自定义间隔。")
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
        stack.addArrangedSubview(hintBox)
        hintBox.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        stack.addArrangedSubview(sectionHeader("全屏强弹窗（A 级）"))
        stack.addArrangedSubview(formRow(
            "",
            control: makeCheckbox(title: "启用全屏强弹窗（默认只开喝水 / 起身 / 护眼）", kind: .strongPopupsEnabled)
        ))
        stack.addArrangedSubview(formRow(
            "最小间隔（分钟）",
            control: makeTextField(key: .settings(.strongPopupMinInterval), width: 110),
            key: .settings(.strongPopupMinInterval)
        ))
        stack.addArrangedSubview(formRow(
            "",
            control: makeCheckbox(title: "会议 / 演示时自动抑制", kind: .suppressDuringMeetings)
        ))
        stack.addArrangedSubview(formRow(
            "",
            control: makeCheckbox(title: "专注时自动抑制（专注会话 / IDE 前台）", kind: .suppressDuringFocus)
        ))

        let silenceButton = SipButton.make("静默 2 小时", style: .secondary, target: self, action: #selector(silenceTwoHoursFromSettings))
        let resumeButton = SipButton.make("恢复静默", style: .ghost, target: self, action: #selector(resumeSilenceFromSettings))
        let silenceRow = makeStack(orientation: .horizontal, spacing: SipTheme.Space.s2, alignment: .centerY)
        silenceRow.addArrangedSubview(silenceButton)
        silenceRow.addArrangedSubview(resumeButton)
        stack.addArrangedSubview(formRow("一键静默", control: silenceRow))
        stack.setCustomSpacing(SipTheme.Space.s5, after: stack.arrangedSubviews.last!)

        stack.addArrangedSubview(sectionHeader("提醒类型（11 类，可独立开关与设置间隔）"))

        let defaults = TaskReminderConfig.defaults()
        for (taskID, name) in Self.wellnessTaskOrder {
            let tier = defaults[taskID]?.tier ?? .gentle

            let row = makeStack(orientation: .horizontal, spacing: SipTheme.Space.s2, alignment: .centerY)

            let icon = SipIcon.make(Self.symbol(for: taskID))
            icon.contentTintColor = tier == .strong ? SipTheme.Color.brand : SipTheme.Color.textSecondary
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            row.addArrangedSubview(icon)

            let nameLabel = textLabel(name, size: 13)
            nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            row.addArrangedSubview(nameLabel)

            row.addArrangedSubview(SipPillView(text: tier.displayName, tint: Self.tierTint(for: tier)))

            if tier == .strong {
                row.addArrangedSubview(SipPillView(text: "全屏", tint: SipTheme.Color.brand))
            }

            row.addArrangedSubview(makeSpacerForRow())

            let intervalField = makeTextField(key: .taskInterval(taskID), width: 56)
            intervalField.alignment = .right
            intervalField.font = SipTheme.Font.number(13)
            row.addArrangedSubview(intervalField)
            row.addArrangedSubview(textLabel("分钟", size: 11, color: SipTheme.Color.textSecondary))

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
            stack.addArrangedSubview(container)
            container.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            wellnessRowContainers[taskID] = container
        }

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
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s3, alignment: .leading)
        stack.addArrangedSubview(sectionHeader("历史记录"))

        let histVC = HistoryView(model: model)
        historyController = histVC
        let histView = histVC.view
        histView.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(histView)
        histView.heightAnchor.constraint(equalToConstant: 360).isActive = true
        histView.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        stack.addArrangedSubview(sectionHeader("导入 / 导出"))
        let exportRow = makeStack(orientation: .horizontal, spacing: 8, alignment: .centerY)
        exportRow.addArrangedSubview(makeButton("导出 JSON", action: #selector(exportJSONClicked)))
        exportRow.addArrangedSubview(makeButton("导出 CSV", action: #selector(exportCSVClicked)))
        exportRow.addArrangedSubview(makeButton("导入 JSON", action: #selector(importJSONClicked)))
        stack.addArrangedSubview(exportRow)

        let manageRow = makeStack(orientation: .horizontal, spacing: 8, alignment: .centerY)
        manageRow.addArrangedSubview(makeButton("在 Finder 中显示数据目录", action: #selector(revealDataClicked)))
        manageRow.addArrangedSubview(makeButton("清空全部数据", action: #selector(clearAllDataClicked)))
        manageRow.addArrangedSubview(makeButton("查看隐私说明", action: #selector(openPrivacyClicked)))
        stack.addArrangedSubview(manageRow)

        stack.addArrangedSubview(textLabel(
            "所有数据仅保存在本机；导出/导入文件由你自行保管。",
            size: 11,
            color: SipTheme.Color.textSecondary
        ))

        return makeScrollTab(stack)
    }

    // MARK: - Tab 5：通用

    private func buildGeneralTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s3, alignment: .leading)
        stack.addArrangedSubview(sectionHeader("通用"))

        stack.addArrangedSubview(formRow(
            "",
            control: makeCheckbox(title: "显示 Dock 图标", kind: .showDockIcon)
        ))
        stack.addArrangedSubview(formRow(
            "",
            control: makeCheckbox(title: "登录时启动", kind: .launchAtLogin)
        ))
        let launchStatus = textLabel("登录项状态：—", size: 11, color: SipTheme.Color.textSecondary)
        self.launchAtLoginStatusLabel = launchStatus
        stack.addArrangedSubview(formRow("", control: launchStatus))

        let retentionPopup = makePopup(kind: .retention, titles: retentionTitles, width: 120)
        self.retentionPopup = retentionPopup
        stack.addArrangedSubview(formRow("数据保留", control: retentionPopup))

        let actionRow = makeStack(orientation: .horizontal, spacing: 8, alignment: .centerY)
        actionRow.addArrangedSubview(makeButton("重新打开引导", action: #selector(openOnboardingClicked)))
        actionRow.addArrangedSubview(makeButton("复制诊断信息", action: #selector(copyDiagnosticsClicked)))
        actionRow.addArrangedSubview(makeButton("检查更新", action: #selector(openReleasePageClicked)))
        stack.addArrangedSubview(actionRow)
        stack.setCustomSpacing(20, after: actionRow)

        stack.addArrangedSubview(sectionHeader("通知权限"))
        let notifLabel = textLabel("通知权限：—", size: 12)
        self.notificationStatusLabel = notifLabel
        stack.addArrangedSubview(notifLabel)

        let notifRow = makeStack(orientation: .horizontal, spacing: 8, alignment: .centerY)
        let requestButton = makeButton("请求通知权限", action: #selector(requestNotificationClicked))
        let settingsButton = makeButton("去系统设置", action: #selector(openNotificationSettingsClicked))
        self.requestNotificationButton = requestButton
        self.openNotificationSettingsButton = settingsButton
        notifRow.addArrangedSubview(requestButton)
        notifRow.addArrangedSubview(settingsButton)
        stack.addArrangedSubview(notifRow)

        stack.addArrangedSubview(sectionHeader("诊断信息"))
        let diagVC = DiagnosticsView(model: model)
        diagnosticsController = diagVC
        let diagView = diagVC.view
        diagView.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(diagView)
        diagView.heightAnchor.constraint(equalToConstant: 480).isActive = true
        diagView.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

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
                // 仅在没有未保存编辑（含解析中的非法输入）时跟随外部设置刷新
                if self.draft == self.lastLoadedSettings && self.parseErrors.isEmpty {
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
        draft = model.settings
        lastLoadedSettings = model.settings
        parseErrors.removeAll()
        refreshControls()
        revalidate()
    }

    private func refreshControls() {
        // 文本输入框
        textFields[.settings(.scheduleStart)]?.stringValue = draft.schedule.startHHmm
        textFields[.settings(.scheduleLunchStart)]?.stringValue = draft.schedule.lunchStartHHmm
        textFields[.settings(.scheduleAfternoonStart)]?.stringValue = draft.schedule.afternoonStartHHmm
        textFields[.settings(.scheduleEnd)]?.stringValue = draft.schedule.endHHmm
        textFields[.settings(.interval)]?.stringValue = String(draft.schedule.intervalMinutes)

        textFields[.settings(.dailyGoalMl)]?.stringValue = String(draft.goal.dailyGoalMl)
        textFields[.settings(.cupCapacityMl)]?.stringValue = String(draft.goal.cupCapacityMl)
        textFields[.settings(.markMl)]?.stringValue = String(draft.goal.markMl)
        textFields[.settings(.quickAdd)]?.stringValue = draft.goal.quickAddMl.map(String.init).joined(separator: ",")

        textFields[.settings(.snoozeMinutes)]?.stringValue = String(draft.reminder.snoozeMinutes)
        textFields[.settings(.snoozeLimit)]?.stringValue = String(draft.reminder.snoozeLimit)
        textFields[.settings(.escalationDelaySeconds)]?.stringValue = String(draft.reminder.escalationDelaySeconds)
        textFields[.settings(.strictDailyCap)]?.stringValue = String(draft.reminder.strictDailyCap)
        textFields[.floatingCardSuppressHours]?.stringValue = String(draft.reminder.floatingCardSuppressHours)
        textFields[.settings(.eyeRestInterval)]?.stringValue = String(draft.reminder.eyeRestIntervalMinutes)
        textFields[.eyeRestDuration]?.stringValue = String(draft.reminder.eyeRestDurationSeconds)
        textFields[.settings(.standUpInterval)]?.stringValue = String(draft.reminder.standUpIntervalMinutes)
        textFields[.standUpDuration]?.stringValue = String(draft.reminder.standUpDurationSeconds)

        // 复选框
        checkboxes[.showDockIcon]?.state = draft.general.showDockIcon ? .on : .off
        checkboxes[.mergeEnabled]?.state = draft.reminder.mergeEnabled ? .on : .off
        checkboxes[.soundEnabled]?.state = draft.reminder.soundEnabled ? .on : .off
        checkboxes[.floatingCardEnabled]?.state = draft.reminder.floatingCardEnabled ? .on : .off
        checkboxes[.preNoticeEnabled]?.state = draft.reminder.preNoticeEnabled ? .on : .off
        checkboxes[.eyeRestEnabled]?.state = draft.reminder.eyeRestEnabled ? .on : .off
        checkboxes[.standUpEnabled]?.state = draft.reminder.standUpEnabled ? .on : .off

        // v2：健康提醒 Tab
        textFields[.settings(.strongPopupMinInterval)]?.stringValue = String(draft.reminder.strongPopupMinIntervalMinutes)
        for (taskID, _) in Self.wellnessTaskOrder {
            let cfg = draft.reminder.taskConfigs[taskID]
            textFields[.taskInterval(taskID)]?.stringValue = String(cfg?.intervalMinutes ?? 0)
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

        // 只读状态行
        updateProgressInfo(model.progress)
        updateLaunchAtLoginRow()
        updateNotificationRow()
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
        var errors: [ControlKey: String] = [:]
        for (field, message) in SettingsValidator.validate(draft) {
            errors[.settings(field)] = message
        }
        // 解析失败优先展示（此时 draft 尚未更新）
        for (key, message) in parseErrors {
            errors[key] = message
        }
        if let taskIntervalError = errors[.settings(.taskInterval)] {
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
        for (key, field) in textFields {
            field.textColor = errors[key] != nil ? SipTheme.Color.danger : SipTheme.Color.textPrimary
        }
        saveButton?.isEnabled = errors.isEmpty
    }

    // MARK: - 文本输入处理

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        handleTextChange(for: field)
    }

    @objc private func textFieldAction(_ sender: NSTextField) {
        handleTextChange(for: sender)
    }

    private func handleTextChange(for field: NSTextField) {
        guard let key = textFieldKeys[ObjectIdentifier(field)] else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        switch key {
        case .settings(.scheduleStart):
            parseTime(text, key: key) { draft.schedule.startMinute = $0 }
        case .settings(.scheduleLunchStart):
            parseTime(text, key: key) { draft.schedule.lunchStartMinute = $0 }
        case .settings(.scheduleAfternoonStart):
            parseTime(text, key: key) { draft.schedule.afternoonStartMinute = $0 }
        case .settings(.scheduleEnd):
            parseTime(text, key: key) { draft.schedule.endMinute = $0 }
        case .settings(.interval):
            parseInt(text, key: key) { draft.schedule.intervalMinutes = $0 }
        case .settings(.dailyGoalMl):
            parseInt(text, key: key) { draft.goal.dailyGoalMl = $0 }
        case .settings(.cupCapacityMl):
            parseInt(text, key: key) { draft.goal.cupCapacityMl = $0 }
        case .settings(.markMl):
            parseInt(text, key: key) { draft.goal.markMl = $0 }
        case .settings(.quickAdd):
            parseQuickAdd(text, key: key)
        case .settings(.snoozeMinutes):
            parseInt(text, key: key) { draft.reminder.snoozeMinutes = $0 }
        case .settings(.snoozeLimit):
            parseInt(text, key: key) { draft.reminder.snoozeLimit = $0 }
        case .settings(.escalationDelaySeconds):
            parseInt(text, key: key) { draft.reminder.escalationDelaySeconds = $0 }
        case .settings(.strictDailyCap):
            parseInt(text, key: key) { draft.reminder.strictDailyCap = $0 }
        case .settings(.eyeRestInterval):
            parseInt(text, key: key) { draft.reminder.eyeRestIntervalMinutes = $0 }
        case .eyeRestDuration:
            parseInt(text, key: key) { draft.reminder.eyeRestDurationSeconds = $0 }
        case .settings(.standUpInterval):
            parseInt(text, key: key) { draft.reminder.standUpIntervalMinutes = $0 }
        case .standUpDuration:
            parseInt(text, key: key) { draft.reminder.standUpDurationSeconds = $0 }
        case .floatingCardSuppressHours:
            parseInt(text, key: key) { draft.reminder.floatingCardSuppressHours = $0 }
        case .settings(.strongPopupMinInterval):
            parseInt(text, key: key) { draft.reminder.strongPopupMinIntervalMinutes = $0 }
        case .taskInterval(let taskID):
            parseInt(text, key: key) { value in
                guard var config = draft.reminder.taskConfigs[taskID] else { return }
                config.intervalMinutes = value
                draft.reminder.taskConfigs[taskID] = config
            }
        case .settings(.idleThresholdMinutes), .settings(.taskInterval):
            break
        }

        revalidate()
    }

    private func parseTime(_ text: String, key: ControlKey, assign: (Int) -> Void) {
        guard let minute = MinuteOfDay(hhmm: text) else {
            parseErrors[key] = "请输入 HH:mm 格式的时间，如 08:30"
            return
        }
        parseErrors.removeValue(forKey: key)
        assign(minute.value)
    }

    private func parseInt(_ text: String, key: ControlKey, assign: (Int) -> Void) {
        guard let value = Int(text) else {
            parseErrors[key] = "请输入整数"
            return
        }
        parseErrors.removeValue(forKey: key)
        assign(value)
    }

    private func parseQuickAdd(_ text: String, key: ControlKey) {
        let normalized = text.replacingOccurrences(of: "，", with: ",")
        let parts = normalized.split(separator: ",", omittingEmptySubsequences: false)
        var values: [Int] = []
        for part in parts {
            let token = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let value = Int(token) else {
                parseErrors[key] = "请输入逗号分隔的整数，如 50,100,250,500"
                return
            }
            values.append(value)
        }
        guard !values.isEmpty else {
            parseErrors[key] = "请输入逗号分隔的整数，如 50,100,250,500"
            return
        }
        parseErrors.removeValue(forKey: key)
        draft.goal.quickAddMl = values
    }

    // MARK: - 复选框 / 下拉处理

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

        revalidate()
    }

    @objc private func popupChanged(_ sender: NSPopUpButton) {
        guard let kind = popupKinds[ObjectIdentifier(sender)] else { return }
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

        revalidate()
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

    @objc private func saveClicked() {        // 存在解析错误时 draft 仍是旧值，必须拦住，避免把旧值当新值保存
        guard parseErrors.isEmpty else {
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
