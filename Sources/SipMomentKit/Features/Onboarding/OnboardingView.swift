import Foundation
import AppKit
import Combine

/// 纯 AppKit 实现：三步引导向导（工作时段 → 目标与杯量 → 提醒风格与通知）。
@MainActor
final class OnboardingView: NSViewController, NSTextFieldDelegate {

    // MARK: - 步骤与校验字段

    private enum Step: Int {
        case schedule = 1
        case goal = 2
        case reminder = 3
    }

    private static let scheduleFields: [SettingsField] = [
        .scheduleStart, .scheduleLunchStart, .scheduleAfternoonStart, .scheduleEnd, .interval
    ]
    private static let goalFields: [SettingsField] = [
        .dailyGoalMl, .cupCapacityMl, .markMl, .quickAdd
    ]

    // MARK: - 状态

    private let model: AppModel
    private let onFinish: () -> Void
    private var draft: AppSettings
    private var currentStep: Step = .schedule

    // 文本输入控件
    private var startField: NSTextField?
    private var lunchField: NSTextField?
    private var afternoonField: NSTextField?
    private var endField: NSTextField?
    private var intervalField: NSTextField?
    private var goalField: NSTextField?
    private var cupField: NSTextField?
    private var markField: NSTextField?
    private var weightField: NSTextField?
    private var weightErrorLabel: NSTextField?

    private var textFields: [SettingsField: NSTextField] = [:]
    private var errorLabels: [SettingsField: NSTextField] = [:]
    private var textFieldKeys: [ObjectIdentifier: SettingsField] = [:]
    private var parseErrors: [SettingsField: String] = [:]

    // 步骤容器
    private var stepViews: [Int: NSView] = [:]

    // 头部 / 底部
    private var stepLabel: NSTextField?
    private var skipStepButton: NSButton?
    private var prevButton: NSButton?
    private var nextButton: NSButton?
    private var doneButton: NSButton?
    private var saveErrorLabel: NSTextField?

    // 第 3 步：提醒风格与通知权限
    private var styleControl: NSSegmentedControl?
    private var notificationStatusLabel: NSTextField?
    private var deniedHintLabel: NSTextField?
    private var requestNotificationButton: NSButton?
    private var openNotificationSettingsButton: NSButton?

    private var cancellables = Set<AnyCancellable>()

    // MARK: - 生命周期

    init(model: AppModel, onFinish: @escaping () -> Void) {
        self.model = model
        self.draft = model.settings
        self.onFinish = onFinish
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let frame = NSRect(x: 0, y: 0, width: 520, height: 460)
        view = NSView(frame: frame)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        setupUI()
        subscribe()
        showStep(.schedule)
    }

    // MARK: - 整体布局

    private func setupUI() {
        // Header
        let title = NSTextField(labelWithString: "饮刻 SipMoment")
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        view.addSubview(title)

        let stepLabel = NSTextField(labelWithString: "1 / 3")
        stepLabel.translatesAutoresizingMaskIntoConstraints = false
        stepLabel.font = NSFont.systemFont(ofSize: 12)
        stepLabel.textColor = NSColor.secondaryLabelColor
        stepLabel.alignment = .right
        self.stepLabel = stepLabel
        view.addSubview(stepLabel)

        let headerDivider = makeDivider()
        view.addSubview(headerDivider)

        // 内容区：三步视图全部建好，用 isHidden 切换
        let contentContainer = NSView()
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentContainer)

