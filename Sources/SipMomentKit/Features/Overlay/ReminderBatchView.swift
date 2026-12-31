import Foundation
import AppKit

// MARK: - 统一处理提醒（强弹窗视图）

/// 「统一处理提醒」全屏强弹窗：一屏集中展示全部提醒项，支持查看状态、批量选择、
/// 批量修改与统一确认；保存 / 取消（放弃修改）后给出内联反馈。
///
/// 结构：
/// - 顶部：徽章 + 标题 + 说明 + 计数摘要（共 N 项 · 已选 M 项 · 已修改 K 项）；
/// - 批量修改栏：全选 + 状态 / 间隔 / 投递方式 / 重要度 四个批量下拉 + 「应用到已选」；
/// - 滚动列表：每个提醒项一行（勾选、图标、名称与状态、已修改标记、启用、间隔、投递、重要度）；
/// - 底部：内联反馈横幅 + 操作按钮（取消 / 仅保存修改 / 统一确认；
///   有未保存修改时取消 → 切为「继续编辑 / 放弃修改」；保存成功 → 显示反馈并 2.2 秒后自动关闭）。
///
/// 纯 AppKit，不使用 SwiftUI；所有状态变更走 `ReminderBatchSession`，本视图只负责渲染与转发事件。
@MainActor
final class ReminderBatchOverlayView: NSView {

    private let session: ReminderBatchSession
    private let onSubmit: (ReminderBatchSubmission) -> ReminderBatchOutcome
    private let onClose: (_ cancelled: Bool) -> Void

    private var didClose = false
    private var autoCloseTask: Task<Void, Never>?

    // 卡片与顶部
    private let cardView = NSView()
    private let contentStack = NSStackView()
    private let badgeView = NSView()
    private let badgeIcon = NSImageView()
    private let badgeLabel = NSTextField(labelWithString: "统一处理")
    private let titleLabel = NSTextField(labelWithString: "统一处理提醒")
    private let subtitleLabel = NSTextField(wrappingLabelWithString:
        "全部提醒项集中在这一个强弹窗里：查看状态、批量选择、批量修改，或一键统一确认")
    private let summaryLabel = NSTextField(labelWithString: "")

    // 批量修改栏
    private let batchBar = NSView()
    private let batchTitleLabel = NSTextField(labelWithString: "批量修改")
    private let selectAllCheckbox = NSButton(checkboxWithTitle: "全选", target: nil, action: nil)
    private let batchEnabledPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let batchIntervalPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let batchDeliveryPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let batchImportancePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let applyBatchButton = NSButton(title: "应用到已选", target: nil, action: nil)

    // 列表
    private let listScroll = NSScrollView()
    private let listDocument = FlippedDocumentView()
    private let listStack = NSStackView()
    private var rowViews: [TaskID: BatchRowView] = [:]

    // 反馈与底部
    private let feedbackLabel = NSTextField(wrappingLabelWithString: "")
    private let footerRow = NSStackView()
    private let cancelButton = NSButton()
    private let saveButton = NSButton()
    private let confirmButton = NSButton()
    private let keepEditingButton = NSButton()
    private let discardButton = NSButton()
    private let doneButton = NSButton()

    // MARK: - 初始化

    init(session: ReminderBatchSession,
         onSubmit: @escaping (ReminderBatchSubmission) -> ReminderBatchOutcome,
         onClose: @escaping (_ cancelled: Bool) -> Void) {
        self.session = session
        self.onSubmit = onSubmit
        self.onClose = onClose
        super.init(frame: .zero)
        setupUI()
        refreshAll()
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        autoCloseTask?.cancel()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    /// 窗口层按 Esc 时调用：与点「取消」一致（有修改先二次确认）。
    func handleEscape() {
        switch session.phase {
        case .saved:
            finish(cancelled: false)
        case .discardConfirm:
            session.confirmDiscard()
            finish(cancelled: true)
        case .editing, .failed:
            if session.requestCancel() {
                finish(cancelled: true)
            } else {
                refreshChrome()
            }
        case .cancelled:
            finish(cancelled: true)
        }
    }

    // MARK: - 构建界面

    private func setupUI() {
        wantsLayer = true

        // 中央卡片
        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = SipTheme.Radius.overlayCard
        cardView.layer?.borderWidth = 1
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)

        // 顶部徽章
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        badgeIcon.image = NSImage(systemSymbolName: "checklist", accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)
        badgeIcon.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = SipTheme.Font.overlayBadge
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
        NSLayoutConstraint.activate([
            badgeRow.topAnchor.constraint(equalTo: badgeView.topAnchor, constant: 5),
            badgeRow.bottomAnchor.constraint(equalTo: badgeView.bottomAnchor, constant: -5),
            badgeRow.leadingAnchor.constraint(equalTo: badgeView.leadingAnchor, constant: 14),
            badgeRow.trailingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: -14),
            badgeIcon.widthAnchor.constraint(equalToConstant: 16),
            badgeIcon.heightAnchor.constraint(equalToConstant: 16)
        ])

