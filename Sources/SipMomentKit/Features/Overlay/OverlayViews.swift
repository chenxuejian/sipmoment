import Foundation
import AppKit
import Combine

// MARK: - 类别徽章文案与图标

private extension TaskIDs {
    /// 强弹窗顶部类别徽章的图标与文案（按任务类型）。
    static func overlayBadge(for taskID: TaskID) -> (symbol: String, title: String) {
        switch taskID {
        case water: return ("drop.fill", "饮水提醒")
        case eyeRest: return ("eye.fill", "护眼提醒")
        case standUp: return ("figure.walk", "起身活动")
        case stretch: return ("figure.strengthtraining.traditional", "拉伸放松")
        case posture: return ("person.crop.rectangle", "姿势提醒")
        case breathing: return ("wind", "呼吸放松")
        case microBreak: return ("cup.and.saucer.fill", "微休息")
        case pelvicFloor: return ("heart.fill", "提肛运动")
        case pomodoro: return ("timer", "番茄专注")
        case bedtime: return ("moon.stars.fill", "作息提醒")
        case screenTime: return ("desktopcomputer", "屏幕时间")
        case sunlight: return ("sun.max.fill", "户外活动")
        default: return ("bell.fill", "健康提醒")
        }
    }
}

// MARK: - 严格模式全屏视图

/// 严格模式全屏界面（每屏一个实例，共享同一个 `BreakViewModel`）。
@MainActor
final class FullScreenBreakView: NSView {

    private let viewModel: BreakViewModel
    private var observerToken: UUID?