        let step1 = buildScheduleStep()
        let step2 = buildGoalStep()
        let step3 = buildReminderStep()
        stepViews = [1: step1, 2: step2, 3: step3]
        for stepView in [step1, step2, step3] {
            contentContainer.addSubview(stepView)
            NSLayoutConstraint.activate([
                stepView.topAnchor.constraint(equalTo: contentContainer.topAnchor, constant: 18),
                stepView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: 24),
                stepView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -24),
                stepView.bottomAnchor.constraint(lessThanOrEqualTo: contentContainer.bottomAnchor, constant: -12),
            ])
        }

        // Footer
        let footerDivider = makeDivider()
        view.addSubview(footerDivider)

        let skipAllButton = NSButton(title: "跳过全部，用默认值", target: self, action: #selector(skipAll))
        skipAllButton.bezelStyle = .inline
        skipAllButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(skipAllButton)

        let skipStepButton = makeButton("跳过此步", action: #selector(skipStep))
        let prevButton = makeButton("上一步", action: #selector(prevClicked))
        let nextButton = makeButton("下一步", action: #selector(nextClicked))
        let doneButton = makeButton("完成", action: #selector(done))
        self.skipStepButton = skipStepButton
        self.prevButton = prevButton
        self.nextButton = nextButton
        self.doneButton = doneButton

        let buttonStack = NSStackView(views: [skipStepButton, prevButton, nextButton, doneButton])
        buttonStack.orientation = .horizontal
        buttonStack.alignment = .centerY
        buttonStack.distribution = .fill
        buttonStack.spacing = 8
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(buttonStack)

        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: view.topAnchor, constant: 16),
            title.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            title.heightAnchor.constraint(equalToConstant: 22),

            stepLabel.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            stepLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            stepLabel.widthAnchor.constraint(equalToConstant: 60),

            headerDivider.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 14),
            headerDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 1),

            contentContainer.topAnchor.constraint(equalTo: headerDivider.bottomAnchor),
            contentContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contentContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contentContainer.bottomAnchor.constraint(equalTo: footerDivider.topAnchor),

            footerDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footerDivider.heightAnchor.constraint(equalToConstant: 1),
            footerDivider.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -52),

            skipAllButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            skipAllButton.centerYAnchor.constraint(equalTo: footerDivider.bottomAnchor, constant: 26),

            buttonStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            buttonStack.centerYAnchor.constraint(equalTo: footerDivider.bottomAnchor, constant: 26),
        ])
    }

    // MARK: - 通用控件工厂

    private func makeDivider() -> NSView {
        let divider = NSView()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        return divider
    }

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

    private func textLabel(_ text: String, size: CGFloat = 13, color: NSColor = .labelColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.systemFont(ofSize: size)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    private func noteLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.systemFont(ofSize: 11)
        label.textColor = NSColor.secondaryLabelColor
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 2
        label.preferredMaxLayoutWidth = 440
        return label
    }

    private func sectionHeader(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        label.textColor = NSColor.secondaryLabelColor
        return label
    }

    private func makeButton(_ title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    private func makeTextField(key: SettingsField, width: CGFloat, placeholder: String = "") -> NSTextField {
        let field = NSTextField()
        field.translatesAutoresizingMaskIntoConstraints = false
        field.font = NSFont.systemFont(ofSize: 13)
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

    /// 表单行：左侧标题（固定宽度右对齐）+ 右侧控件（下方可挂红色错误提示）。
    private func formRow(_ title: String, control: NSView, key: SettingsField? = nil) -> NSStackView {
        let titleLabel = textLabel(title)
        titleLabel.alignment = .right
        titleLabel.widthAnchor.constraint(equalToConstant: 130).isActive = true
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)

        let controlStack = makeStack(orientation: .vertical, spacing: 3, alignment: .leading)
        controlStack.addArrangedSubview(control)

        if let key = key {
            let errorLabel = textLabel("", size: 11, color: .systemRed)
            errorLabel.isHidden = true
            errorLabel.maximumNumberOfLines = 2
            errorLabel.lineBreakMode = .byWordWrapping
            errorLabel.preferredMaxLayoutWidth = 300
            errorLabels[key] = errorLabel
            controlStack.addArrangedSubview(errorLabel)
        }

        let row = makeStack(orientation: .horizontal, spacing: 10, alignment: .top)
        row.addArrangedSubview(titleLabel)
        row.addArrangedSubview(controlStack)
        return row
    }

    // MARK: - 第 1 步：工作时段

    private func buildScheduleStep() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: 10, alignment: .leading)
        stack.addArrangedSubview(sectionHeader("工作时段"))
        stack.addArrangedSubview(noteLabel("时间使用 24 小时制 HH:mm（例如 08:30），四个时间点需依次递增。"))

        startField = makeTextField(key: .scheduleStart, width: 110, placeholder: "08:30")
        lunchField = makeTextField(key: .scheduleLunchStart, width: 110, placeholder: "12:00")
        afternoonField = makeTextField(key: .scheduleAfternoonStart, width: 110, placeholder: "13:30")
        endField = makeTextField(key: .scheduleEnd, width: 110, placeholder: "18:00")
        intervalField = makeTextField(key: .interval, width: 110, placeholder: "60")

        stack.addArrangedSubview(formRow("上午开始", control: startField!, key: .scheduleStart))
        stack.addArrangedSubview(formRow("午休开始", control: lunchField!, key: .scheduleLunchStart))
        stack.addArrangedSubview(formRow("下午开始", control: afternoonField!, key: .scheduleAfternoonStart))
        stack.addArrangedSubview(formRow("下班", control: endField!, key: .scheduleEnd))
        stack.addArrangedSubview(formRow("饮水间隔（分钟）", control: intervalField!, key: .interval))
        stack.addArrangedSubview(noteLabel("饮水间隔需在 15–240 分钟之间。"))
        return stack
    }

    // MARK: - 第 2 步：目标与杯量

    private func buildGoalStep() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: 10, alignment: .leading)
        stack.addArrangedSubview(sectionHeader("目标与杯量"))

        goalField = makeTextField(key: .dailyGoalMl, width: 120)
        cupField = makeTextField(key: .cupCapacityMl, width: 120)
        markField = makeTextField(key: .markMl, width: 120)

        stack.addArrangedSubview(formRow("每日目标（ml）", control: goalField!, key: .dailyGoalMl))
        stack.addArrangedSubview(formRow("杯容量（ml）", control: cupField!, key: .cupCapacityMl))
        let markRow = formRow("刻度（ml）", control: markField!, key: .markMl)
        stack.addArrangedSubview(markRow)
        stack.setCustomSpacing(18, after: markRow)

        stack.addArrangedSubview(sectionHeader("按体重估算（可选）"))

        let weightField = NSTextField()
        weightField.translatesAutoresizingMaskIntoConstraints = false
        weightField.font = NSFont.systemFont(ofSize: 13)
        weightField.isEditable = true
        weightField.isSelectable = true
        weightField.isBezeled = true
        weightField.placeholderString = "60"
        weightField.delegate = self
        weightField.target = self
        weightField.action = #selector(recommendWeight)
        weightField.widthAnchor.constraint(equalToConstant: 80).isActive = true
        self.weightField = weightField

        let recommendButton = makeButton("按体重推荐目标", action: #selector(recommendWeight))

        let weightRow = makeStack(orientation: .horizontal, spacing: 8, alignment: .centerY)
        weightRow.addArrangedSubview(weightField)
        weightRow.addArrangedSubview(recommendButton)

        let weightError = textLabel("", size: 11, color: .systemRed)
        weightError.isHidden = true
        weightError.maximumNumberOfLines = 2
        weightError.lineBreakMode = .byWordWrapping
        weightError.preferredMaxLayoutWidth = 300
        self.weightErrorLabel = weightError

        let weightControl = makeStack(orientation: .vertical, spacing: 4, alignment: .leading)
        weightControl.addArrangedSubview(weightRow)
        weightControl.addArrangedSubview(weightError)
        weightControl.addArrangedSubview(noteLabel("按 33 ml/kg 估算，四舍五入到 10 ml，范围 250–10000 ml；仅为参考，非医疗建议。"))

        stack.addArrangedSubview(formRow("体重 (kg)", control: weightControl))
        return stack
    }

    // MARK: - 第 3 步：提醒风格与通知

    private func buildReminderStep() -> NSView {
        let stack = makeStack(orientation: .vertical, spacing: 10, alignment: .leading)
        stack.addArrangedSubview(sectionHeader("提醒风格"))

        let control = NSSegmentedControl(
            labels: ["温和", "严格"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(styleChanged(_:))
        )
        control.translatesAutoresizingMaskIntoConstraints = false
        control.segmentStyle = .rounded
        control.widthAnchor.constraint(equalToConstant: 180).isActive = true
        self.styleControl = control
        stack.addArrangedSubview(formRow("提醒风格", control: control))

        stack.addArrangedSubview(noteLabel("温和：到点发送系统通知，并在菜单栏角标提示。"))
        let strictNote = noteLabel("严格：到点会遮挡全屏约 10 秒；会议、暂停、锁屏/睡眠时不会触发；可随时在设置中关闭。")
        stack.addArrangedSubview(strictNote)
        stack.setCustomSpacing(18, after: strictNote)

        stack.addArrangedSubview(sectionHeader("通知权限"))

        let status = textLabel("通知权限：—", size: 12)
        self.notificationStatusLabel = status
        stack.addArrangedSubview(status)

        let requestButton = makeButton("请求通知权限", action: #selector(requestNotificationClicked))
        let settingsButton = makeButton("去系统设置", action: #selector(openNotificationSettingsClicked))
        self.requestNotificationButton = requestButton
        self.openNotificationSettingsButton = settingsButton
        let buttonRow = makeStack(orientation: .horizontal, spacing: 8, alignment: .centerY)
        buttonRow.addArrangedSubview(requestButton)
        buttonRow.addArrangedSubview(settingsButton)
        stack.addArrangedSubview(buttonRow)

        let deniedHint = textLabel("已拒绝：将降级为菜单栏角标提醒", size: 11, color: .systemOrange)
        deniedHint.isHidden = true
        self.deniedHintLabel = deniedHint
        stack.addArrangedSubview(deniedHint)

        let saveError = textLabel("", size: 11, color: .systemRed)
        saveError.isHidden = true
        saveError.maximumNumberOfLines = 2
        saveError.lineBreakMode = .byWordWrapping
        saveError.preferredMaxLayoutWidth = 440
        self.saveErrorLabel = saveError
        stack.addArrangedSubview(saveError)

        return stack
    }

    // MARK: - 订阅

    private func subscribe() {
        model.notificationAuthorizationPublisher
            .sink { [weak self] _ in
                self?.updateNotificationRow()
            }
            .store(in: &cancellables)
    }

    // MARK: - 步骤切换与控件刷新

    private func showStep(_ step: Step) {
        currentStep = step
        for (index, stepView) in stepViews {
            stepView.isHidden = index != step.rawValue
        }
        stepLabel?.stringValue = "\(step.rawValue) / 3"
        refreshControls()
        revalidate()
        updateNotificationRow()
    }

    private func refreshControls() {
        startField?.stringValue = draft.schedule.startHHmm
        lunchField?.stringValue = draft.schedule.lunchStartHHmm
        afternoonField?.stringValue = draft.schedule.afternoonStartHHmm
        endField?.stringValue = draft.schedule.endHHmm
        intervalField?.stringValue = String(draft.schedule.intervalMinutes)

        goalField?.stringValue = String(draft.goal.dailyGoalMl)
        cupField?.stringValue = String(draft.goal.cupCapacityMl)
        markField?.stringValue = String(draft.goal.markMl)

        styleControl?.selectedSegment = draft.reminder.style == .strict ? 1 : 0
    }

    private func updateNotificationRow() {
        let auth = model.notificationAuthorization
        notificationStatusLabel?.stringValue = "通知权限：\(auth.displayName)"
        notificationStatusLabel?.textColor = auth.canDeliver ? NSColor.secondaryLabelColor : NSColor.systemOrange
        requestNotificationButton?.isHidden = auth.canDeliver
        let denied = auth == .denied
        deniedHintLabel?.isHidden = !denied
        openNotificationSettingsButton?.isHidden = !denied
    }

    private func updateNavButtons() {
        prevButton?.isHidden = currentStep == .schedule
        nextButton?.isHidden = currentStep == .reminder
        doneButton?.isHidden = currentStep != .reminder

        switch currentStep {
        case .schedule:
            nextButton?.isEnabled = isStepValid(Self.scheduleFields)
        case .goal:
            nextButton?.isEnabled = isStepValid(Self.goalFields)
        case .reminder:
            nextButton?.isEnabled = false
        }

        let onLastStep = currentStep == .reminder
        doneButton?.keyEquivalent = onLastStep ? "\r" : ""
        nextButton?.keyEquivalent = onLastStep ? "" : "\r"
    }

    // MARK: - 实时校验

    private func revalidate() {
        var errors: [SettingsField: String] = SettingsValidator.validate(draft)
        // 解析失败优先展示（此时 draft 仍是旧值）
        for (field, message) in parseErrors {
            errors[field] = message
        }

        for (field, label) in errorLabels {
            if let message = errors[field] {
                label.stringValue = message
                label.isHidden = false
            } else {
                label.stringValue = ""
                label.isHidden = true
            }
        }
        for (field, textField) in textFields {
            textField.textColor = errors[field] != nil ? NSColor.systemRed : NSColor.labelColor
        }
        updateNavButtons()
    }

    private func isStepValid(_ fields: [SettingsField]) -> Bool {
        let errors = SettingsValidator.validate(draft)
        for field in fields {
            if errors[field] != nil || parseErrors[field] != nil { return false }
        }
        return true
    }

    // MARK: - 文本输入处理

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === weightField {
            weightErrorLabel?.isHidden = true
            return
        }
        handleTextChange(for: field)
    }

    @objc private func textFieldAction(_ sender: NSTextField) {
        handleTextChange(for: sender)
    }

    private func handleTextChange(for field: NSTextField) {
        guard let key = textFieldKeys[ObjectIdentifier(field)] else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        switch key {
        case .scheduleStart:
            parseTime(text, key: key) { draft.schedule.startMinute = $0 }
        case .scheduleLunchStart:
            parseTime(text, key: key) { draft.schedule.lunchStartMinute = $0 }
        case .scheduleAfternoonStart:
            parseTime(text, key: key) { draft.schedule.afternoonStartMinute = $0 }
        case .scheduleEnd:
            parseTime(text, key: key) { draft.schedule.endMinute = $0 }
        case .interval:
            parseInt(text, key: key) { draft.schedule.intervalMinutes = $0 }
        case .dailyGoalMl:
            parseInt(text, key: key) { draft.goal.dailyGoalMl = $0 }
        case .cupCapacityMl:
            parseInt(text, key: key) { draft.goal.cupCapacityMl = $0 }
        case .markMl:
            parseInt(text, key: key) { draft.goal.markMl = $0 }
        default:
            break
        }

        revalidate()
    }

    private func parseTime(_ text: String, key: SettingsField, assign: (Int) -> Void) {
        guard let minute = MinuteOfDay(hhmm: text) else {
            parseErrors[key] = "请输入 HH:mm 格式的时间，如 08:30"
            return
        }
        parseErrors.removeValue(forKey: key)
        assign(minute.value)
    }

    private func parseInt(_ text: String, key: SettingsField, assign: (Int) -> Void) {
        guard let value = Int(text) else {
            parseErrors[key] = "请输入整数"
            return
        }
        parseErrors.removeValue(forKey: key)
        assign(value)
    }

    // MARK: - 第 2 步：按体重推荐

    @objc private func recommendWeight() {
        let text = weightField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let kg = Double(text), kg > 0, kg.isFinite else {
            weightErrorLabel?.stringValue = "请输入有效的体重（kg），如 60 或 60.5"
            weightErrorLabel?.isHidden = false
            return
        }
        weightErrorLabel?.stringValue = ""
        weightErrorLabel?.isHidden = true

        let rounded = Int(((kg * 33.0) / 10.0).rounded() * 10.0)
        let clamped = min(10000, max(250, rounded))
        draft.goal.dailyGoalMl = clamped
        goalField?.stringValue = String(clamped)
        parseErrors.removeValue(forKey: .dailyGoalMl)
        revalidate()
    }

    // MARK: - 第 3 步：提醒风格

    @objc private func styleChanged(_ sender: NSSegmentedControl) {
        if sender.selectedSegment == 1 {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "开启严格提醒？"
            alert.informativeText = "到点会遮挡全屏约 10 秒；会议、暂停、锁屏/睡眠时不会触发；可随时在设置中关闭。"
            alert.addButton(withTitle: "开启严格模式")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn {
                draft.reminder.style = .strict
            } else {
                sender.selectedSegment = 0
                draft.reminder.style = .gentle
            }
        } else {
            draft.reminder.style = .gentle
        }
    }

    // MARK: - 通知权限动作

    @objc private func requestNotificationClicked() {
        model.requestNotificationAuthorization()
    }

    @objc private func openNotificationSettingsClicked() {
        model.openNotificationSettings()
    }

    // MARK: - 底部导航

    @objc private func nextClicked() {
        let fields = currentStep == .schedule ? Self.scheduleFields : Self.goalFields
        guard isStepValid(fields) else {
            revalidate()
            return
        }
        switch currentStep {
        case .schedule:
            showStep(.goal)
        case .goal:
            showStep(.reminder)
        case .reminder:
            break
        }
    }

    @objc private func prevClicked() {
        switch currentStep {
        case .schedule:
            break
        case .goal:
            showStep(.schedule)
        case .reminder:
            showStep(.goal)
        }
    }

    /// 不修改本步设置：把本步字段恢复为当前已保存的值（默认值），再进入下一步。
    @objc private func skipStep() {
        switch currentStep {
        case .schedule:
            draft.schedule = model.settings.schedule
            for field in Self.scheduleFields { parseErrors.removeValue(forKey: field) }
            showStep(.goal)
        case .goal:
            draft.goal = model.settings.goal
            for field in Self.goalFields { parseErrors.removeValue(forKey: field) }
            weightField?.stringValue = ""
            weightErrorLabel?.isHidden = true
            showStep(.reminder)
        case .reminder:
            draft.reminder.style = model.settings.reminder.style
            styleControl?.selectedSegment = draft.reminder.style == .strict ? 1 : 0
            finish()
        }
    }

    @objc private func skipAll() {
        var fallback = model.settings
        fallback.general.onboardingCompleted = true
        _ = model.saveSettings(fallback)
        onFinish()
    }

    @objc private func done() {
        finish()
    }

    private func finish() {
        draft.general.onboardingCompleted = true
        if model.saveSettings(draft) {
            saveErrorLabel?.isHidden = true
            onFinish()
        } else {
            revalidate()
            let errors = SettingsValidator.validate(draft)
            if let first = errors.sorted(by: { $0.key.rawValue < $1.key.rawValue }).first {
                saveErrorLabel?.stringValue = "保存失败：\(first.key.displayName)\(first.value)"
            } else {
                saveErrorLabel?.stringValue = "保存失败，请稍后重试"
            }
            saveErrorLabel?.isHidden = false
        }
    }
}

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {

    private var window: NSWindow?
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
        let onboardingView = OnboardingView(model: model) { [weak self] in
            self?.close()
        }
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "饮刻 · 初次设置"
        newWindow.contentView = onboardingView.view
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        newWindow.center()
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = newWindow
    }

    func close() {
        window?.close()
        window = nil
    }
}
