import Foundation
import AppKit
import Combine
import UniformTypeIdentifiers

/// 纯 AppKit 实现：设置窗口。
@MainActor
final class SettingsView: NSViewController {

    // MARK: - 状态

    let model: AppModel
    var draft: AppSettings
    /// 最近一次从 model.settings 载入控件时的快照，用于判断是否存在未保存编辑。
    var lastLoadedSettings: AppSettings

    var tabView: NSTabView?
    var saveButton: NSButton?
    var saveMessageLabel: NSTextField?

    // 预设下拉注册表（唯一事实源：ChoiceKey → 候选值表 + 控件 + 反向索引）
    static var choiceTable: [ChoiceKey: [ChoiceOption]] = buildChoiceTable()
    var choicePopups: [ChoiceKey: NSPopUpButton] = [:]
    var choiceKinds: [ObjectIdentifier: ChoiceKey] = [:]
    var errorLabels: [ChoiceKey: NSTextField] = [:]

    // 其他控件注册表
    var stylePopup: NSPopUpButton?
    var soundPopup: NSPopUpButton?
    var retentionPopup: NSPopUpButton?
    var popupKinds: [ObjectIdentifier: PopupKind] = [:]
    var presetButtons: [PresetKind: PresetButton] = [:]

    var checkboxes: [ToggleKind: NSButton] = [:]
    var toggleKinds: [ObjectIdentifier: ToggleKind] = [:]
    /// 「提醒模式」分段选择器（单独提醒 / 汇总弹窗提醒）。
    var presentationSegment: SipSegmentedControl?
    /// 健康提醒 Tab 的行容器（关闭时整行降透明度）。
    var wellnessRowContainers: [TaskID: NSView] = [:]
    /// 健康提醒 Tab 每条提醒的「当前提醒方式」状态胶囊（未启用 / 默认提醒 / 全屏强弹窗）。
    var wellnessStrongStatusPills: [TaskID: SipPillView] = [:]

    /// 高级选项折叠区（默认收起）。
    var advancedDisclosure: SipDisclosureView?
    var advancedSection: NSView?

    // 只读信息行
    var checkpointsLabel: NSTextField?
    var nextCheckpointLabel: NSTextField?
    var markInfoLabel: NSTextField?
    var launchAtLoginStatusLabel: NSTextField?
    var notificationStatusLabel: NSTextField?
    var requestNotificationButton: NSButton?
    var openNotificationSettingsButton: NSButton?

    // 嵌入的子视图控制器（强引用，避免控制器被释放后按钮失效）
    var historyController: HistoryView?
    var diagnosticsController: DiagnosticsView?

    var cancellables = Set<AnyCancellable>()

    let soundNames = ["Glass", "Bottle", "Ping", "none"]
    let soundTitles = ["Glass", "Bottle", "Ping", "none"]
    let retentionValues = [0, 365, 730]
    let retentionTitles = ["永久", "365 天", "730 天"]
    let appearanceModes = AppearanceMode.allCases
    var appearancePopup: NSPopUpButton?

    // MARK: - 候选值表

    /// 07:00–22:00 每 30 分钟一档，共 31 档（覆盖默认 08:30/12:00/13:30/18:00）。
    static let timeOptions: [ChoiceOption] = (0..<31).map { index in
        let text = String(format: "%02d:%02d", 7 + index / 2, (index % 2) * 30)
        return ChoiceOption(title: text, value: text)
    }

    private static func numberOptions(_ values: [Int], unit: String) -> [ChoiceOption] {
        values.map { ChoiceOption(title: "\($0) \(unit)", value: String($0)) }
    }