    private let cardView = NSView()
    private let badgeView = NSView()
    private let badgeIcon = NSImageView()
    private let badgeLabel = NSTextField(labelWithString: "")
    private let summaryLabel = NSTextField(labelWithString: "")
    private let mergedListView = NSView()
    private let mergedStack = NSStackView()
    private let dividerView = NSView()
    private let countdownProgress = OverlayProgressBar()
    private let headlineLabel = NSTextField(wrappingLabelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let countdownLabel = NSTextField(labelWithString: "")
    private let unlockHintLabel = NSTextField(labelWithString: "")
    private let confirmButton = NSButton(title: "", target: nil, action: nil)
    private var quickAddButtons: [NSButton] = []
    private let snoozeButton = NSButton(title: "", target: nil, action: nil)
    private let longPressControl = LongPressSkipControl()
    private let exitButton = NSButton(title: "退出严格模式", target: nil, action: nil)

    init(viewModel: BreakViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        setupUI()
        observerToken = viewModel.addObserver { [weak self] in
            self?.refreshUI()
        }
        refreshUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        guard let token = observerToken else { return }
        let vm = viewModel
        Task { @MainActor in
            vm.removeObserver(token)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopObserving()
        } else if observerToken == nil {
            observerToken = viewModel.addObserver { [weak self] in
                self?.refreshUI()
            }
            refreshUI()
        }
    }

    private func stopObserving() {
        guard let token = observerToken else { return }
        observerToken = nil
        viewModel.removeObserver(token)
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = SipTheme.Color.surfaceOverlay.cgColor

        let request = viewModel.request

        // 标题
        headlineLabel.stringValue = request.headline
        headlineLabel.font = SipTheme.Font.overlayTitle
        headlineLabel.textColor = SipTheme.Color.textOnOverlay
        headlineLabel.alignment = .center
        headlineLabel.maximumNumberOfLines = 0
        headlineLabel.lineBreakMode = .byWordWrapping

        // 说明文字（喝水任务优先展示实时状态行，避免沿用构造提醒时的旧数字）
        detailLabel.stringValue = viewModel.statusText ?? request.detail
        detailLabel.font = SipTheme.Font.overlayDetail
        detailLabel.textColor = SipTheme.Color.textOnOverlaySecondary
        detailLabel.alignment = .center
        detailLabel.maximumNumberOfLines = 0
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.isHidden = request.detail.isEmpty

        // v2.12 聚合列表：顶部摘要「N 项待办」+ 逐项列表（合并组 >1 项时显示）
        if let summary = request.mergedSummaryText {
            summaryLabel.stringValue = summary
            summaryLabel.font = SipTheme.Font.overlayHint
            summaryLabel.textColor = SipTheme.Color.overlayBadgeTint
            summaryLabel.alignment = .center
            summaryLabel.translatesAutoresizingMaskIntoConstraints = false
        } else {
            summaryLabel.isHidden = true
        }

        mergedStack.orientation = .vertical
        mergedStack.alignment = .leading
        mergedStack.spacing = SipTheme.Space.s2
        mergedStack.translatesAutoresizingMaskIntoConstraints = false
        if request.isMerged {
            for item in request.mergedItems {
                let badge = TaskIDs.overlayBadge(for: item.taskID)
                let icon = NSImageView()
                icon.image = NSImage(systemSymbolName: badge.symbol, accessibilityDescription: nil)
                icon.contentTintColor = SipTheme.Color.overlayBadgeTint
                icon.setAccessibilityElement(false)
                icon.translatesAutoresizingMaskIntoConstraints = false
                icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
                icon.heightAnchor.constraint(equalToConstant: 18).isActive = true

                let label = NSTextField(labelWithString: "\(badge.title) · \(item.confirmButtonTitle)")
                label.font = SipTheme.Font.overlayDetail
                label.textColor = SipTheme.Color.textOnOverlay
                label.lineBreakMode = .byTruncatingTail

                let row = NSStackView(views: [icon, label])
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = SipTheme.Space.s3
                row.translatesAutoresizingMaskIntoConstraints = false
                mergedStack.addArrangedSubview(row)
            }
        }
        mergedListView.wantsLayer = true
        mergedListView.layer?.cornerRadius = SipTheme.Radius.md
        mergedListView.translatesAutoresizingMaskIntoConstraints = false
        mergedListView.addSubview(mergedStack)
        mergedListView.isHidden = !request.isMerged

        // 倒计时数字
        countdownLabel.font = SipTheme.Font.overlayDisplay
        countdownLabel.textColor = SipTheme.Color.textOnOverlay
        countdownLabel.alignment = .center

        // 解锁提示
        unlockHintLabel.font = SipTheme.Font.overlayHint
        unlockHintLabel.textColor = SipTheme.Color.textOnOverlaySecondary
        unlockHintLabel.alignment = .center

        // 顶部类别徽章（图标 + 类别文案，品牌色浅底）
        let badge = TaskIDs.overlayBadge(for: request.taskID)
        let badgeSymbol = NSImage(systemSymbolName: badge.symbol, accessibilityDescription: nil)
        badgeIcon.image = badgeSymbol
        badgeIcon.contentTintColor = SipTheme.Color.overlayBadgeTint
        badgeIcon.setAccessibilityElement(false)
        badgeIcon.translatesAutoresizingMaskIntoConstraints = false

        badgeLabel.stringValue = badge.title
        badgeLabel.font = SipTheme.Font.overlayBadge
        badgeLabel.textColor = SipTheme.Color.overlayBadgeTint
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false

        let badgeRow = NSStackView(views: [badgeIcon, badgeLabel])
        badgeRow.orientation = .horizontal
        badgeRow.alignment = .centerY
        badgeRow.spacing = SipTheme.Space.s2
        badgeRow.translatesAutoresizingMaskIntoConstraints = false

        badgeView.wantsLayer = true
        badgeView.layer?.cornerRadius = 20
        badgeView.layer?.masksToBounds = true
        badgeView.translatesAutoresizingMaskIntoConstraints = false
        badgeView.addSubview(badgeRow)

        // 分隔线
        dividerView.wantsLayer = true
        dividerView.translatesAutoresizingMaskIntoConstraints = false

        // 倒计时进度条
        countdownProgress.translatesAutoresizingMaskIntoConstraints = false
        countdownProgress.progress = viewModel.unlockProgress

        let quickOptions = request.resolvedQuickAddMlOptions
        let isQuickAddMode = !quickOptions.isEmpty

        // 确认按钮（非喝水任务：品牌色填充；喝水三档模式下隐藏）
        confirmButton.title = request.isMerged
            ? request.mergedConfirmTitle
            : (request.confirmButtonTitle ?? (request.shouldLogWater
                ? ReminderConstants.quickAddTitle(request.confirmAmountMl)
                : "已完成，继续工作"))
        confirmButton.bezelStyle = .rounded
        confirmButton.controlSize = .large
        confirmButton.bezelColor = SipTheme.Color.brand
        confirmButton.font = SipTheme.Font.overlayButton
        confirmButton.target = self
        confirmButton.action = #selector(confirmAction)
        confirmButton.setAccessibilityLabel(confirmButton.title)
        confirmButton.isHidden = isQuickAddMode

        // 喝水三档容量按钮（主色填充，与主面板 +N ml 文案一致）
        quickAddButtons = quickOptions.map { ml in
            let button = NSButton(title: ReminderConstants.quickAddTitle(ml), target: self, action: #selector(quickAddAction(_:)))
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.bezelColor = SipTheme.Color.brand
            button.font = SipTheme.Font.overlayButton
            button.tag = ml
            button.setAccessibilityLabel(button.title)
            button.heightAnchor.constraint(equalToConstant: 56).isActive = true
            return button
        }
        let quickAddRow = NSStackView(views: quickAddButtons)
        quickAddRow.orientation = .horizontal
        quickAddRow.alignment = .centerY
        quickAddRow.distribution = .fillEqually
        quickAddRow.spacing = SipTheme.Space.s4

        // 稍后按钮（次操作：默认描边）
        snoozeButton.title = request.snoozeButtonTitle ?? "稍后 \(request.snoozeMinutes) 分钟"
        snoozeButton.bezelStyle = .rounded
        snoozeButton.controlSize = .large
        snoozeButton.font = SipTheme.Font.overlayButton
        snoozeButton.target = self
        snoozeButton.action = #selector(snoozeAction)
        snoozeButton.setAccessibilityLabel(snoozeButton.title)

        // 长按跳过
        longPressControl.translatesAutoresizingMaskIntoConstraints = false
        longPressControl.onComplete = { [weak self] in
            self?.viewModel.onSkip?()
        }
        longPressControl.isHidden = !request.allowsLongPressSkip

        // 退出严格模式
        exitButton.bezelStyle = .rounded
        exitButton.controlSize = .regular
        exitButton.font = SipTheme.Font.bodyLarge
        exitButton.target = self
        exitButton.action = #selector(exitStrictMode)
        exitButton.setAccessibilityLabel("退出严格模式")
        exitButton.translatesAutoresizingMaskIntoConstraints = false
        exitButton.isHidden = !request.allowsExitStrictMode

        // 喝水模式：三容量按钮一行 + 稍后一行；非喝水任务：确认 + 稍后同一行（保持原布局）
        let buttonArea: NSView
        if isQuickAddMode {
            let waterStack = NSStackView(views: [quickAddRow, snoozeButton])
            waterStack.orientation = .vertical
            waterStack.alignment = .centerX
            waterStack.spacing = SipTheme.Space.s3
            buttonArea = waterStack
        } else {
            let buttonRow = NSStackView(views: [confirmButton, snoozeButton])
            buttonRow.orientation = .horizontal
            buttonRow.alignment = .centerY
            buttonRow.spacing = SipTheme.Space.s4
            buttonArea = buttonRow
        }

        // 中央卡片内容层级：徽章 → 标题 → 说明 → 聚合摘要/列表 → 分隔线 → 倒计时 → 进度条 → 提示 → 按钮 → 长按
        // 聚合摘要与列表仅在合并模式显示；非合并模式隐藏（NSStackView 会跳过 hidden 子视图的间距）。
        let cardStack = NSStackView(views: [
            badgeView,
            headlineLabel,
            detailLabel,
            summaryLabel,
            mergedListView,
            dividerView,
            countdownLabel,
            countdownProgress,
            unlockHintLabel,
            buttonArea,
            longPressControl
        ])
        cardStack.orientation = .vertical
        cardStack.alignment = .centerX
        cardStack.spacing = SipTheme.Space.s4
        cardStack.setCustomSpacing(SipTheme.Space.s5, after: badgeView)
        cardStack.setCustomSpacing(SipTheme.Space.s3, after: headlineLabel)
        cardStack.setCustomSpacing(SipTheme.Space.overlaySectionGap, after: detailLabel)
        cardStack.setCustomSpacing(SipTheme.Space.s3, after: summaryLabel)
        cardStack.setCustomSpacing(SipTheme.Space.overlaySectionGap, after: mergedListView)
        cardStack.setCustomSpacing(SipTheme.Space.overlaySectionGap, after: dividerView)
        cardStack.setCustomSpacing(SipTheme.Space.s4, after: countdownLabel)
        cardStack.setCustomSpacing(SipTheme.Space.s3, after: countdownProgress)
        cardStack.setCustomSpacing(SipTheme.Space.overlaySectionGap, after: unlockHintLabel)
        cardStack.setCustomSpacing(SipTheme.Space.s5, after: buttonArea)
        cardStack.translatesAutoresizingMaskIntoConstraints = false

        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = SipTheme.Radius.overlayCard
        cardView.layer?.borderWidth = 1
        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(cardStack)

        addSubview(cardView)
        addSubview(exitButton)

        NSLayoutConstraint.activate([
            // 中央卡片：居中，宽度自适应但受屏幕与上限约束
            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: centerYAnchor),
            cardView.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 40),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -40),
            cardView.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 72),
            cardView.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: 40),