        titleLabel.font = SipTheme.Font.title1
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = SipTheme.Font.bodyLarge
        subtitleLabel.alignment = .center
        subtitleLabel.maximumNumberOfLines = 2
        subtitleLabel.lineBreakMode = .byWordWrapping
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        summaryLabel.font = SipTheme.Font.bodyMedium
        summaryLabel.alignment = .center
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false

        // 批量修改栏
        buildBatchBar()

        // 列表
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listScroll.hasVerticalScroller = true
        listScroll.autohidesScrollers = true
        listScroll.drawsBackground = false
        listScroll.borderType = .noBorder
        listScroll.documentView = listDocument

        listDocument.translatesAutoresizingMaskIntoConstraints = false
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 6
        listStack.translatesAutoresizingMaskIntoConstraints = false
        listDocument.addSubview(listStack)
        NSLayoutConstraint.activate([
            listDocument.topAnchor.constraint(equalTo: listScroll.contentView.topAnchor),
            listDocument.leadingAnchor.constraint(equalTo: listScroll.contentView.leadingAnchor),
            listDocument.trailingAnchor.constraint(equalTo: listScroll.contentView.trailingAnchor),
            listStack.topAnchor.constraint(equalTo: listDocument.topAnchor),
            listStack.leadingAnchor.constraint(equalTo: listDocument.leadingAnchor),
            listStack.trailingAnchor.constraint(equalTo: listDocument.trailingAnchor),
            listStack.bottomAnchor.constraint(equalTo: listDocument.bottomAnchor),
            listScroll.heightAnchor.constraint(equalToConstant: 340)
        ])

        let rowViews = buildRows()
        for rowView in rowViews {
            listStack.addArrangedSubview(rowView)
            rowView.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
        }

        // 反馈横幅（默认隐藏，按阶段显示）
        feedbackLabel.font = SipTheme.Font.bodyMedium
        feedbackLabel.alignment = .center
        feedbackLabel.maximumNumberOfLines = 3
        feedbackLabel.lineBreakMode = .byWordWrapping
        feedbackLabel.isHidden = true
        feedbackLabel.translatesAutoresizingMaskIntoConstraints = false

        // 底部按钮
        buildFooter()

        // 卡片内容栈
        contentStack.orientation = .vertical
        contentStack.alignment = .centerX
        contentStack.spacing = SipTheme.Space.s3
        contentStack.translatesAutoresizingMaskIntoConstraints = false

        cardView.addSubview(contentStack)
        // 先入树再构造 NSStackView(views:)，避免「无共同祖先」约束异常
        let arranged: [NSView] = [badgeView, titleLabel, subtitleLabel, summaryLabel,
                                  batchBar, listScroll, feedbackLabel, footerRow]
        for view in arranged {
            contentStack.addArrangedSubview(view)
        }
        // 自定义间距必须在子视图已加入 stack 之后设置（否则 NSStackView 抛 NSInternalInconsistencyException）
        contentStack.setCustomSpacing(4, after: badgeView)
        contentStack.setCustomSpacing(2, after: titleLabel)
        contentStack.setCustomSpacing(10, after: subtitleLabel)
        contentStack.setCustomSpacing(8, after: summaryLabel)
        contentStack.setCustomSpacing(10, after: batchBar)
        contentStack.setCustomSpacing(8, after: listScroll)
        contentStack.setCustomSpacing(8, after: feedbackLabel)

