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
    private let summaryPill = NSView()
    private let summaryLabel = NSTextField(labelWithString: "")
    private let mergedListView = NSView()
    private let mergedStack = NSStackView()
    private var mergedRowViews: [NSView] = []
    // v3.4：统一强弹窗 Digest（全量提醒项一屏展示 + 每项独立开关）
    private let digestScroll = NSScrollView()
    private let digestDocument = FlippedDocumentView()
    private let digestStack = NSStackView()
    private var digestRows: [TaskID: DigestRowView] = [:]
    private let digestFeedbackLabel = NSTextField(wrappingLabelWithString: "")
    private let manageItemsButton = TextActionButton(title: "管理提醒项", target: nil, action: nil)
    private let dividerView = NSView()
    private let countdownProgress = OverlayProgressBar()
    private let headlineLabel = NSTextField(wrappingLabelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let countdownLabel = NSTextField(labelWithString: "")
    private let unlockHintLabel = NSTextField(labelWithString: "")
    private let confirmButton = SurfaceButton(title: "", style: .primary, target: nil, action: nil)
    private var quickAddButtons: [NSButton] = []
    private let snoozeButton = SurfaceButton(title: "", style: .secondary, target: nil, action: nil)
    private let longPressControl = LongPressSkipControl()
    private let exitButton = TextActionButton(title: "退出严格模式", target: nil, action: nil)
    /// 倒计时锁定期间解锁提示的呼吸动画（透明度循环，克制幅度）。
    private var lockPulseAnimation: CABasicAnimation?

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
            stopLockPulse()
        } else if observerToken == nil {
            observerToken = viewModel.addObserver { [weak self] in
                self?.refreshUI()
            }
            refreshUI()
            playEntranceAnimation()
        }
    }

    /// 入场动效：卡片轻微上浮 + 淡入（苹果原生弹窗的「出现感」）。
    /// 系统开启「减少动效」时直接落位，不做动画。
    private func playEntranceAnimation() {
        let duration = SipTheme.Motion.duration(SipTheme.Motion.overlayEntrance)
        guard duration > 0 else { return }
        let targetFrame = cardView.frame
        var startFrame = targetFrame
        startFrame.origin.y -= 20
        cardView.frame = startFrame
        cardView.alphaValue = 0
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = SipTheme.Motion.easeOut
            cardView.animator().frame = targetFrame
            cardView.animator().alphaValue = 1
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

        // 标题（44pt：聚合模式信息量大，52pt 会挤占列表呼吸空间；仍属大字号阶梯）
        headlineLabel.stringValue = request.headline
        headlineLabel.font = SipTheme.Font.overlayTitleLarge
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

        // v2.12.1 聚合列表：摘要做成品牌色胶囊 chip（苹果原生 pill 风格），
        // 列表改为圆角卡片行（inset 列表风）。仅在合并模式显示。
        // v3.4：Digest 模式摘要 = 全量提醒项 / 待处理数；v2.12 合并模式沿用「N 项待办」。
        if let summary = request.digestSummaryText ?? request.mergedSummaryText {
            summaryLabel.stringValue = summary
            summaryLabel.font = SipTheme.Font.overlayBadge
            summaryLabel.textColor = SipTheme.Color.overlayBadgeTint
            summaryLabel.alignment = .center
            summaryLabel.translatesAutoresizingMaskIntoConstraints = false
            summaryPill.wantsLayer = true
            summaryPill.layer?.cornerRadius = SipTheme.Radius.pill
            summaryPill.translatesAutoresizingMaskIntoConstraints = false
            summaryPill.addSubview(summaryLabel)
            NSLayoutConstraint.activate([
                summaryLabel.centerYAnchor.constraint(equalTo: summaryPill.centerYAnchor),
                summaryLabel.leadingAnchor.constraint(equalTo: summaryPill.leadingAnchor,
                                                      constant: SipTheme.Space.overlayPillPaddingH),
                summaryLabel.trailingAnchor.constraint(equalTo: summaryPill.trailingAnchor,
                                                       constant: -SipTheme.Space.overlayPillPaddingH)
            ])
        } else {
            summaryPill.isHidden = true
        }

        mergedStack.orientation = .vertical
        // 修复遮挡根因：行必须填满容器宽度。旧实现 alignment=.leading + 行内 label
        // 无宽度约束 → NSTextField 固有宽度（单行不 truncation 的完整文案）超过
        // mergedStack 的 ≤520 约束 → 行被压缩、文字被 byTruncatingTail 截断
        // （截图「继续工{作}」右侧被切）。现在行 leading/trailing 锚定容器，
        // label 用 lessThanOrEqual + contentHugging 让行宽 = 容器宽，文字完整可见。
        mergedStack.alignment = .width
        mergedStack.spacing = SipTheme.Space.overlayListRowGap
        mergedStack.translatesAutoresizingMaskIntoConstraints = false
        if !request.isDigest { mergedListView.addSubview(mergedStack) }
        if request.isDigest {
            buildDigestList()
        } else if request.isMerged {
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
                label.translatesAutoresizingMaskIntoConstraints = false
                label.setContentHuggingPriority(.defaultLow, for: .horizontal)
                label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

                let row = NSStackView(views: [icon, label])
                row.orientation = .horizontal
                row.alignment = .centerY
                row.spacing = SipTheme.Space.s3
                row.wantsLayer = true
                row.layer?.cornerRadius = SipTheme.Radius.overlayListRow
                row.translatesAutoresizingMaskIntoConstraints = false
                mergedStack.addArrangedSubview(row)
                mergedRowViews.append(row)

                NSLayoutConstraint.activate([
                    // 行填满容器 → 行内 label 拥有确定宽度，不再被压缩截断
                    row.leadingAnchor.constraint(equalTo: mergedStack.leadingAnchor),
                    row.trailingAnchor.constraint(equalTo: mergedStack.trailingAnchor),
                    // 垂直内边距由 label 承担（row 高 = label 高 + 上下 padding），icon 垂直居中
                    row.topAnchor.constraint(equalTo: label.topAnchor, constant: -SipTheme.Space.overlayListRowPaddingV),
                    row.bottomAnchor.constraint(equalTo: label.bottomAnchor, constant: SipTheme.Space.overlayListRowPaddingV),
                    icon.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: SipTheme.Space.overlayListRowPaddingH),
                    label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: SipTheme.Space.s3),
                    label.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -SipTheme.Space.overlayListRowPaddingH),
                    icon.centerYAnchor.constraint(equalTo: row.centerYAnchor)
                ])
            }
        }
        mergedListView.translatesAutoresizingMaskIntoConstraints = false
        mergedListView.isHidden = !(request.isMerged || request.isDigest)

        // v3.4：关闭单项后的即时反馈 + 重新启用入口（仅 Digest 模式显示）
        digestFeedbackLabel.font = SipTheme.Font.overlayHint
        digestFeedbackLabel.textColor = SipTheme.Color.textOnOverlaySecondary
        digestFeedbackLabel.alignment = .center
        digestFeedbackLabel.maximumNumberOfLines = 0
        digestFeedbackLabel.lineBreakMode = .byWordWrapping
        digestFeedbackLabel.isHidden = true
        digestFeedbackLabel.setAccessibilityLabel("提醒项开关反馈")

        manageItemsButton.target = self
        manageItemsButton.action = #selector(manageItemsAction)
        manageItemsButton.toolTip = "打开统一处理提醒，可重新启用已关闭的提醒项"
        manageItemsButton.isHidden = !request.isDigest

        // 倒计时数字
        countdownLabel.font = SipTheme.Font.overlayDisplay
        countdownLabel.textColor = SipTheme.Color.textOnOverlay
        countdownLabel.alignment = .center

        // 解锁提示（锁定期间呼吸动画需要 layer 承载 opacity）
        unlockHintLabel.font = SipTheme.Font.overlayHint
        unlockHintLabel.textColor = SipTheme.Color.textOnOverlaySecondary
        unlockHintLabel.alignment = .center
        unlockHintLabel.wantsLayer = true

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
        badgeView.layer?.cornerRadius = SipTheme.Radius.overlayBadge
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

        // 确认按钮（Digest / 合并模式为「全部完成」；喝水三档模式下隐藏，Digest 模式除外）
        confirmButton.title = (request.isDigest || request.isMerged)
            ? request.mergedConfirmTitle
            : (request.confirmButtonTitle ?? (request.shouldLogWater
                ? ReminderConstants.quickAddTitle(request.confirmAmountMl)
                : "已完成，继续工作"))
        confirmButton.target = self
        confirmButton.action = #selector(confirmAction)
        confirmButton.setAccessibilityLabel(confirmButton.title)
        confirmButton.isHidden = isQuickAddMode && !request.isDigest

        // 喝水三档容量按钮（主色填充，与主面板 +N ml 文案一致）
        quickAddButtons = quickOptions.map { ml in
            let button = SurfaceButton(title: ReminderConstants.quickAddTitle(ml),
                                       style: .primary, target: self, action: #selector(quickAddAction(_:)))
            button.tag = ml
            button.heightAnchor.constraint(equalToConstant: 56).isActive = true
            return button
        }
        let quickAddRow = NSStackView(views: quickAddButtons)
        quickAddRow.orientation = .horizontal
        quickAddRow.alignment = .centerY
        quickAddRow.distribution = .fillEqually
        quickAddRow.spacing = SipTheme.Space.s4

        // 稍后按钮（次操作：浅灰底 + 描边，Apple 次级按钮质感）
        snoozeButton.title = request.snoozeButtonTitle ?? "稍后 \(request.snoozeMinutes) 分钟"
        snoozeButton.target = self
        snoozeButton.action = #selector(snoozeAction)
        snoozeButton.setAccessibilityLabel(snoozeButton.title)

        // 长按跳过
        longPressControl.translatesAutoresizingMaskIntoConstraints = false
        longPressControl.onComplete = { [weak self] in
            self?.viewModel.onSkip?()
        }
        longPressControl.isHidden = !request.allowsLongPressSkip

        // 退出严格模式（右上角文字操作：品牌色文字 + 悬停浅底）
        exitButton.target = self
        exitButton.action = #selector(exitStrictMode)
        exitButton.translatesAutoresizingMaskIntoConstraints = false
        exitButton.isHidden = !request.allowsExitStrictMode

        // 喝水模式：三容量按钮一行 + 稍后一行；Digest 喝水模式额外保留「全部完成」行，
        // 保证快捷饮水（原有内容）与统一确认两种动作都可用。
        let buttonArea: NSView
        if isQuickAddMode {
            var rows: [NSView] = [quickAddRow]
            if request.isDigest {
                let actionRow = NSStackView(views: [confirmButton, snoozeButton])
                actionRow.orientation = .horizontal
                actionRow.alignment = .centerY
                actionRow.spacing = SipTheme.Space.s4
                rows.append(actionRow)
            } else {
                rows.append(snoozeButton)
            }
            let waterStack = NSStackView(views: rows)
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
        //
        // 视图树挂载必须先于 cardStack 构造：NSStackView(views:) 初始化时会立即
        // activate 内部约束（arrangedSubview 与 stack 的 alignment/spacing 等），
        // 若 cardStack 尚未入树，这些约束会因「无共同祖先」抛 NSGenericException。
        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = SipTheme.Radius.overlayCard
        cardView.layer?.borderWidth = 1
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)
        addSubview(exitButton)

        let cardStack = NSStackView(views: [
            badgeView,
            headlineLabel,
            detailLabel,
            summaryPill,
            mergedListView,
            digestFeedbackLabel,
            manageItemsButton,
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
        cardStack.setCustomSpacing(SipTheme.Space.overlayListTopGap, after: summaryPill)
        cardStack.setCustomSpacing(SipTheme.Space.overlaySectionGap, after: mergedListView)
        cardStack.setCustomSpacing(SipTheme.Space.s2, after: digestFeedbackLabel)
        cardStack.setCustomSpacing(SipTheme.Space.s3, after: manageItemsButton)
        cardStack.setCustomSpacing(SipTheme.Space.overlaySectionGap, after: dividerView)
        cardStack.setCustomSpacing(SipTheme.Space.s4, after: countdownLabel)
        cardStack.setCustomSpacing(SipTheme.Space.s3, after: countdownProgress)
        cardStack.setCustomSpacing(SipTheme.Space.overlaySectionGap, after: unlockHintLabel)
        cardStack.setCustomSpacing(SipTheme.Space.s5, after: buttonArea)
        cardStack.translatesAutoresizingMaskIntoConstraints = false
        cardView.addSubview(cardStack)

        var overlayConstraints: [NSLayoutConstraint] = [
            // 中央卡片：居中，宽度自适应但受屏幕与上限约束。
            // 420（原 760）：苹果原生弹窗的克制宽度；v3.4 Digest 模式放宽到 620
            // 以完整展示各项原有标题与说明（不截断、可滚动）。
            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: centerYAnchor),
            cardView.widthAnchor.constraint(lessThanOrEqualToConstant: request.isDigest ? 640 : 420),
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 40),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -40),
            cardView.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 72),
            cardView.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: 40),

            // 卡片内边距
            cardStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: SipTheme.Space.overlayCardPadding),
            cardStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -SipTheme.Space.overlayCardPadding),
            cardStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: SipTheme.Space.overlayCardPadding),
            cardStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -SipTheme.Space.overlayCardPadding),

            // 徽章内边距（与摘要胶囊同族令牌）
            badgeRow.topAnchor.constraint(equalTo: badgeView.topAnchor,
                                          constant: SipTheme.Space.overlayBadgePaddingV),
            badgeRow.bottomAnchor.constraint(equalTo: badgeView.bottomAnchor,
                                             constant: -SipTheme.Space.overlayBadgePaddingV),
            badgeRow.leadingAnchor.constraint(equalTo: badgeView.leadingAnchor,
                                              constant: SipTheme.Space.overlayBadgePaddingH),
            badgeRow.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor,
                                               constant: -SipTheme.Space.overlayBadgePaddingH),
            badgeIcon.widthAnchor.constraint(equalToConstant: SipTheme.Space.overlayBadgeIconSize),
            badgeIcon.heightAnchor.constraint(equalToConstant: SipTheme.Space.overlayBadgeIconSize),

            // 聚合摘要胶囊（仅合并 / Digest 模式显示）
            summaryPill.leadingAnchor.constraint(greaterThanOrEqualTo: cardStack.leadingAnchor),
            summaryPill.trailingAnchor.constraint(lessThanOrEqualTo: cardStack.trailingAnchor),

            // 分隔线
            dividerView.widthAnchor.constraint(equalToConstant: 280),
            dividerView.heightAnchor.constraint(equalToConstant: 1),

            // 进度条
            countdownProgress.widthAnchor.constraint(equalToConstant: 280),
            countdownProgress.heightAnchor.constraint(equalToConstant: 8),

            // 文本宽度限制
            headlineLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 620),
            detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 580),

            // 按钮尺寸：主操作（确认/稍后）≤280 上限居中；三档按钮行填满内容区
            // 由 fillEqually 均分（332 → 每档约 100），不再用 488 固定宽撑破卡片。
            confirmButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            confirmButton.widthAnchor.constraint(lessThanOrEqualToConstant: 280),
            confirmButton.heightAnchor.constraint(equalToConstant: 56),
            snoozeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            snoozeButton.widthAnchor.constraint(lessThanOrEqualToConstant: 280),
            snoozeButton.heightAnchor.constraint(equalToConstant: 56),

            // 长按控件尺寸（longPressControl 仍始终存在，隐不隐藏由 isHidden 控制）
            longPressControl.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
            longPressControl.heightAnchor.constraint(equalToConstant: 60),

            // 右上角退出按钮（文字操作：悬停浅底范围贴合文字，内边距由约束承担）
            exitButton.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            exitButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            exitButton.leadingAnchor.constraint(greaterThanOrEqualTo: trailingAnchor, constant: -160),
            exitButton.heightAnchor.constraint(equalToConstant: 32)
        ]

        // v2.12 聚合列表：mergedStack 宽度锚定卡片内容区（行宽由此确定，修复遮挡）。
        // Digest 模式改用 digestScroll 承载列表，避免孤儿视图约束抛 NSGenericException。
        if request.isDigest {
            // v3.4：列表高度随已启用项数量自适应，让默认 3 项在一屏内完整、清晰地
            // 展示（不被裁切）；超出上限时保留滚动，避免卡片撑出屏幕。
            let visibleCount = StrongPopupDigest.visibleItems(
                request.digestItems, disabled: viewModel.disabledTaskIDs).count
            let rowCount = max(1, visibleCount)
            let digestHeight = min(CGFloat(420),
                                   CGFloat(rowCount) * 132
                                   + CGFloat(max(0, rowCount - 1)) * 8
                                   + 8)
            overlayConstraints.append(contentsOf: [
                digestScroll.topAnchor.constraint(equalTo: mergedListView.topAnchor),
                digestScroll.leadingAnchor.constraint(equalTo: mergedListView.leadingAnchor),
                digestScroll.trailingAnchor.constraint(equalTo: mergedListView.trailingAnchor),
                digestScroll.bottomAnchor.constraint(equalTo: mergedListView.bottomAnchor),
                digestScroll.widthAnchor.constraint(equalTo: cardStack.widthAnchor),
                digestScroll.heightAnchor.constraint(equalToConstant: digestHeight)
            ])
        } else {
            overlayConstraints.append(mergedStack.widthAnchor.constraint(equalTo: cardStack.widthAnchor))
        }
        // 三档按钮行宽度约束仅在三档模式下激活：非 water 模式（isQuickAddMode=false）
        // 时 quickAddRow 从未加入任何 stack，是孤儿视图，双视图约束会因无共同祖先抛
        // NSGenericException（测试崩溃根因）。
        if request.isDigest {
            // Digest 模式给卡片一个明确的最小宽度：centerX 对齐下内容宽度互相依赖，
            // 否则卡片会收窄到 420、文字仍被挤成窄条。
            overlayConstraints.append(cardView.widthAnchor.constraint(greaterThanOrEqualToConstant: 560))
        }
        if isQuickAddMode {
            overlayConstraints.append(quickAddRow.widthAnchor.constraint(equalTo: cardStack.widthAnchor))
        }
        NSLayoutConstraint.activate(overlayConstraints)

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
        // 锁定期间解锁提示呼吸（克制的透明度循环），解锁后立即停止并恢复不透明。
        if unlocked {
            stopLockPulse()
        } else {
            startLockPulseIfNeeded()
        }
    }

    // MARK: 锁定提示呼吸动效

    /// 启动解锁提示呼吸动画（系统开启「减少动效」时跳过）。
    private func startLockPulseIfNeeded() {
        guard lockPulseAnimation == nil,
              SipTheme.Motion.duration(1.4) > 0,
              unlockHintLabel.window != nil else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1.0
        animation.toValue = 0.55
        animation.duration = 1.4
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = SipTheme.Motion.easeOut
        unlockHintLabel.layer?.add(animation, forKey: "lockPulse")
        unlockHintLabel.layer?.opacity = 0.55
        lockPulseAnimation = animation
    }

    /// 停止呼吸动画并恢复不透明（避免解锁后残留半透明）。
    private func stopLockPulse() {
        guard lockPulseAnimation != nil else { return }
        unlockHintLabel.layer?.removeAnimation(forKey: "lockPulse")
        unlockHintLabel.layer?.opacity = 1.0
        lockPulseAnimation = nil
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

            // 中央卡片、徽章、聚合列表行与分隔线同步深浅色
            cardView.layer?.backgroundColor = SipTheme.Color.overlayCardFill.cgColor
            cardView.layer?.borderColor = SipTheme.Color.overlayCardStroke.cgColor
            if let layer = cardView.layer {
                SipTheme.Shadow.apply(SipTheme.Shadow.overlayCard, to: layer)
            }
            badgeView.layer?.backgroundColor = SipTheme.Color.overlayBadgeFill.cgColor
            badgeIcon.contentTintColor = SipTheme.Color.overlayBadgeTint
            badgeLabel.textColor = SipTheme.Color.overlayBadgeTint
            summaryPill.layer?.backgroundColor = SipTheme.Color.overlayBadgeFill.cgColor
            summaryLabel.textColor = SipTheme.Color.overlayBadgeTint
            for row in mergedRowViews {
                row.layer?.backgroundColor = SipTheme.Color.overlayListRowFill.cgColor
                row.layer?.borderColor = SipTheme.Color.overlayListRowStroke.cgColor
                row.layer?.borderWidth = 1
            }
            for row in digestRows.values { row.applyColors() }
            dividerView.layer?.backgroundColor = SipTheme.Color.overlayDivider.cgColor
        }
    }

    // MARK: v3.4 统一强弹窗 Digest

    /// 构建可滚动的全量提醒项列表：每项完整展示原有标题 / 说明并带独立启用开关。
    private func buildDigestList() {
        digestScroll.translatesAutoresizingMaskIntoConstraints = false
        digestScroll.hasVerticalScroller = true
        digestScroll.autohidesScrollers = true
        digestScroll.drawsBackground = false
        digestScroll.borderType = .noBorder
        digestScroll.documentView = digestDocument

        digestDocument.translatesAutoresizingMaskIntoConstraints = false
        digestStack.orientation = .vertical
        digestStack.alignment = .width
        digestStack.spacing = 6
        digestStack.translatesAutoresizingMaskIntoConstraints = false
        digestDocument.addSubview(digestStack)
        NSLayoutConstraint.activate([
            digestDocument.topAnchor.constraint(equalTo: digestScroll.contentView.topAnchor),
            digestDocument.leadingAnchor.constraint(equalTo: digestScroll.contentView.leadingAnchor),
            digestDocument.trailingAnchor.constraint(equalTo: digestScroll.contentView.trailingAnchor),
            digestStack.topAnchor.constraint(equalTo: digestDocument.topAnchor),
            digestStack.leadingAnchor.constraint(equalTo: digestDocument.leadingAnchor),
            digestStack.trailingAnchor.constraint(equalTo: digestDocument.trailingAnchor),
            digestStack.bottomAnchor.constraint(equalTo: digestDocument.bottomAnchor)
        ])

        for item in viewModel.request.digestItems {
            let row = DigestRowView(item: item)
            row.onToggle = { [weak self] taskID, enabled in
                self?.handleDigestToggle(taskID, enabled)
            }
            digestStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: digestStack.widthAnchor).isActive = true
            digestRows[item.taskID] = row
        }
        mergedListView.addSubview(digestScroll)
    }

    /// 逐项开关：关闭后该项即时从本次弹窗移除，并写回设置（下次弹窗也不再出现）。
    private func handleDigestToggle(_ taskID: TaskID, _ enabled: Bool) {
        if enabled {
            viewModel.disabledTaskIDs.remove(taskID)
            digestRows[taskID]?.isHidden = false
        } else {
            viewModel.disabledTaskIDs.insert(taskID)
            digestRows[taskID]?.isHidden = true
        }
        let visible = StrongPopupDigest.visibleItems(viewModel.request.digestItems,
                                                     disabled: viewModel.disabledTaskIDs)
        summaryLabel.stringValue = StrongPopupDigest.summary(visible)
        let name = TaskDisplayCatalog.name(for: taskID)
        digestFeedbackLabel.stringValue = enabled
            ? "已启用「\(name)」"
            : "已关闭「\(name)」，不再出现在强弹窗中；可在「管理提醒项」重新启用"
        digestFeedbackLabel.isHidden = false
        viewModel.onToggleItem?(taskID, enabled)
    }

    /// 「全部完成」：本次合并组 + 列表中仍启用且待处理的检查点，去重后统一确认。
    private func digestCompletionIDs() -> [String] {
        StrongPopupDigest.completionCheckpointIDs(items: viewModel.request.digestItems,
                                                  disabled: viewModel.disabledTaskIDs,
                                                  mergedItems: viewModel.request.mergedItems)
    }

    @objc private func manageItemsAction() {
        viewModel.onOpenBatchCenter?()
    }

    @objc private func confirmAction() {
        // v3.4 Digest 模式：一次回调当前可见的全部待处理检查点；
        // v2.12 聚合模式：一次回调组内全部检查点，由 AppModel 逐个派发 userLogged；
        // 单项模式：保持原有 onConfirm 回调。
        if viewModel.request.isDigest {
            viewModel.onCompleteAll?(digestCompletionIDs())
        } else if viewModel.request.isMerged {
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

// MARK: - v3.4 统一强弹窗提醒项行（完整内容 + 独立开关）

/// Digest 列表中的一行：图标 + 名称 + 原有标题 + 原有说明 + 状态 + 独立启用开关。
/// 文案不做截断（wrapping），保证「已启用的提醒项完整、清晰地展示在同一弹窗内」。
@MainActor
final class DigestRowView: NSView {

    private let item: StrongPopupDigestItem
    var onToggle: ((TaskID, Bool) -> Void)?
    /// 悬停高亮层（鼠标经过时轻微提亮行底色，给出可交互反馈）。
    private var hoverTrackingArea: NSTrackingArea?
    private var isHovered = false

    private let icon = NSImageView()
    private let nameLabel = NSTextField(wrappingLabelWithString: "")
    private let headlineLabel = NSTextField(wrappingLabelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    /// 状态胶囊（本次待处理 = 品牌色浅底；已启用 = 中性灰底），信息层级更清晰。
    private let statusPill = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let toggle = NSButton(checkboxWithTitle: "启用", target: nil, action: nil)

    init(item: StrongPopupDigestItem) {
        self.item = item
        super.init(frame: .zero)
        setupUI()
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = SipTheme.Radius.overlayListRow
        translatesAutoresizingMaskIntoConstraints = false

        icon.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)
        icon.setAccessibilityElement(false)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 20).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 20).isActive = true

        nameLabel.stringValue = item.name
        nameLabel.font = SipTheme.Font.bodyMedium
        nameLabel.maximumNumberOfLines = 0
        nameLabel.lineBreakMode = .byWordWrapping
        nameLabel.toolTip = item.name

        headlineLabel.stringValue = item.headline
        headlineLabel.font = SipTheme.Font.overlayDetail
        headlineLabel.maximumNumberOfLines = 0
        headlineLabel.lineBreakMode = .byWordWrapping

        detailLabel.stringValue = item.detail
        detailLabel.font = SipTheme.Font.overlayHint
        detailLabel.maximumNumberOfLines = 0
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.isHidden = item.detail.isEmpty

        statusLabel.stringValue = item.needsAction ? "本次待处理" : "已启用"
        statusLabel.font = SipTheme.Font.overlayBadge
        statusLabel.setAccessibilityLabel("\(item.name) \(statusLabel.stringValue)")
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        // 状态胶囊：品牌色浅底（待处理）/ 中性底（已启用），圆角取高度一半。
        statusPill.wantsLayer = true
        statusPill.layer?.cornerRadius = SipTheme.Radius.pill
        statusPill.translatesAutoresizingMaskIntoConstraints = false
        statusPill.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.centerYAnchor.constraint(equalTo: statusPill.centerYAnchor),
            statusLabel.leadingAnchor.constraint(equalTo: statusPill.leadingAnchor, constant: 8),
            statusLabel.trailingAnchor.constraint(equalTo: statusPill.trailingAnchor, constant: -8),
            statusPill.heightAnchor.constraint(equalToConstant: 22)
        ])

        toggle.state = item.enabled ? .on : .off
        toggle.font = SipTheme.Font.overlayHint
        toggle.target = self
        toggle.action = #selector(toggleChanged(_:))
        toggle.setAccessibilityLabel("启用 \(item.name)")
        toggle.toolTip = "关闭后该提醒项不再出现在强弹窗中"
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.setContentCompressionResistancePriority(.required, for: .horizontal)
        toggle.translatesAutoresizingMaskIntoConstraints = false

        let textStack = NSStackView(views: [nameLabel, headlineLabel, detailLabel, statusPill])
        textStack.orientation = .vertical
        textStack.alignment = .width
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // 与既有聚合列表一致：label 锚定容器宽度 + 低压缩阻力，文字左对齐且完整换行。
        for label in [nameLabel, headlineLabel, detailLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.alignment = .left
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.leadingAnchor.constraint(equalTo: textStack.leadingAnchor).isActive = true
            label.trailingAnchor.constraint(equalTo: textStack.trailingAnchor).isActive = true
        }
        // 状态胶囊左对齐（不拉伸到全宽），与文字层级保持一致。
        statusPill.leadingAnchor.constraint(equalTo: textStack.leadingAnchor).isActive = true

        let root = NSStackView(views: [icon, textStack, toggle])
        root.orientation = .horizontal
        root.alignment = .top
        root.distribution = .fill
        root.spacing = SipTheme.Space.s3
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: topAnchor, constant: SipTheme.Space.overlayListRowPaddingV),
            root.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -SipTheme.Space.overlayListRowPaddingV),
            root.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SipTheme.Space.overlayListRowPaddingH),
            root.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SipTheme.Space.overlayListRowPaddingH)
        ])
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = hoverTrackingArea { removeTrackingArea(area) }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways],
                                  owner: self, userInfo: nil)
        hoverTrackingArea = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        applyColors(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyColors(animated: true)
    }

    func applyColors(animated: Bool = false) {
        // 悬停时行底色轻微提亮（品牌色浅底叠加在列表行底色上），克制动效过渡。
        let base = isHovered
            ? SipTheme.Color.soft(SipTheme.Color.brand, light: 0.06, dark: 0.10)
            : SipTheme.Color.overlayListRowFill
        let stroke = isHovered
            ? SipTheme.Color.soft(SipTheme.Color.brand, light: 0.30, dark: 0.40)
            : SipTheme.Color.overlayListRowStroke
        applyLayerColor(layer?.backgroundColor, to: base.cgColor,
                        keyPath: "backgroundColor", animated: animated)
        applyLayerColor(layer?.borderColor, to: stroke.cgColor,
                        keyPath: "borderColor", animated: animated)
        layer?.borderWidth = 1
        icon.contentTintColor = SipTheme.Color.overlayBadgeTint
        nameLabel.textColor = SipTheme.Color.textOnOverlay
        headlineLabel.textColor = SipTheme.Color.textOnOverlay
        detailLabel.textColor = SipTheme.Color.textOnOverlaySecondary
        // 状态胶囊：待处理 = 品牌色浅底 + 主色文字；已启用 = 中性底 + 次要文字。
        statusPill.layer?.backgroundColor = (item.needsAction
            ? SipTheme.Color.soft(SipTheme.Color.brand, light: 0.12, dark: 0.20)
            : SipTheme.Color.overlayListRowFill).cgColor
        statusLabel.textColor = item.needsAction
            ? SipTheme.Color.overlayBadgeTint
            : SipTheme.Color.textOnOverlaySecondary
        toggle.contentTintColor = SipTheme.Color.overlayBadgeTint
    }

    /// 底色/描边过渡：开启动效时用 CABasicAnimation 从旧色渐变到新色，否则直接落位。
    /// keyPath 由调用方显式指定（"backgroundColor" / "borderColor"），不做任何猜测。
    private func applyLayerColor(_ from: CGColor?, to target: CGColor, keyPath: String, animated: Bool) {
        guard let layer = layer else { return }
        let duration = SipTheme.Motion.duration(SipTheme.Motion.fast)
        let isBorder = keyPath == "borderColor"
        let setValue: () -> Void = isBorder
            ? { layer.borderColor = target }
            : { layer.backgroundColor = target }
        guard animated, duration > 0, let from = from, from != target else {
            setValue()
            return
        }
        setValue()
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = target
        animation.duration = duration
        animation.timingFunction = SipTheme.Motion.easeOut
        layer.add(animation, forKey: keyPath)
    }

    @objc private func toggleChanged(_ sender: NSButton) {
        onToggle?(item.taskID, sender.state == .on)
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