            // 卡片内边距
            cardStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: SipTheme.Space.overlayCardPadding),
            cardStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -SipTheme.Space.overlayCardPadding),
            cardStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: SipTheme.Space.overlayCardPadding),
            cardStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -SipTheme.Space.overlayCardPadding),

            // 徽章内边距
            badgeRow.topAnchor.constraint(equalTo: badgeView.topAnchor, constant: 6),
            badgeRow.bottomAnchor.constraint(equalTo: badgeView.bottomAnchor, constant: -6),
            badgeRow.leadingAnchor.constraint(equalTo: badgeView.leadingAnchor, constant: 14),
            badgeRow.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: -14),
            badgeIcon.widthAnchor.constraint(equalToConstant: 18),
            badgeIcon.heightAnchor.constraint(equalToConstant: 18),

            // 聚合列表容器（仅合并模式显示）
            mergedListView.topAnchor.constraint(equalTo: mergedStack.topAnchor, constant: SipTheme.Space.s2),
            mergedListView.bottomAnchor.constraint(equalTo: mergedStack.bottomAnchor, constant: SipTheme.Space.s2),
            mergedListView.leadingAnchor.constraint(equalTo: mergedStack.leadingAnchor, constant: SipTheme.Space.s4),
            mergedListView.trailingAnchor.constraint(equalTo: mergedStack.trailingAnchor, constant: -SipTheme.Space.s4),
            mergedStack.widthAnchor.constraint(lessThanOrEqualToConstant: 520),

            // 分隔线
            dividerView.widthAnchor.constraint(equalToConstant: 360),
            dividerView.heightAnchor.constraint(equalToConstant: 1),

            // 进度条
            countdownProgress.widthAnchor.constraint(equalToConstant: 360),
            countdownProgress.heightAnchor.constraint(equalToConstant: 8),

            // 文本宽度限制
            headlineLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 620),
            detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 580),

            // 按钮尺寸
            confirmButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 220),
            confirmButton.heightAnchor.constraint(equalToConstant: 56),
            quickAddRow.widthAnchor.constraint(equalToConstant: 488),
            snoozeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 190),
            snoozeButton.heightAnchor.constraint(equalToConstant: 56),

            // 长按控件尺寸（longPressControl 仍始终存在，隐不隐藏由 isHidden 控制）
            longPressControl.widthAnchor.constraint(equalToConstant: 360),
            longPressControl.heightAnchor.constraint(equalToConstant: 60),

            // 右上角退出按钮
            exitButton.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            exitButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24)
        ])

        // 所有子视图 wantsLayer 已就绪，统一应用深浅色与卡片/徽章/分隔线配色
        applyOverlayBackground()
    }

    private func refreshUI() {
        if let status = viewModel.statusText {
            detailLabel.stringValue = status
            detailLabel.isHidden = status.isEmpty
        }
        let unlocked = viewModel.isUnlocked
        countdownLabel.isHidden = unlocked
        countdownLabel.stringValue = "\(viewModel.remainingSeconds)"
        countdownProgress.isHidden = unlocked
        countdownProgress.progress = viewModel.unlockProgress
        if !viewModel.request.resolvedQuickAddMlOptions.isEmpty {
            unlockHintLabel.stringValue = unlocked ? "现在可以确认饮水量了" : "（\(viewModel.remainingSeconds) 秒后可确认饮水量）"
        } else {
            unlockHintLabel.stringValue = unlocked ? "现在可以确认了" : "（\(viewModel.remainingSeconds) 秒后可确认）"
        }
        confirmButton.isEnabled = unlocked
        for button in quickAddButtons {
            button.isEnabled = unlocked
        }
        snoozeButton.isEnabled = unlocked
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyOverlayBackground()
    }

    /// 遮罩底色随浅色/深色自动切换；开启「减少透明」时改用不透明纯色。
    private func applyOverlayBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color: NSColor
            if SipTheme.Accessibility.reduceTransparency {
                color = SipTheme.Color.overlayOpaqueBackground
            } else {
                color = SipTheme.Color.surfaceOverlay
            }
            layer?.backgroundColor = color.cgColor

            // 中央卡片、徽章与分隔线同步深浅色
            cardView.layer?.backgroundColor = SipTheme.Color.overlayCardFill.cgColor
            cardView.layer?.borderColor = SipTheme.Color.overlayCardStroke.cgColor
            if let layer = cardView.layer {
                SipTheme.Shadow.apply(SipTheme.Shadow.overlayCard, to: layer)
            }
            badgeView.layer?.backgroundColor = SipTheme.Color.overlayBadgeFill.cgColor
            badgeIcon.contentTintColor = SipTheme.Color.overlayBadgeTint
            badgeLabel.textColor = SipTheme.Color.overlayBadgeTint
            dividerView.layer?.backgroundColor = SipTheme.Color.overlayDivider.cgColor
        }
    }

    @objc private func confirmAction() {
        // 聚合模式：一次回调全部检查点，由 AppModel 逐个派发 userLogged；
        // 单项模式：保持原有 onConfirm 回调。
        if viewModel.request.isMerged {
            viewModel.onCompleteAll?(viewModel.request.mergedItems.map(\.checkpointID))
        } else {
            viewModel.onConfirm?()
        }
    }

    @objc private func quickAddAction(_ sender: NSButton) {
        guard viewModel.isUnlocked else { return }
        viewModel.onQuickLog?(sender.tag)
    }

    @objc private func snoozeAction() {
        viewModel.onSnooze?()
    }

    @objc private func exitStrictMode() {
        viewModel.onExitStrictMode?()
    }
}