        let widthConstraint = cardView.widthAnchor.constraint(equalToConstant: 780)
        widthConstraint.priority = .defaultHigh
        NSLayoutConstraint.activate([
            cardView.centerXAnchor.constraint(equalTo: centerXAnchor),
            cardView.centerYAnchor.constraint(equalTo: centerYAnchor),
            widthConstraint,
            cardView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 48),
            cardView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -48),
            cardView.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 32),
            cardView.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -32),

            contentStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 24),
            contentStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -24),
            contentStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 28),
            contentStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -28),

            titleLabel.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            subtitleLabel.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            summaryLabel.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            batchBar.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            listScroll.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            feedbackLabel.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            footerRow.widthAnchor.constraint(equalTo: contentStack.widthAnchor)
        ])
    }

    private func buildBatchBar() {
        batchBar.wantsLayer = true
        batchBar.layer?.cornerRadius = SipTheme.Radius.overlayListRow
        batchBar.layer?.borderWidth = 1
        batchBar.translatesAutoresizingMaskIntoConstraints = false

        batchTitleLabel.font = SipTheme.Font.headline
        batchTitleLabel.translatesAutoresizingMaskIntoConstraints = false

        selectAllCheckbox.target = self
        selectAllCheckbox.action = #selector(selectAllChanged(_:))
        selectAllCheckbox.font = SipTheme.Font.subhead
        selectAllCheckbox.controlSize = .small
        selectAllCheckbox.setAccessibilityLabel("全选提醒项")
        selectAllCheckbox.translatesAutoresizingMaskIntoConstraints = false

        configureBatchPopup(batchEnabledPopup,
                            titles: ["状态：保持", "启用", "停用"],
                            action: #selector(batchEnabledChanged(_:)),
                            width: 122,
                            label: "批量设置启用状态")
        configureBatchPopup(batchIntervalPopup,
                            titles: ["间隔：保持"] + ReminderBatchCenter.intervalOptions.map { "\($0) 分钟" },
                            action: #selector(batchIntervalChanged(_:)),
                            width: 132,
                            label: "批量设置提醒间隔")
        configureBatchPopup(batchDeliveryPopup,
                            titles: ["投递：保持"] + ReminderDeliveryMode.allCases.map(\.displayName),
                            action: #selector(batchDeliveryChanged(_:)),
                            width: 138,
                            label: "批量设置投递方式")
        configureBatchPopup(batchImportancePopup,
                            titles: ["重要度：保持"] + (1...3).map { ReminderBatchCenter.stars($0) },
                            action: #selector(batchImportanceChanged(_:)),
                            width: 130,
                            label: "批量设置重要度")

        applyBatchButton.bezelStyle = .rounded
        applyBatchButton.bezelColor = SipTheme.Color.brand
        applyBatchButton.font = SipTheme.Font.subhead
        applyBatchButton.controlSize = .small
        applyBatchButton.target = self
        applyBatchButton.action = #selector(applyBatchTapped(_:))
        applyBatchButton.setAccessibilityLabel("应用到已选")
        applyBatchButton.translatesAutoresizingMaskIntoConstraints = false

        let topRow = NSStackView(views: [batchTitleLabel, selectAllCheckbox, makeSpacer(), applyBatchButton])
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = SipTheme.Space.s2
        topRow.translatesAutoresizingMaskIntoConstraints = false

        let bottomRow = NSStackView(views: [batchEnabledPopup, batchIntervalPopup, batchDeliveryPopup, batchImportancePopup])
        bottomRow.orientation = .horizontal
        bottomRow.alignment = .centerY
        bottomRow.spacing = SipTheme.Space.s2
        bottomRow.translatesAutoresizingMaskIntoConstraints = false

        let barStack = NSStackView(views: [topRow, bottomRow])
        barStack.orientation = .vertical
        barStack.alignment = .leading
        barStack.spacing = 8
        barStack.translatesAutoresizingMaskIntoConstraints = false
        batchBar.addSubview(barStack)
        NSLayoutConstraint.activate([
            barStack.topAnchor.constraint(equalTo: batchBar.topAnchor, constant: 10),
            barStack.bottomAnchor.constraint(equalTo: batchBar.bottomAnchor, constant: -10),
            barStack.leadingAnchor.constraint(equalTo: batchBar.leadingAnchor, constant: 12),
            barStack.trailingAnchor.constraint(equalTo: batchBar.trailingAnchor, constant: -12),
            topRow.widthAnchor.constraint(equalTo: barStack.widthAnchor),
            bottomRow.widthAnchor.constraint(lessThanOrEqualTo: barStack.widthAnchor)
        ])
    }

    private func configureBatchPopup(_ popup: NSPopUpButton,
                                     titles: [String],
                                     action: Selector,
                                     width: CGFloat,
                                     label: String) {
        popup.addItems(withTitles: titles)
        popup.selectItem(at: 0)
        popup.controlSize = .small
        popup.font = SipTheme.Font.subhead
        popup.target = self
        popup.action = action
        popup.setAccessibilityLabel(label)
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.widthAnchor.constraint(equalToConstant: width).isActive = true
    }

    private func buildRows() -> [BatchRowView] {
        var views: [BatchRowView] = []
        for (index, row) in session.rows.enumerated() {
            let view = BatchRowView(row: row,
                                    index: index,
                                    target: self,
                                    selectAction: #selector(rowSelectChanged(_:)),
                                    enabledAction: #selector(rowEnabledChanged(_:)),
                                    intervalAction: #selector(rowIntervalChanged(_:)),
                                    deliveryAction: #selector(rowDeliveryChanged(_:)),
                                    importanceAction: #selector(rowImportanceChanged(_:)))
            rowViews[row.taskID] = view
            views.append(view)
        }
        return views
    }

    private func buildFooter() {
        cancelButton.title = "取消"
        cancelButton.bezelStyle = .rounded
        cancelButton.font = SipTheme.Font.body
        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped(_:))
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.setAccessibilityLabel("取消")

        saveButton.title = "仅保存修改"
        saveButton.bezelStyle = .rounded
        saveButton.font = SipTheme.Font.body
        saveButton.target = self
        saveButton.action = #selector(saveTapped(_:))
        saveButton.translatesAutoresizingMaskIntoConstraints = false
        saveButton.setAccessibilityLabel("仅保存修改")

        confirmButton.title = "统一确认"
        confirmButton.bezelStyle = .rounded
        confirmButton.bezelColor = SipTheme.Color.brand
        confirmButton.font = SipTheme.Font.body
        confirmButton.target = self
        confirmButton.action = #selector(confirmTapped(_:))
        confirmButton.translatesAutoresizingMaskIntoConstraints = false
        confirmButton.setAccessibilityLabel("统一确认")

        keepEditingButton.title = "继续编辑"
        keepEditingButton.bezelStyle = .rounded
        keepEditingButton.font = SipTheme.Font.body
        keepEditingButton.target = self
        keepEditingButton.action = #selector(keepEditingTapped(_:))
        keepEditingButton.translatesAutoresizingMaskIntoConstraints = false
        keepEditingButton.setAccessibilityLabel("继续编辑")

        discardButton.title = "放弃修改"
        discardButton.bezelStyle = .rounded
        discardButton.font = SipTheme.Font.body
        discardButton.target = self
        discardButton.action = #selector(discardTapped(_:))
        discardButton.translatesAutoresizingMaskIntoConstraints = false
        discardButton.setAccessibilityLabel("放弃修改")

        doneButton.title = "完成"
        doneButton.bezelStyle = .rounded
        doneButton.bezelColor = SipTheme.Color.brand
        doneButton.font = SipTheme.Font.body
        doneButton.target = self
        doneButton.action = #selector(doneTapped(_:))
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        doneButton.setAccessibilityLabel("完成")

        for button in [cancelButton, saveButton, confirmButton, keepEditingButton, discardButton, doneButton] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }

        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = SipTheme.Space.s2
        footerRow.translatesAutoresizingMaskIntoConstraints = false
        footerRow.addArrangedSubview(keepEditingButton)
        footerRow.addArrangedSubview(discardButton)
        footerRow.addArrangedSubview(makeSpacer())
        footerRow.addArrangedSubview(cancelButton)
        footerRow.addArrangedSubview(saveButton)
        footerRow.addArrangedSubview(confirmButton)
        footerRow.addArrangedSubview(doneButton)
    }

    private func makeSpacer() -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return spacer
    }

    // MARK: - 颜色

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let overlayColor = SipTheme.Accessibility.reduceTransparency
                ? SipTheme.Color.overlayOpaqueBackground
                : SipTheme.Color.surfaceOverlay
            layer?.backgroundColor = overlayColor.cgColor

            cardView.layer?.backgroundColor = SipTheme.Color.overlayCardFill.cgColor
            cardView.layer?.borderColor = SipTheme.Color.overlayCardStroke.cgColor
            if let layer = cardView.layer {
                SipTheme.Shadow.apply(SipTheme.Shadow.overlayCard, to: layer)
            }

            badgeView.layer?.backgroundColor = SipTheme.Color.overlayBadgeFill.cgColor
            badgeIcon.contentTintColor = SipTheme.Color.overlayBadgeTint
            badgeLabel.textColor = SipTheme.Color.overlayBadgeTint

            titleLabel.textColor = SipTheme.Color.textOnOverlay
            subtitleLabel.textColor = SipTheme.Color.textOnOverlaySecondary
            summaryLabel.textColor = SipTheme.Color.textOnOverlaySecondary

            batchBar.layer?.backgroundColor = SipTheme.Color.overlayListRowFill.cgColor
            batchBar.layer?.borderColor = SipTheme.Color.overlayListRowStroke.cgColor
            batchTitleLabel.textColor = SipTheme.Color.textOnOverlay
            selectAllCheckbox.contentTintColor = SipTheme.Color.textOnOverlay

            for rowView in rowViews.values {
                rowView.applyColors()
            }
            refreshFeedback()
        }
    }

    // MARK: - 刷新

    private func refreshAll() {
        for row in session.rows {
            rowViews[row.taskID]?.apply(row: row, selected: session.isSelected(row.taskID))
        }
        refreshChrome()
    }

    private func refreshRow(_ taskID: TaskID) {
        guard let row = session.row(taskID) else { return }
        rowViews[taskID]?.apply(row: row, selected: session.isSelected(taskID))
    }

    private func refreshChrome() {
        summaryLabel.stringValue = "共 \(session.rows.count) 项 · 已选 \(session.selectedCount) 项 · 已修改 \(session.dirtyCount) 项"

        switch session.allSelected {
        case true: selectAllCheckbox.state = .on
        case false: selectAllCheckbox.state = session.someSelected ? .mixed : .off
        }

        applyBatchButton.isEnabled = session.canApplyBatch
        applyBatchButton.title = session.selectedCount > 0 ? "应用到已选（\(session.selectedCount)）" : "应用到已选"
        saveButton.isEnabled = session.hasChanges
        confirmButton.title = session.hasPendingConfirm
            ? "统一确认（\(session.pendingCheckpointIDs.count) 条待处理）"
            : "统一确认"

        let phase = session.phase
        let showsSaved: Bool = {
            if case .saved = phase { return true }
            return false
        }()
        let showsDiscard = phase == .discardConfirm
        let showsEditing: Bool = {
            switch phase {
            case .editing, .failed: return true
            default: return false
            }
        }()

        cancelButton.isHidden = !showsEditing
        saveButton.isHidden = !showsEditing
        confirmButton.isHidden = !showsEditing
        keepEditingButton.isHidden = !showsDiscard
        discardButton.isHidden = !showsDiscard
        doneButton.isHidden = !showsSaved

        refreshFeedback()
    }

    private func refreshFeedback() {
        guard let feedback = session.currentFeedback else {
            feedbackLabel.isHidden = true
            feedbackLabel.stringValue = ""
            return
        }
        feedbackLabel.isHidden = false
        feedbackLabel.stringValue = feedback.text
        switch feedback.kind {
        case .info: feedbackLabel.textColor = SipTheme.Color.brand
        case .success: feedbackLabel.textColor = SipTheme.Color.success
        case .warning: feedbackLabel.textColor = SipTheme.Color.warning
        case .error: feedbackLabel.textColor = SipTheme.Color.danger
        }
    }

    // MARK: - 选择与批量操作

    @objc private func selectAllChanged(_ sender: NSButton) {
        session.setAllSelected(sender.state == .on)
        refreshAll()
    }

    @objc private func rowSelectChanged(_ sender: NSButton) {
        guard let taskID = taskID(for: sender) else { return }
        session.setSelected(taskID, sender.state == .on)
        refreshRow(taskID)
        refreshChrome()
    }

    @objc private func batchEnabledChanged(_ sender: NSPopUpButton) {
        switch sender.indexOfSelectedItem {
        case 1: session.batchEnabled = true
        case 2: session.batchEnabled = false
        default: session.batchEnabled = nil
        }
        session.clearBatchFeedback()
        refreshChrome()
    }

    @objc private func batchIntervalChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        session.batchInterval = index > 0 ? ReminderBatchCenter.intervalOptions[index - 1] : nil
        session.clearBatchFeedback()
        refreshChrome()
    }

    @objc private func batchDeliveryChanged(_ sender: NSPopUpButton) {
        let modes = ReminderDeliveryMode.allCases
        let index = sender.indexOfSelectedItem - 1
        session.batchDelivery = (index >= 0 && index < modes.count) ? modes[index] : nil
        session.clearBatchFeedback()
        refreshChrome()
    }

    @objc private func batchImportanceChanged(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem
        session.batchImportance = (1...3).contains(index) ? index : nil
        session.clearBatchFeedback()
        refreshChrome()
    }

    @objc private func applyBatchTapped(_ sender: NSButton) {
        session.applyBatchToSelection()
        refreshAll()
    }

    // MARK: - 单行编辑

    @objc private func rowEnabledChanged(_ sender: NSButton) {
        guard let taskID = taskID(for: sender) else { return }
        session.setEnabled(taskID, sender.state == .on)
        refreshRow(taskID)
        refreshChrome()
    }

    @objc private func rowIntervalChanged(_ sender: NSPopUpButton) {
        guard let taskID = taskID(for: sender), let row = session.row(taskID) else { return }
        let index = sender.indexOfSelectedItem
        guard index >= 0, index < row.intervalOptions.count else { return }
        session.setInterval(taskID, row.intervalOptions[index])
        refreshRow(taskID)
        refreshChrome()
    }

    @objc private func rowDeliveryChanged(_ sender: NSPopUpButton) {
        guard let taskID = taskID(for: sender) else { return }
        let modes = ReminderDeliveryMode.allCases
        let index = sender.indexOfSelectedItem
        guard index >= 0, index < modes.count else { return }
        session.setDeliveryMode(taskID, modes[index])
        refreshRow(taskID)
        refreshChrome()
    }

    @objc private func rowImportanceChanged(_ sender: NSPopUpButton) {
        guard let taskID = taskID(for: sender) else { return }
        session.setImportance(taskID, sender.indexOfSelectedItem + 1)
        refreshRow(taskID)
        refreshChrome()
    }

    private func taskID(for sender: NSView) -> TaskID? {
        let index = sender.tag
        guard index >= 0, index < session.rows.count else { return nil }
        return session.rows[index].taskID
    }

    // MARK: - 保存 / 统一确认 / 取消

    @objc private func saveTapped(_ sender: NSButton) {
        submit(confirmPending: false)
    }

    @objc private func confirmTapped(_ sender: NSButton) {
        submit(confirmPending: true)
    }

    private func submit(confirmPending: Bool) {
        switch session.phase {
        case .editing, .failed: break
        default: return
        }
        let submission = session.prepareSubmission(confirmPending: confirmPending)
        let outcome = onSubmit(submission)
        if outcome.success {
            session.markSaved(outcome.message)
            refreshChrome()
            scheduleAutoClose()
        } else {
            session.markFailed(outcome.message)
            refreshChrome()
        }
    }

    @objc private func cancelTapped(_ sender: NSButton) {
        if session.requestCancel() {
            finish(cancelled: true)
        } else {
            refreshChrome()
        }
    }

    @objc private func keepEditingTapped(_ sender: NSButton) {
        session.keepEditing()
        refreshChrome()
    }

    @objc private func discardTapped(_ sender: NSButton) {
        session.confirmDiscard()
        finish(cancelled: true)
    }

    @objc private func doneTapped(_ sender: NSButton) {
        finish(cancelled: false)
    }

    private func scheduleAutoClose() {
        autoCloseTask?.cancel()
        autoCloseTask = Task { [weak self] in
            try? await ContinuousClock().sleep(for: .seconds(2.2))
            guard !Task.isCancelled, let self = self else { return }
            if case .saved = self.session.phase {
                self.finish(cancelled: false)
            }
        }
    }

    private func finish(cancelled: Bool) {
        guard !didClose else { return }
        didClose = true
        autoCloseTask?.cancel()
        autoCloseTask = nil
        onClose(cancelled)
    }
}