    private static func buildChoiceTable() -> [ChoiceKey: [ChoiceOption]] {
        var table: [ChoiceKey: [ChoiceOption]] = [:]
        for key in [ChoiceKey.scheduleStart, .scheduleLunchStart, .scheduleAfternoonStart, .scheduleEnd] {
            table[key] = timeOptions
        }
        table[.interval] = numberOptions([30, 40, 45, 60, 90, 120], unit: "分钟")
        table[.dailyGoalMl] = numberOptions([1500, 1800, 2000, 2500, 3000], unit: "ml")
        table[.cupCapacityMl] = numberOptions([200, 250, 300, 500, 750, 1000], unit: "ml")
        table[.quickAdd] = [ChoiceOption(title: "30, 50, 100 ml（推荐）", value: "30,50,100")]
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
        table[.mergeWindowMinutes] = numberOptions([30, 60, 90, 120], unit: "分钟")
        table[.mergeMaxItems] = numberOptions([2, 3, 4, 5], unit: "条")
        table[.mergeMinIntervalMinutes] = numberOptions([15, 30, 45, 60], unit: "分钟")
        // v3.0 专注与免打扰
        table[.focusPreset] = FocusPreset.allCases.map { ChoiceOption(title: $0.displayName, value: $0.rawValue) }
        table[.focusFullScreenDailyCap] = [
            ChoiceOption(title: "0 次（禁用全屏）", value: "0"),
            ChoiceOption(title: "2 次", value: "2"),
            ChoiceOption(title: "3 次", value: "3"),
            ChoiceOption(title: "4 次", value: "4"),
            ChoiceOption(title: "5 次", value: "5"),
        ]
        table[.focusFullScreenCooldown] = numberOptions([30, 45, 60, 90], unit: "分钟")
        table[.focusNotificationDailyCap] = numberOptions([6, 8, 12, 16, 24], unit: "条")
        table[.focusNotificationMinGap] = numberOptions([10, 15, 20, 30], unit: "分钟")
        table[.focusSessionMinutes] = numberOptions([25, 40, 50, 90], unit: "分钟")
        table[.lunchDNDMode] = DNDMode.allCases.map { ChoiceOption(title: $0.displayName, value: $0.rawValue) }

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
        // ThemeView：外观切换（系统深浅色 / 手动明亮暗黑）时自动重设固化颜色
        let rootView = ThemeView(frame: frame)
        rootView.backgroundColor = SipTheme.Color.surfaceWindow
        view = rootView

        setupUI()
        reloadFromSettings()
        subscribe()
        // 走查入口：定位并可选展开「高级选项」折叠区，便于核验布局
        if ProcessInfo.processInfo.environment["SIPMOMENT_DEBUG_ADVANCED"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self = self, let disclosure = self.advancedDisclosure else { return }
                if ProcessInfo.processInfo.environment["SIPMOMENT_DEBUG_ADVANCED"] == "1" {
                    disclosure.isExpanded = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    let target = disclosure.isExpanded ? self.advancedSection : disclosure
                    guard let target = target else { return }
                    let frame = target.superview?.convert(target.frame, to: self.view) ?? target.frame
                    disclosure.scrollToVisible(frame)
                }
            }
        }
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
        let divider = ThemeView()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.backgroundColor = SipTheme.Color.separator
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
        case .mergeWindowMinutes: return String(draft.reminder.mergeWindowMinutes)
        case .mergeMaxItems: return String(draft.reminder.mergeMaxItems)
        case .mergeMinIntervalMinutes: return String(draft.reminder.mergeMinIntervalMinutes)
        case .taskInterval(let taskID):
            return String(draft.reminder.taskConfigs[taskID]?.intervalMinutes ?? 30)
        case .focusPreset:
            return draft.reminder.focusPolicy.preset.rawValue
        case .focusFullScreenDailyCap:
            return String(draft.reminder.focusPolicy.fullScreenDailyCap)
        case .focusFullScreenCooldown:
            return String(draft.reminder.focusPolicy.fullScreenCooldownMinutes)
        case .focusNotificationDailyCap:
            return String(draft.reminder.focusPolicy.notificationDailyCap)
        case .focusNotificationMinGap:
            return String(draft.reminder.focusPolicy.notificationMinGapMinutes)
        case .focusSessionMinutes:
            return String(draft.reminder.focusPolicy.focusSessionMinutes)
        case .lunchDNDMode:
            let window = draft.reminder.focusPolicy.dndWindows.first { $0.id == DNDWindow.lunchPresetID }
            return (window?.mode ?? .hard).rawValue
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

        // v2：健康提醒 Tab（逐条提醒可独立开关「全屏强弹窗」）
        for (taskID, _) in Self.wellnessTaskOrder {
            let cfg = draft.reminder.taskConfigs[taskID]
            checkboxes[.taskEnabled(taskID)]?.state = (cfg?.enabled ?? false) ? .on : .off
            checkboxes[.taskStrongPopup(taskID)]?.state = (cfg?.strongPopup ?? false) ? .on : .off
            wellnessRowContainers[taskID]?.alphaValue = (cfg?.enabled ?? false) ? 1.0 : 0.55
        }
        refreshWellnessStrongStatus()
        checkboxes[.strongPopupsEnabled]?.state = draft.reminder.strongPopupsEnabled ? .on : .off
        presentationSegment?.select(value: draft.reminder.presentationMode.rawValue)
        checkboxes[.suppressDuringMeetings]?.state = draft.reminder.suppressDuringMeetings ? .on : .off
        checkboxes[.suppressDuringFocus]?.state = draft.reminder.suppressDuringFocus ? .on : .off
        // v3.0 专注与免打扰
        checkboxes[.focusPolicyEnabled]?.state = draft.reminder.focusPolicy.enabled ? .on : .off
        let hasLunchDND = draft.reminder.focusPolicy.dndWindows.contains { $0.id == DNDWindow.lunchPresetID }
        checkboxes[.lunchDNDEnabled]?.state = hasLunchDND ? .on : .off