// MARK: - 悬浮卡视图

/// 悬浮卡（不抢焦点由窗口层保证）：倒计时刷新，到 0 自动关闭。
@MainActor
final class FloatingCardView: NSView {

    private let delivery: Delivery
    private let autoDismissAfter: TimeInterval
    private var remainingSeconds: Int
    private var totalSeconds: Int
    private var dismissTask: Task<Void, Never>?
    private var didClose = false

    private let onLog: (Int) -> Void
    private let onSnooze: (Int) -> Void
    private let onClose: () -> Void

    private let infoLabel = NSTextField(labelWithString: "")
    private let countdownLabel = NSTextField(labelWithString: "")
    private let progressIndicator = NSProgressIndicator()

    init(delivery: Delivery,
         autoDismissAfter: TimeInterval,
         onLog: @escaping (Int) -> Void,
         onSnooze: @escaping (Int) -> Void,
         onClose: @escaping () -> Void) {
        self.delivery = delivery
        self.autoDismissAfter = autoDismissAfter
        let seconds = max(0, Int(autoDismissAfter.rounded(.up)))
        self.remainingSeconds = seconds
        self.totalSeconds = max(1, seconds)
        self.onLog = onLog
        self.onSnooze = onSnooze
        self.onClose = onClose
        super.init(frame: .zero)
        setupUI()
        updateCountdownUI()
        startDismissTimer()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        dismissTask?.cancel()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = SipTheme.Radius.lg
        layer?.backgroundColor = SipTheme.Color.surfaceElevated.cgColor
        if let layer = layer {
            SipTheme.Shadow.apply(SipTheme.Shadow.float, to: layer)
        }

        let headline = NSTextField(labelWithString: "该补水了")
        headline.font = SipTheme.Font.floatingTitle
        headline.textColor = SipTheme.Color.textPrimary
        headline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headline)