// MARK: - 单行视图

/// 统一提醒列表中一行：勾选框 + 图标 + 名称/状态 + 已修改标记 + 四个可编辑控件。
@MainActor
private final class BatchRowView: NSView {

    private let selectCheckbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let dirtyTag = NSView()
    private let dirtyLabel = NSTextField(labelWithString: "已修改")
    private let enabledCheckbox = NSButton(checkboxWithTitle: "启用", target: nil, action: nil)
    private let intervalPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let deliveryPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let importancePopup = NSPopUpButton(frame: .zero, pullsDown: false)

    private var isSelected = false
    private var isEnabled = true

    init(row: ReminderBatchRow,
         index: Int,
         target: AnyObject,
         selectAction: Selector,
         enabledAction: Selector,
         intervalAction: Selector,
         deliveryAction: Selector,
         importanceAction: Selector) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = SipTheme.Radius.overlayListRow
        layer?.borderWidth = 1
        heightAnchor.constraint(equalToConstant: 46).isActive = true

        selectCheckbox.target = target
        selectCheckbox.action = selectAction
        selectCheckbox.tag = index
        selectCheckbox.controlSize = .small
        selectCheckbox.setAccessibilityLabel("选择 \(row.displayName)")
        selectCheckbox.toolTip = "批量选择"
        selectCheckbox.translatesAutoresizingMaskIntoConstraints = false

