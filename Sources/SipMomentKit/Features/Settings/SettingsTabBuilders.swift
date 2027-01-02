import Foundation
import AppKit
import Combine
import UniformTypeIdentifiers

extension SettingsView {

    // MARK: - 通用控件工厂

    func makeStack(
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

    func textLabel(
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
    func selectChoice(_ key: ChoiceKey, value: String) {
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
        let card = ThemeView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.layer?.cornerRadius = SipTheme.Radius.md
        card.layer?.borderWidth = 1
        card.backgroundColor = SipTheme.Color.surfaceCard
        card.borderColor = SipTheme.Color.separatorStrong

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
        let container = ThemeView()
        container.backgroundColor = SipTheme.Color.surfaceWindow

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
        // 走查专用：SIPMOMENT_DEBUG_SCROLL_TO_BOTTOM=1 时初始滚动到底部以核验列表末尾项
        if ProcessInfo.processInfo.environment["SIPMOMENT_DEBUG_SCROLL_TO_BOTTOM"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: max(0, documentView.frame.height - scrollView.contentView.bounds.height)))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        }
        return container
    }

    // MARK: - Tab 1：节奏

    func buildScheduleTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.sectionGap, alignment: .leading)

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

    func buildGoalTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.sectionGap, alignment: .leading)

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
                "快捷加水提供 30 / 50 / 100 ml 三档，主面板、全屏与悬浮卡点击即记录对应容量；精确补录可在主面板使用自定义输入。",
                font: SipTheme.Font.caption,
                color: SipTheme.Color.textSecondary
            ),
        ], to: stack, spacing: SipTheme.Space.s2)

        return makeScrollTab(stack)
    }

    // MARK: - Tab 3：提醒

    func buildReminderTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.sectionGap, alignment: .leading)

        let stylePopup = makePopup(kind: .style, titles: ["温和", "严格"], width: 130)
        self.stylePopup = stylePopup

        let soundPopup = makePopup(kind: .sound, titles: soundTitles, width: 120)
        self.soundPopup = soundPopup
        let soundRow = makeStack(orientation: .horizontal, spacing: SipTheme.Space.s3, alignment: .centerY)
        soundRow.addArrangedSubview(makeCheckbox(title: "开启提示音", kind: .soundEnabled))
        soundRow.addArrangedSubview(soundPopup)

        // 提醒模式：分段选择器（单独提醒 / 汇总弹窗提醒），选中即写入 draft，保存后生效
        let segment = SipSegmentedControl(
            options: ReminderPresentationMode.allCases.map { ($0.displayName, $0.rawValue) },
            selected: draft.reminder.presentationMode.rawValue)
        segment.onSelect = { [weak self] value in
            guard let self, let mode = ReminderPresentationMode(rawValue: value) else { return }
            self.draft.reminder.presentationMode = mode
            self.updatePresetHighlight()
        }
        self.presentationSegment = segment
        let segmentHint = textLabel(
            "单独提醒：每个事项到点各自提醒；汇总弹窗提醒：全部待提醒事项集中到一个弹窗，逐项确认。",
            font: SipTheme.Font.caption,
            color: SipTheme.Color.textSecondary
        )
        segmentHint.maximumNumberOfLines = 2
        segmentHint.lineBreakMode = .byWordWrapping
        segmentHint.preferredMaxLayoutWidth = 420

        addGroupCard("提醒方式", [
            formRow("提醒风格", control: stylePopup),
            formRow("提醒模式", control: segment),
            segmentHint,
            formRow("稍后时长", control: makeChoicePopup(key: .snoozeMinutes, width: 130), key: .snoozeMinutes),
            formRow("", control: makeCheckbox(title: "合并同类提醒", kind: .mergeEnabled)),
            formRow("提示音", control: soundRow),
            formRow("", control: makeCheckbox(title: "启用悬浮卡提醒", kind: .floatingCardEnabled)),
        ], to: stack, spacing: SipTheme.Space.s2)

        addGroupCard("护眼提醒", [
            formRow("", control: makeCheckbox(title: "启用护眼提醒", kind: .eyeRestEnabled)),
            formRow("护眼间隔", control: makeChoicePopup(key: .eyeRestInterval, width: 130), key: .eyeRestInterval),
        ], to: stack, spacing: SipTheme.Space.s2)

        addGroupCard("起身提醒", [
            formRow("", control: makeCheckbox(title: "启用起身提醒", kind: .standUpEnabled)),
            formRow("起身间隔", control: makeChoicePopup(key: .standUpInterval, width: 130), key: .standUpInterval),
        ], to: stack, spacing: SipTheme.Space.s2)

        // 高级选项折叠：默认收起，首屏只保留核心项
        let advancedCard = makeGroupCard("低频与进阶参数", [
            formRow("稍后次数上限", control: makeChoicePopup(key: .snoozeLimit, width: 130), key: .snoozeLimit),
            formRow("升级延迟", control: makeChoicePopup(key: .escalationDelaySeconds, width: 130), key: .escalationDelaySeconds),
            formRow("严格模式日上限", control: makeChoicePopup(key: .strictDailyCap, width: 130), key: .strictDailyCap),
            formRow("悬浮卡静默时长", control: makeChoicePopup(key: .floatingCardSuppressHours, width: 130), key: .floatingCardSuppressHours),
            formRow("护眼时长", control: makeChoicePopup(key: .eyeRestDuration, width: 130), key: .eyeRestDuration),
            formRow("起身时长", control: makeChoicePopup(key: .standUpDuration, width: 130), key: .standUpDuration),
            formRow("", control: makeCheckbox(title: "提前预告（提醒前先轻提示）", kind: .preNoticeEnabled)),
        ], spacing: SipTheme.Space.s3)
        self.advancedSection = advancedCard

        let disclosure = SipDisclosureView(title: "高级选项", content: advancedCard, initiallyExpanded: false)
        self.advancedDisclosure = disclosure
        stack.addArrangedSubview(disclosure)
        disclosure.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        return makeScrollTab(stack)
    }

    // MARK: - Tab：健康提醒（12 类 + 强弹窗规则）

    /// 健康提醒展示顺序（统一由领域目录 `TaskDisplayCatalog` 提供，与统一处理弹窗共用）。
    static var wellnessTaskOrder: [(TaskID, String)] {
        TaskDisplayCatalog.order.map { ($0.taskID, $0.name) }
    }

    static func symbol(for taskID: TaskID) -> String {
        TaskDisplayCatalog.symbol(for: taskID)
    }

    static func tierTint(for tier: ReminderTier) -> NSColor {
        switch tier {
        case .strong: return SipTheme.Color.danger
        case .guided: return SipTheme.Color.warning
        case .gentle: return SipTheme.Color.textSecondary
        }
    }

    func buildWellnessTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.sectionGap, alignment: .leading)

        // 表头说明条
        let hint = NSTextField(wrappingLabelWithString: "每条提醒可独立开启「全屏强弹窗」：开启后到点先发系统通知，未响应再升级为全屏强弹窗；未开启时使用默认提醒方式（系统通知 / 悬浮卡）。v3.3 全局弹窗档期：任意两次全屏弹窗（单项或合并）之间至少间隔「全局弹窗间隔」（默认 30 分钟）；档期内到期的多条提醒会保活并在下一个档期合并为一次聚合弹窗展示，等待档期不会被判未响应。")
        hint.font = SipTheme.Font.caption
        hint.textColor = SipTheme.Color.textSecondary
        hint.maximumNumberOfLines = 3
        hint.translatesAutoresizingMaskIntoConstraints = false
        let hintBox = ThemeView()
        hintBox.translatesAutoresizingMaskIntoConstraints = false
        hintBox.layer?.cornerRadius = SipTheme.Radius.sm
        hintBox.backgroundColor = SipTheme.Color.surfaceSunken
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
            formRow("", control: makeCheckbox(title: "启用全屏强弹窗（总开关）", kind: .strongPopupsEnabled)),
            formRow("同任务最小间隔", control: makeChoicePopup(key: .strongPopupMinInterval, width: 120), key: .strongPopupMinInterval),
            formRow("合并时间窗口", control: makeChoicePopup(key: .mergeWindowMinutes, width: 120), key: .mergeWindowMinutes),
            formRow("单次最多合并", control: makeChoicePopup(key: .mergeMaxItems, width: 120), key: .mergeMaxItems),
            formRow("全局弹窗间隔", control: makeChoicePopup(key: .mergeMinIntervalMinutes, width: 120), key: .mergeMinIntervalMinutes),
            formRow("", control: makeCheckbox(title: "会议 / 演示时自动抑制", kind: .suppressDuringMeetings)),
            formRow("", control: makeCheckbox(title: "专注时自动抑制（专注会话 / IDE 前台）", kind: .suppressDuringFocus)),
            formRow("一键静默", control: silenceRow),
        ], to: stack)

        // v3.0 专注与免打扰：全局注意力预算 + 分级投递 + 定时免打扰（默认关闭，保持既有节奏）
        let focusHint = NSTextField(wrappingLabelWithString: "专注优先策略：为全屏与通知设置全局预算（超出预算自动降级为角标，不丢弃），并在定时免打扰时段全部静默或仅屏蔽全屏。关闭时完全沿用上方既有规则。")
        focusHint.font = SipTheme.Font.caption
        focusHint.textColor = SipTheme.Color.textSecondary
        focusHint.maximumNumberOfLines = 3
        focusHint.translatesAutoresizingMaskIntoConstraints = false
        let focusHintBox = ThemeView()
        focusHintBox.translatesAutoresizingMaskIntoConstraints = false
        focusHintBox.layer?.cornerRadius = SipTheme.Radius.sm
        focusHintBox.backgroundColor = SipTheme.Color.surfaceSunken
        focusHintBox.addSubview(focusHint)
        NSLayoutConstraint.activate([
            focusHint.topAnchor.constraint(equalTo: focusHintBox.topAnchor, constant: SipTheme.Space.s2),
            focusHint.bottomAnchor.constraint(equalTo: focusHintBox.bottomAnchor, constant: -SipTheme.Space.s2),
            focusHint.leadingAnchor.constraint(equalTo: focusHintBox.leadingAnchor, constant: SipTheme.Space.s3),
            focusHint.trailingAnchor.constraint(equalTo: focusHintBox.trailingAnchor, constant: -SipTheme.Space.s3),
        ])
        addGroupCard("专注与免打扰（v3.0）", [
            focusHintBox,
            formRow("", control: makeCheckbox(title: "启用专注优先策略（全局预算 + 定时免打扰 + 分级投递）", kind: .focusPolicyEnabled)),
            formRow("策略预设", control: makeChoicePopup(key: .focusPreset, width: 130)),
            formRow("全屏每日上限", control: makeChoicePopup(key: .focusFullScreenDailyCap, width: 130), key: .focusFullScreenDailyCap),
            formRow("全屏全局冷却", control: makeChoicePopup(key: .focusFullScreenCooldown, width: 130), key: .focusFullScreenCooldown),
            formRow("通知每日上限", control: makeChoicePopup(key: .focusNotificationDailyCap, width: 130), key: .focusNotificationDailyCap),
            formRow("通知最小间隔", control: makeChoicePopup(key: .focusNotificationMinGap, width: 130), key: .focusNotificationMinGap),
            formRow("默认专注时长", control: makeChoicePopup(key: .focusSessionMinutes, width: 130), key: .focusSessionMinutes),
            formRow("", control: makeCheckbox(title: "午间定时免打扰（12:00–13:30）", kind: .lunchDNDEnabled)),
            formRow("午间免打扰模式", control: makeChoicePopup(key: .lunchDNDMode, width: 130)),
        ], to: stack)

        let defaults = TaskReminderConfig.defaults()
        var taskRows: [NSView] = []
        for (taskID, name) in Self.wellnessTaskOrder {
            let tier = defaults[taskID]?.tier ?? .gentle

            // 第一行：图标 + 名称 + 层级 + 当前提醒方式状态胶囊 + 启用开关
            let topRow = makeStack(orientation: .horizontal, spacing: SipTheme.Space.s2, alignment: .centerY)

            let icon = SipIcon.make(Self.symbol(for: taskID))
            icon.contentTintColor = tier == .strong ? SipTheme.Color.brand : SipTheme.Color.textSecondary
            icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
            topRow.addArrangedSubview(icon)

            let nameLabel = textLabel(name, font: SipTheme.Font.body)
            nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
            nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            topRow.addArrangedSubview(nameLabel)

            topRow.addArrangedSubview(SipPillView(text: tier.displayName, tint: Self.tierTint(for: tier)))

            let statusPill = SipPillView(text: "默认提醒", tint: SipTheme.Color.textSecondary)
            statusPill.setAccessibilityLabel("\(name) 当前提醒方式")
            wellnessStrongStatusPills[taskID] = statusPill
            topRow.addArrangedSubview(statusPill)

            topRow.addArrangedSubview(makeSpacerForRow())

            let enabled = makeCheckbox(title: "启用", kind: .taskEnabled(taskID))
            enabled.setAccessibilityLabel("\(name) 启用")
            topRow.addArrangedSubview(enabled)

            // 第二行：提醒间隔 + 单条提醒「全屏强弹窗」开关
            let bottomRow = makeStack(orientation: .horizontal, spacing: SipTheme.Space.s2, alignment: .centerY)
            let indent = NSView()
            indent.translatesAutoresizingMaskIntoConstraints = false
            indent.widthAnchor.constraint(equalToConstant: 26).isActive = true
            bottomRow.addArrangedSubview(indent)
            bottomRow.addArrangedSubview(textLabel("提醒间隔", font: SipTheme.Font.caption, color: SipTheme.Color.textSecondary))

            let intervalPopup = makeChoicePopup(key: .taskInterval(taskID), width: 96)
            intervalPopup.font = SipTheme.Font.subhead
            bottomRow.addArrangedSubview(intervalPopup)
            bottomRow.addArrangedSubview(textLabel("分钟", font: SipTheme.Font.caption, color: SipTheme.Color.textSecondary))

            bottomRow.addArrangedSubview(makeSpacerForRow())

            let strongCheckbox = makeCheckbox(title: "全屏强弹窗", kind: .taskStrongPopup(taskID))
            strongCheckbox.setAccessibilityLabel("\(name) 全屏强弹窗")
            strongCheckbox.toolTip = "开启后该提醒到点会升级为全屏强弹窗；关闭时使用默认提醒方式（系统通知 / 悬浮卡）"
            bottomRow.addArrangedSubview(strongCheckbox)

            let rowStack = makeStack(orientation: .vertical, spacing: SipTheme.Space.s1, alignment: .leading)
            rowStack.addArrangedSubview(topRow)
            rowStack.addArrangedSubview(bottomRow)
            topRow.widthAnchor.constraint(equalTo: rowStack.widthAnchor).isActive = true
            bottomRow.widthAnchor.constraint(equalTo: rowStack.widthAnchor).isActive = true

            let container = ThemeView()
            container.translatesAutoresizingMaskIntoConstraints = false
            container.layer?.cornerRadius = SipTheme.Radius.sm
            container.backgroundColor = SipTheme.Color.surfaceSunken
            container.addSubview(rowStack)
            NSLayoutConstraint.activate([
                rowStack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: SipTheme.Space.s3),
                rowStack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -SipTheme.Space.s3),
                rowStack.topAnchor.constraint(equalTo: container.topAnchor, constant: SipTheme.Space.s2),
                rowStack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -SipTheme.Space.s2),
            ])
            wellnessRowContainers[taskID] = container
            taskRows.append(container)
        }

        addGroupCard("提醒类型（12 类，可独立开关、设置间隔与提醒方式）", taskRows, to: stack, spacing: SipTheme.Space.s2)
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

    func buildDataTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.sectionGap, alignment: .leading)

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

    func buildGeneralTab() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: SipTheme.Space.sectionGap, alignment: .leading)

        let launchStatus = textLabel(
            "登录项状态：—",
            font: SipTheme.Font.caption,
            color: SipTheme.Color.textSecondary
        )
        self.launchAtLoginStatusLabel = launchStatus

        let retentionPopup = makePopup(kind: .retention, titles: retentionTitles, width: 120)
        self.retentionPopup = retentionPopup

        let appearancePopup = makePopup(kind: .appearanceMode, titles: appearanceModes.map(\.displayName), width: 140)
        self.appearancePopup = appearancePopup

        let actionRow = makeStack(orientation: .horizontal, spacing: 8, alignment: .centerY)
        actionRow.addArrangedSubview(makeButton("重新打开引导", action: #selector(openOnboardingClicked)))
        actionRow.addArrangedSubview(makeButton("复制诊断信息", action: #selector(copyDiagnosticsClicked)))
        actionRow.addArrangedSubview(makeButton("检查更新", action: #selector(openReleasePageClicked)))
        let donateBtn = SipButton.make("支持作者", style: .ghost, target: self, action: #selector(openDonateClicked))
        donateBtn.font = SipTheme.Font.caption
        donateBtn.contentTintColor = SipTheme.Color.textTertiary
        actionRow.addArrangedSubview(donateBtn)

        addGroupCard("通用", [
            formRow("", control: makeCheckbox(title: "显示 Dock 图标", kind: .showDockIcon)),
            formRow("", control: makeCheckbox(title: "登录时启动", kind: .launchAtLogin)),
            formRow("", control: launchStatus),
            formRow("外观主题", control: appearancePopup),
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
}