        let closeBtn = NSButton(title: "×", target: self, action: #selector(closeAction))
        closeBtn.bezelStyle = .smallSquare
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        closeBtn.setAccessibilityLabel("关闭")
        addSubview(closeBtn)

        let body = NSTextField(labelWithString: delivery.body)
        body.font = SipTheme.Font.floatingBody
        body.textColor = SipTheme.Color.textSecondary
        body.maximumNumberOfLines = 2
        body.usesSingleLineMode = false
        body.lineBreakMode = .byTruncatingTail
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)

        let shortfall = delivery.shortfallMl.map { "还差 \($0) ml" }
        infoLabel.stringValue = shortfall ?? delivery.title
        infoLabel.font = SipTheme.Font.floatingInfo
        infoLabel.textColor = SipTheme.Color.textPrimary
        infoLabel.lineBreakMode = .byTruncatingTail
        infoLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(infoLabel)

        // 喝水任务显示三档容量按钮（与主面板、全屏强弹窗文案逐字一致）；非喝水任务仅保留稍后按钮，不出现 250
        let isWater = delivery.taskID == TaskIDs.water
        var constraints: [NSLayoutConstraint] = []
        let snoozeBtn = SipButton.make("稍后", style: .secondary, target: self, action: #selector(snoozeAction))
        snoozeBtn.font = SipTheme.Font.floatingButton
        addSubview(snoozeBtn)

        if isWater {
            let quickButtons: [NSButton] = ReminderConstants.quickAddAmounts.map { ml in
                let btn = SipButton.make(ReminderConstants.quickAddTitle(ml), style: .primary, target: self, action: #selector(quickLog(_:)))
                btn.font = SipTheme.Font.floatingButton
                btn.tag = ml
                return btn
            }
            let quickRow = NSStackView(views: quickButtons)
            quickRow.orientation = .horizontal
            quickRow.alignment = .centerY
            quickRow.distribution = .fillEqually
            quickRow.spacing = SipTheme.Space.s2
            quickRow.translatesAutoresizingMaskIntoConstraints = false
            addSubview(quickRow)

            constraints.append(contentsOf: [
                quickRow.topAnchor.constraint(equalTo: infoLabel.bottomAnchor, constant: 10),
                quickRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
                quickRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
                quickRow.heightAnchor.constraint(equalToConstant: 36),

                snoozeBtn.topAnchor.constraint(equalTo: quickRow.bottomAnchor, constant: 8)
            ])
        } else {
            constraints.append(snoozeBtn.topAnchor.constraint(equalTo: infoLabel.bottomAnchor, constant: 10))
        }

        constraints.append(contentsOf: [
            snoozeBtn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            snoozeBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            snoozeBtn.heightAnchor.constraint(equalToConstant: 34)
        ])

        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = Double(totalSeconds)
        progressIndicator.doubleValue = Double(remainingSeconds)
        progressIndicator.controlSize = .small
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(progressIndicator)

        countdownLabel.font = SipTheme.Font.floatingCaption
        countdownLabel.textColor = SipTheme.Color.textSecondary
        countdownLabel.alignment = .center
        countdownLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countdownLabel)

        NSLayoutConstraint.activate([
            headline.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            headline.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            headline.trailingAnchor.constraint(lessThanOrEqualTo: closeBtn.leadingAnchor, constant: -8),

            closeBtn.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            closeBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            closeBtn.widthAnchor.constraint(equalToConstant: 24),
            closeBtn.heightAnchor.constraint(equalToConstant: 24),

            body.topAnchor.constraint(equalTo: headline.bottomAnchor, constant: 4),
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            infoLabel.topAnchor.constraint(equalTo: body.bottomAnchor, constant: 6),
            infoLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            infoLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            progressIndicator.topAnchor.constraint(equalTo: snoozeBtn.bottomAnchor, constant: 10),
            progressIndicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            progressIndicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            progressIndicator.heightAnchor.constraint(equalToConstant: 6),

            countdownLabel.topAnchor.constraint(equalTo: progressIndicator.bottomAnchor, constant: 4),
            countdownLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            countdownLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            countdownLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -10)
        ] + constraints)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = SipTheme.Color.surfaceElevated.cgColor
            // 阴影含深色判断（Shadow.apply 内部按外观选色），外观切换后必须重设，否则残留旧外观阴影。
            if let layer = layer {
                SipTheme.Shadow.apply(SipTheme.Shadow.float, to: layer)
            }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopDismissTimer()
        }
    }

    /// 悬浮卡展示期间同步当前当日饮水状态（与全屏强弹窗同源）。
    func updateStatus(_ text: String) {
        guard delivery.taskID == TaskIDs.water else { return }
        infoLabel.stringValue = text
    }

    private func updateCountdownUI() {
        countdownLabel.stringValue = "\(max(0, remainingSeconds)) 秒后自动关闭"
        progressIndicator.doubleValue = Double(max(0, remainingSeconds))
    }

    private func startDismissTimer() {
        guard autoDismissAfter > 0 else { return }
        dismissTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await ContinuousClock().sleep(for: .seconds(1))
                guard !Task.isCancelled, let self = self else { return }
                self.remainingSeconds -= 1
                self.updateCountdownUI()
                if self.remainingSeconds <= 0 {
                    self.dismissTask = nil
                    self.triggerAutoClose()
                    return
                }
            }
        }
    }

    private func stopDismissTimer() {
        dismissTask?.cancel()
        dismissTask = nil
    }

    private func triggerAutoClose() {
        guard !didClose else { return }
        didClose = true
        stopDismissTimer()
        onClose()
    }

    @objc private func closeAction() {
        guard !didClose else { return }
        didClose = true
        stopDismissTimer()
        onClose()
    }

    @objc private func quickLog(_ sender: NSButton) {
        guard !didClose else { return }
        let amount = sender.tag
        // 先记录所选容量，再立即复用统一防重入关闭路径关窗（停止自动关闭倒计时 + didClose 防重入）。
        // 已核实 AppContainer 中 `.dismissFloatingCard` 分支仅为 `break`，不会覆盖刚记录完成的检查点状态。
        onLog(amount)
        closeAction()
    }

    @objc private func snoozeAction() {
        stopDismissTimer()
        onSnooze(ReminderConstants.notificationSnoozeMinutes)
    }
}