        iconView.translatesAutoresizingMaskIntoConstraints = false
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        iconView.image = NSImage(systemSymbolName: row.symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)
        iconView.setAccessibilityElement(false)

        nameLabel.stringValue = row.displayName
        nameLabel.font = SipTheme.Font.body
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = SipTheme.Font.caption
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        dirtyLabel.font = SipTheme.Font.footnote
        dirtyLabel.translatesAutoresizingMaskIntoConstraints = false
        dirtyTag.wantsLayer = true
        dirtyTag.layer?.cornerRadius = 5
        dirtyTag.layer?.masksToBounds = true
        dirtyTag.translatesAutoresizingMaskIntoConstraints = false
        dirtyTag.setContentHuggingPriority(.required, for: .horizontal)
        dirtyTag.setContentCompressionResistancePriority(.required, for: .horizontal)
        dirtyTag.addSubview(dirtyLabel)
        NSLayoutConstraint.activate([
            dirtyLabel.topAnchor.constraint(equalTo: dirtyTag.topAnchor, constant: 2),
            dirtyLabel.bottomAnchor.constraint(equalTo: dirtyTag.bottomAnchor, constant: -2),
            dirtyLabel.leadingAnchor.constraint(equalTo: dirtyTag.leadingAnchor, constant: 6),
            dirtyLabel.trailingAnchor.constraint(equalTo: dirtyTag.trailingAnchor, constant: -6)
        ])