        // 下拉选择
        stylePopup?.selectItem(at: draft.reminder.style == .strict ? 1 : 0)
        soundPopup?.selectItem(at: soundNames.firstIndex(of: draft.reminder.soundName) ?? 0)
        retentionPopup?.selectItem(at: retentionValues.firstIndex(of: draft.general.retentionDays) ?? 0)
        appearancePopup?.selectItem(at: appearanceModes.firstIndex(of: draft.general.appearanceMode) ?? 0)

        updatePresetHighlight()
        // 只读状态行
        updateProgressInfo(model.progress)
        updateLaunchAtLoginRow()
        updateNotificationRow()
    }

    /// 刷新每条提醒的状态胶囊：未启用 / 全屏强弹窗 / 默认提醒（含总开关关闭提示）。
    private func refreshWellnessStrongStatus() {
        for (taskID, _) in Self.wellnessTaskOrder {
            let cfg = draft.reminder.taskConfigs[taskID]
            let text: String
            let tint: NSColor
            if !(cfg?.enabled ?? false) {
                text = "未启用"
                tint = SipTheme.Color.textSecondary
            } else if cfg?.strongPopup ?? false {
                if draft.reminder.strongPopupsEnabled {
                    text = "全屏强弹窗"
                    tint = SipTheme.Color.brand
                } else {
                    text = "默认提醒（总开关关）"
                    tint = SipTheme.Color.warning
                }
            } else {
                text = "默认提醒"
                tint = SipTheme.Color.textSecondary
            }
            wellnessStrongStatusPills[taskID]?.update(text: text, tint: tint)
        }
    }

    func updatePresetHighlight() {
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

    @objc func presetClicked(_ sender: NSButton) {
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

    @objc func toggleChanged(_ sender: NSButton) {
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
            markFocusPresetCustom()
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
            markFocusPresetCustom()
        case .focusPolicyEnabled:
            draft.reminder.focusPolicy.enabled = isOn
            markFocusPresetCustom()
        case .lunchDNDEnabled:
            if isOn {
                if !draft.reminder.focusPolicy.dndWindows.contains(where: { $0.id == DNDWindow.lunchPresetID }) {
                    draft.reminder.focusPolicy.dndWindows.insert(.lunchPreset(mode: .hard), at: 0)
                }
            } else {
                draft.reminder.focusPolicy.dndWindows.removeAll { $0.id == DNDWindow.lunchPresetID }
            }
            markFocusPresetCustom()
        }

        refreshWellnessStrongStatus()
        updatePresetHighlight()
        revalidate()
    }

    @objc func popupChanged(_ sender: NSPopUpButton) {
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
            case .appearanceMode:
                if index >= 0 && index < appearanceModes.count {
                    draft.general.appearanceMode = appearanceModes[index]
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
            if let v = Int(value) {
                draft.schedule.intervalMinutes = v
                // 两个饮水间隔入口（节奏 Tab / 健康提醒 Tab）保持同源，避免检查点生成与展示漂移
                if var water = draft.reminder.taskConfigs[TaskIDs.water] {
                    water.intervalMinutes = v
                    draft.reminder.taskConfigs[TaskIDs.water] = water
                }
            }
        case .dailyGoalMl:
            if let v = Int(value) { draft.goal.dailyGoalMl = v }
        case .cupCapacityMl:
            if let v = Int(value) {
                draft.goal.cupCapacityMl = v
                draft.goal.markMl = autoMarkMl(for: v)
                markInfoLabel?.stringValue = "\(draft.goal.markMl) ml（杯容量 85%）"
            }
        case .quickAdd:
            let parsed = value.split(separator: ",")
                .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            draft.goal.quickAddMl = parsed.isEmpty ? ReminderConstants.quickAddAmounts : parsed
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
        case .mergeWindowMinutes:
            if let v = Int(value) { draft.reminder.mergeWindowMinutes = v }
        case .mergeMaxItems:
            if let v = Int(value) { draft.reminder.mergeMaxItems = v }
        case .mergeMinIntervalMinutes:
            if let v = Int(value) { draft.reminder.mergeMinIntervalMinutes = v }
        case .taskInterval(let taskID):
            if let v = Int(value), var config = draft.reminder.taskConfigs[taskID] {
                config.intervalMinutes = v
                draft.reminder.taskConfigs[taskID] = config
                if taskID == TaskIDs.water { draft.schedule.intervalMinutes = v }
            }
        case .focusPreset:
            if let preset = FocusPreset(rawValue: value), preset.isApplicable {
                preset.apply(to: &draft)
                refreshControls()
            }
        case .focusFullScreenDailyCap:
            if let v = Int(value) {
                draft.reminder.focusPolicy.fullScreenDailyCap = v
                markFocusPresetCustom()
            }
        case .focusFullScreenCooldown:
            if let v = Int(value) {
                draft.reminder.focusPolicy.fullScreenCooldownMinutes = v
                markFocusPresetCustom()
            }
        case .focusNotificationDailyCap:
            if let v = Int(value) {
                draft.reminder.focusPolicy.notificationDailyCap = v
                markFocusPresetCustom()
            }
        case .focusNotificationMinGap:
            if let v = Int(value) {
                draft.reminder.focusPolicy.notificationMinGapMinutes = v
                markFocusPresetCustom()
            }
        case .focusSessionMinutes:
            if let v = Int(value) {
                draft.reminder.focusPolicy.focusSessionMinutes = v
                markFocusPresetCustom()
            }
        case .lunchDNDMode:
            if let mode = DNDMode(rawValue: value),
               let index = draft.reminder.focusPolicy.dndWindows.firstIndex(where: { $0.id == DNDWindow.lunchPresetID }) {
                draft.reminder.focusPolicy.dndWindows[index].mode = mode
                markFocusPresetCustom()
            }
        }
    }

    /// 手动改动与专注策略相关的选项后，把「策略预设」下拉同步回「自定义」，
    /// 避免下拉仍显示某个预设而实际配置已偏离（draft 与 UI 不一致）。
    private func markFocusPresetCustom() {
        draft.reminder.focusPolicy.preset = .custom
        selectChoice(.focusPreset, value: FocusPreset.custom.rawValue)
    }

    // MARK: - 底部按钮

    @objc func revertClicked() {
        reloadFromSettings()
        model.resetValidationErrors()
        saveMessageLabel?.stringValue = ""
        saveMessageLabel?.textColor = SipTheme.Color.textSecondary
    }

    @objc func silenceTwoHoursFromSettings() {
        model.silenceAll(hours: 2)
    }

    @objc func resumeSilenceFromSettings() {
        model.resumeSilence()
    }

    @objc func openDonateClicked() {
        model.openDonate()
    }

    @objc func saveClicked() {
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

    @objc func exportJSONClicked() {
        let panel = NSSavePanel()
        panel.title = "导出 JSON"
        panel.nameFieldStringValue = "sipmoment-export.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.exportJSON(to: url, includeEvents: false)
    }

    @objc func exportCSVClicked() {
        let panel = NSSavePanel()
        panel.title = "导出 CSV"
        panel.nameFieldStringValue = "sipmoment-export.csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.exportCSV(to: url)
    }

    @objc func importJSONClicked() {
        let panel = NSOpenPanel()
        panel.title = "导入 JSON"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.importJSON(from: url)
    }

    @objc func revealDataClicked() {
        model.revealDatabaseInFinder()
    }

    @objc func clearAllDataClicked() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确定清空全部本地数据？"
        alert.informativeText = "将删除所有饮水记录、提醒事件与统计摘要，此操作不可撤销。"
        alert.addButton(withTitle: "清空")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.clearAllData()
    }

    @objc func openPrivacyClicked() {
        model.openPrivacy()
    }

    // MARK: - 通用 Tab 动作

    @objc func openOnboardingClicked() {
        model.openOnboarding()
    }

    @objc func copyDiagnosticsClicked() {
        model.copyDiagnostics()
    }

    @objc func openReleasePageClicked() {
        model.openReleasePage()
    }

    @objc func requestNotificationClicked() {
        model.requestNotificationAuthorization()
    }

    @objc func openNotificationSettingsClicked() {
        model.openNotificationSettings()
    }
}