        enabledCheckbox.target = target
        enabledCheckbox.action = enabledAction
        enabledCheckbox.tag = index
        enabledCheckbox.controlSize = .small
        enabledCheckbox.font = SipTheme.Font.subhead
        enabledCheckbox.setAccessibilityLabel("启用 \(row.displayName)")
        enabledCheckbox.translatesAutoresizingMaskIntoConstraints = false

        configurePopup(intervalPopup,
                       titles: row.intervalOptions.map { "\($0) 分钟" },
                       target: target, action: intervalAction, tag: index, width: 94,
                       label: "\(row.displayName) 提醒间隔")
        configurePopup(deliveryPopup,
                       titles: ReminderDeliveryMode.allCases.map(\.displayName),
                       target: target, action: deliveryAction, tag: index, width: 118,
                       label: "\(row.displayName) 投递方式")
        configurePopup(importancePopup,
                       titles: (1...3).map { ReminderBatchCenter.stars($0) },
                       target: target, action: importanceAction, tag: index, width: 76,
                       label: "\(row.displayName) 重要度")

        let textStack = NSStackView(views: [nameLabel, statusLabel])
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 1
        textStack.translatesAutoresizingMaskIntoConstraints = false

        let rowStack = NSStackView(views: [selectCheckbox, iconView, textStack, dirtyTag,
                                           enabledCheckbox, intervalPopup, deliveryPopup, importancePopup])
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = SipTheme.Space.s2
        rowStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rowStack)
        NSLayoutConstraint.activate([
            rowStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            rowStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            rowStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),
            selectCheckbox.widthAnchor.constraint(equalToConstant: 18)
        ])

        apply(row: row, selected: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configurePopup(_ popup: NSPopUpButton,
                                titles: [String],
                                target: AnyObject,
                                action: Selector,
                                tag: Int,
                                width: CGFloat,
                                label: String) {
        popup.addItems(withTitles: titles)
        popup.controlSize = .small
        popup.font = SipTheme.Font.subhead
        popup.target = target
        popup.action = action
        popup.tag = tag
        popup.setAccessibilityLabel(label)
        popup.translatesAutoresizingMaskIntoConstraints = false
        popup.widthAnchor.constraint(equalToConstant: width).isActive = true
    }

    func apply(row: ReminderBatchRow, selected: Bool) {
        isSelected = selected
        isEnabled = row.draft.enabled
        selectCheckbox.state = selected ? .on : .off
        nameLabel.stringValue = row.displayName
        statusLabel.stringValue = row.statusDisplay
        dirtyTag.isHidden = !row.isDirty
        enabledCheckbox.state = row.draft.enabled ? .on : .off
        if let index = row.intervalOptions.firstIndex(of: row.draft.intervalMinutes) {
            intervalPopup.selectItem(at: index)
        }
        if let index = ReminderDeliveryMode.allCases.firstIndex(of: row.draft.deliveryMode) {
            deliveryPopup.selectItem(at: index)
        }
        importancePopup.selectItem(at: max(0, min(2, row.draft.importance - 1)))
        nameLabel.textColor = row.draft.enabled ? SipTheme.Color.textOnOverlay : SipTheme.Color.textOnOverlaySecondary
        statusLabel.textColor = row.draft.enabled ? SipTheme.Color.textOnOverlaySecondary : SipTheme.Color.textTertiary
        applyColors()
    }

    func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = (isSelected
                ? SipTheme.Color.brandSoft
                : SipTheme.Color.overlayListRowFill).cgColor
            layer?.borderColor = (isSelected
                ? SipTheme.Color.brand
                : SipTheme.Color.overlayListRowStroke).cgColor
            iconView.contentTintColor = isEnabled ? SipTheme.Color.overlayBadgeTint : SipTheme.Color.textTertiary
            dirtyTag.layer?.backgroundColor = SipTheme.Color.overlayBadgeFill.cgColor
            dirtyLabel.textColor = SipTheme.Color.overlayBadgeTint
            nameLabel.textColor = isEnabled ? SipTheme.Color.textOnOverlay : SipTheme.Color.textOnOverlaySecondary
            switch isEnabled {
            case true: statusLabel.textColor = SipTheme.Color.textOnOverlaySecondary
            case false: statusLabel.textColor = SipTheme.Color.textTertiary
            }
            selectCheckbox.contentTintColor = SipTheme.Color.textOnOverlaySecondary
            enabledCheckbox.contentTintColor = SipTheme.Color.textOnOverlay
        }
    }
}
