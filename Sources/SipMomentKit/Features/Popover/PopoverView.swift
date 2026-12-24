import Foundation
import AppKit
import Combine

// MARK: - 进度环视图

/// 自绘进度环（CoreGraphics）：底轨 + 进度弧 + 中心文案 + 暂停标记。
/// 注意：不要复用 `ProgressRingRenderer.ringImage`（那是 18px 菜单栏模板图）。
@MainActor
final class ProgressRingView: NSView {

    private let drankLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")

    private var progress: Double = 0
    private var isPaused: Bool = false
    private var isGoalReached: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setupLabels()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupLabels() {
        drankLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .semibold)
        drankLabel.textColor = NSColor.labelColor
        drankLabel.alignment = .center
        drankLabel.lineBreakMode = .byTruncatingTail
        drankLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = NSFont.systemFont(ofSize: 11)
        subtitleLabel.textColor = NSColor.secondaryLabelColor
        subtitleLabel.alignment = .center
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let inner = NSStackView(views: [drankLabel, subtitleLabel])
        inner.orientation = .vertical
        inner.alignment = .centerX
        inner.spacing = 2
        inner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(inner)

        NSLayoutConstraint.activate([
            inner.centerXAnchor.constraint(equalTo: centerXAnchor),
            inner.centerYAnchor.constraint(equalTo: centerYAnchor),
            drankLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 112),
            subtitleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 118),
        ])
    }

    /// 用最新快照刷新环与中心文案。
    func configure(with snapshot: ProgressSnapshot) {
        progress = min(max(snapshot.achievement, 0), 1)
        isPaused = snapshot.isPaused
        isGoalReached = snapshot.isGoalReached

        drankLabel.stringValue = "已喝 \(snapshot.drankMl) ml"
        if snapshot.isPaused {
            drankLabel.textColor = NSColor.secondaryLabelColor
            subtitleLabel.stringValue = "已暂停 · 目标 \(snapshot.goalMl) ml"
            subtitleLabel.textColor = NSColor.systemOrange
        } else if snapshot.isGoalReached {
            drankLabel.textColor = NSColor.systemGreen
            subtitleLabel.stringValue = snapshot.overMl > 0
                ? "今日达标 · 超出 \(snapshot.overMl) ml"
                : "今日达标"
            subtitleLabel.textColor = NSColor.systemGreen
        } else {
            drankLabel.textColor = NSColor.labelColor
            subtitleLabel.stringValue = "目标 \(snapshot.goalMl) ml · \(snapshot.percent)%"
            subtitleLabel.textColor = NSColor.secondaryLabelColor
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let lineWidth: CGFloat = 9
        let side = min(bounds.width, bounds.height)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max((side - lineWidth) / 2, 1)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)

        // 底轨
        let trackColor = isPaused
            ? NSColor.systemGray.withAlphaComponent(0.22)
            : NSColor.controlAccentColor.withAlphaComponent(0.16)
        ctx.setStrokeColor(trackColor.cgColor)
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        ctx.strokePath()

        // 进度弧（从 12 点方向顺时针）
        let clamped = min(max(progress, 0), 1)
        if clamped > 0.001 {
            let color: NSColor
            if isPaused {
                color = NSColor.systemGray
            } else if isGoalReached {
                color = NSColor.systemGreen
            } else {
                color = NSColor.controlAccentColor
            }
            ctx.setStrokeColor(color.cgColor)
            let start = CGFloat.pi / 2
            let end = start - 2 * CGFloat.pi * CGFloat(clamped)
            ctx.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: true)
            ctx.strokePath()
        }

        // 暂停标记：右上角小圆徽章 + 双竖线
        if isPaused {
            let offset = radius * 0.7071
            let bx = center.x + offset
            let by = center.y + offset
            let badgeRadius: CGFloat = 8
            ctx.setFillColor(NSColor.systemOrange.cgColor)
            ctx.fillEllipse(in: CGRect(x: bx - badgeRadius, y: by - badgeRadius,
                                       width: badgeRadius * 2, height: badgeRadius * 2))
            ctx.setFillColor(NSColor.white.cgColor)
            let barWidth: CGFloat = 2.2
            let barHeight: CGFloat = 8
            ctx.fill(CGRect(x: bx - 3.6, y: by - barHeight / 2, width: barWidth, height: barHeight))
            ctx.fill(CGRect(x: bx + 1.4, y: by - barHeight / 2, width: barWidth, height: barHeight))
        }
    }
}

// MARK: - Popover 主视图

/// 纯 AppKit 实现的 Popover 主面板（336 × 560）。
/// 订阅 AppModel 的 Combine 发布者，任何数据变化都统一走 `refreshAll()` 刷新 UI。
@MainActor
final class PopoverView: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    private let model: AppModel
    private var cancellables = Set<AnyCancellable>()

    // 顶部
    private let dateLabel = NSTextField(labelWithString: "")
    // 进度环
    private let ringView = ProgressRingView(frame: .zero)
    // 关键数字
    private let drankValueLabel = NSTextField(labelWithString: "")
    private let goalValueLabel = NSTextField(labelWithString: "")
    private let shortfallValueLabel = NSTextField(labelWithString: "")
    private let shortfallCaptionLabel = NSTextField(labelWithString: "")
    private let expectedLabel = NSTextField(labelWithString: "")
    // 下次提醒 / 暂停
    private let nextReminderLabel = NSTextField(labelWithString: "")
    private let pauseRowStack = NSStackView()
    private var pauseRowState: Bool?
    // 一键静默 / 专注模式
    private let wellnessRowStack = NSStackView()
    private var wellnessRowState: String?
    // 快捷记录
    private let quickAddSection = NSStackView()
    private var quickAddValues: [Int]?
    // 自定义输入
    private let customField = NSTextField()
    private let undoButton = NSButton()
    // 今日记录列表
    private let entriesSection = NSStackView()
    private let entriesContainer = NSView()
    private let entriesScrollView = NSScrollView()
    private let entriesTableView = NSTableView()
    private let entriesEmptyLabel = NSTextField(labelWithString: "今天还没有记录")
    private let entriesCountLabel = NSTextField(labelWithString: "")
    private var displayedEntries: [IntakeEntry] = []
    private var entriesInitialized = false
    // 通知权限提示条
    private let bannerView = NSView()
    private let bannerLabel = NSTextField(labelWithString: "")
    private let bannerButton = NSButton()
    private var bannerWidthConstraint: NSLayoutConstraint?
    private var bannerHiddenState: Bool?
    // 严格模式状态
    private let strictLabel = NSTextField(labelWithString: "")
    private var strictWidthConstraint: NSLayoutConstraint?
    private var strictHiddenState: Bool?
    // Toast
    private let toastContainer = NSView()
    private let toastLabel = NSTextField(labelWithString: "")
    // 底部
    private let footerDivider = NSView()

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let frame = NSRect(x: 0, y: 0, width: 336, height: 560)
        view = NSView(frame: frame)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        setupUI()
        bind()
        refreshAll()
        updateLayerColors()
    }

    // MARK: - 搭建 UI

    private func setupUI() {
        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.alignment = .centerX
        rootStack.spacing = 7
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(rootStack)

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 10),
            rootStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            rootStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            rootStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
        ])

        // 1) 顶部：标题 + 日期
        let header = makeHorizontalStack(spacing: 8)
        let titleLabel = makeLabel("饮刻", font: NSFont.systemFont(ofSize: 16, weight: .semibold))
        dateLabel.font = NSFont.systemFont(ofSize: 11)
        dateLabel.textColor = NSColor.secondaryLabelColor
        dateLabel.alignment = .right
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        let headerSpacer = makeSpacer()
        header.addArrangedSubview(titleLabel)
        header.addArrangedSubview(headerSpacer)
        header.addArrangedSubview(dateLabel)
        rootStack.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // 2) 进度环
        ringView.widthAnchor.constraint(equalToConstant: 120).isActive = true
        ringView.heightAnchor.constraint(equalToConstant: 120).isActive = true
        rootStack.addArrangedSubview(ringView)

        // 3) 关键数字行 + 期望值
        let drankCell = makeStatCell(value: drankValueLabel, caption: makeCaptionLabel("已喝"))
        let goalCell = makeStatCell(value: goalValueLabel, caption: makeCaptionLabel("目标"))
        shortfallCaptionLabel.stringValue = "还差"
        shortfallCaptionLabel.font = NSFont.systemFont(ofSize: 11)
        shortfallCaptionLabel.textColor = NSColor.secondaryLabelColor
        shortfallCaptionLabel.alignment = .center
        shortfallCaptionLabel.translatesAutoresizingMaskIntoConstraints = false
        let shortfallCell = makeStatCell(value: shortfallValueLabel, caption: shortfallCaptionLabel)

        let statsRow = makeHorizontalStack(spacing: 4)
        statsRow.distribution = .fillEqually
        statsRow.addArrangedSubview(drankCell)
        statsRow.addArrangedSubview(goalCell)
        statsRow.addArrangedSubview(shortfallCell)

        expectedLabel.font = NSFont.systemFont(ofSize: 11)
        expectedLabel.textColor = NSColor.secondaryLabelColor
        expectedLabel.alignment = .center
        expectedLabel.translatesAutoresizingMaskIntoConstraints = false

        let summarySection = NSStackView()
        summarySection.orientation = .vertical
        summarySection.alignment = .centerX
        summarySection.spacing = 2
        summarySection.translatesAutoresizingMaskIntoConstraints = false
        summarySection.addArrangedSubview(statsRow)
        summarySection.addArrangedSubview(expectedLabel)
        rootStack.addArrangedSubview(summarySection)
        summarySection.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        statsRow.widthAnchor.constraint(equalTo: summarySection.widthAnchor).isActive = true

        // 4) 下次提醒 / 暂停状态文案
        nextReminderLabel.font = NSFont.systemFont(ofSize: 12)
        nextReminderLabel.textColor = NSColor.secondaryLabelColor
        nextReminderLabel.alignment = .left
        nextReminderLabel.lineBreakMode = .byTruncatingTail
        nextReminderLabel.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(nextReminderLabel)
        nextReminderLabel.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // 8) 暂停控制行（未暂停：暂停 1 小时 / 暂停今天；已暂停：恢复）
        pauseRowStack.orientation = .horizontal
        pauseRowStack.alignment = .centerY
        pauseRowStack.distribution = .fillEqually
        pauseRowStack.spacing = 8
        pauseRowStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(pauseRowStack)
        pauseRowStack.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        pauseRowStack.heightAnchor.constraint(equalToConstant: 26).isActive = true

        // 8.1) 一键静默 / 专注模式
        wellnessRowStack.orientation = .horizontal
        wellnessRowStack.alignment = .centerY
        wellnessRowStack.distribution = .fillEqually
        wellnessRowStack.spacing = 8
        wellnessRowStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(wellnessRowStack)
        wellnessRowStack.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        wellnessRowStack.heightAnchor.constraint(equalToConstant: 26).isActive = true

        // 5) 快捷记录按钮（随 settings 动态重建）
        quickAddSection.orientation = .vertical
        quickAddSection.alignment = .leading
        quickAddSection.spacing = 6
        quickAddSection.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(quickAddSection)
        quickAddSection.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // 6) 自定义输入行
        customField.placeholderString = "自定义 ml..."
        customField.font = NSFont.systemFont(ofSize: 12)
        customField.target = self
        customField.action = #selector(customFieldAction(_:))
        customField.translatesAutoresizingMaskIntoConstraints = false
        customField.setContentHuggingPriority(.init(1), for: .horizontal)
        customField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        customField.widthAnchor.constraint(greaterThanOrEqualToConstant: 70).isActive = true
        customField.heightAnchor.constraint(equalToConstant: 24).isActive = true

        let logButton = NSButton(title: "记录", target: self, action: #selector(customLog))
        logButton.bezelStyle = .rounded
        logButton.font = NSFont.systemFont(ofSize: 12)
        logButton.translatesAutoresizingMaskIntoConstraints = false

        undoButton.title = "撤销上次"
        undoButton.bezelStyle = .inline
        undoButton.font = NSFont.systemFont(ofSize: 12)
        undoButton.target = self
        undoButton.action = #selector(undoLast)
        undoButton.translatesAutoresizingMaskIntoConstraints = false
        undoButton.isEnabled = false

        let customRow = makeHorizontalStack(spacing: 6)
        customRow.addArrangedSubview(customField)
        customRow.addArrangedSubview(logButton)
        customRow.addArrangedSubview(undoButton)
        rootStack.addArrangedSubview(customRow)
        customRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        customRow.heightAnchor.constraint(equalToConstant: 26).isActive = true

        // 7) 今日记录列表
        let entriesHeader = makeHorizontalStack(spacing: 6)
        let entriesTitle = makeLabel("今日记录", font: NSFont.systemFont(ofSize: 12, weight: .semibold))
        entriesTitle.textColor = NSColor.secondaryLabelColor
        entriesCountLabel.font = NSFont.systemFont(ofSize: 11)
        entriesCountLabel.textColor = NSColor.secondaryLabelColor
        entriesCountLabel.alignment = .right
        entriesCountLabel.translatesAutoresizingMaskIntoConstraints = false
        let entriesSpacer = makeSpacer()
        entriesHeader.addArrangedSubview(entriesTitle)
        entriesHeader.addArrangedSubview(entriesSpacer)
        entriesHeader.addArrangedSubview(entriesCountLabel)

        setupEntriesList()

        entriesSection.orientation = .vertical
        entriesSection.alignment = .leading
        entriesSection.spacing = 4
        entriesSection.translatesAutoresizingMaskIntoConstraints = false
        entriesSection.addArrangedSubview(entriesHeader)
        entriesSection.addArrangedSubview(entriesContainer)
        rootStack.addArrangedSubview(entriesSection)
        entriesSection.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        entriesHeader.widthAnchor.constraint(equalTo: entriesSection.widthAnchor).isActive = true
        entriesContainer.widthAnchor.constraint(equalTo: entriesSection.widthAnchor).isActive = true
        entriesContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        entriesSection.setContentHuggingPriority(.init(1), for: .vertical)
        entriesContainer.setContentHuggingPriority(.init(1), for: .vertical)

        // 9) 通知权限提示条
        bannerView.wantsLayer = true
        bannerView.layer?.cornerRadius = 6
        bannerView.layer?.borderWidth = 0.5
        bannerView.translatesAutoresizingMaskIntoConstraints = false

        bannerLabel.stringValue = "通知未授权，已降级为菜单栏角标提醒"
        bannerLabel.font = NSFont.systemFont(ofSize: 11)
        bannerLabel.textColor = NSColor.labelColor
        bannerLabel.lineBreakMode = .byWordWrapping
        bannerLabel.maximumNumberOfLines = 2
        bannerLabel.cell?.wraps = true
        bannerLabel.cell?.isScrollable = false
        bannerLabel.translatesAutoresizingMaskIntoConstraints = false
        bannerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        bannerLabel.setContentHuggingPriority(.init(1), for: .horizontal)

        bannerButton.title = "请求权限"
        bannerButton.bezelStyle = .rounded
        bannerButton.controlSize = .small
        bannerButton.font = NSFont.systemFont(ofSize: 11)
        bannerButton.target = self
        bannerButton.action = #selector(notificationBannerAction)
        bannerButton.translatesAutoresizingMaskIntoConstraints = false
        bannerButton.setContentHuggingPriority(.required, for: .horizontal)
        bannerButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let bannerStack = makeHorizontalStack(spacing: 8)
        bannerStack.addArrangedSubview(bannerLabel)
        bannerStack.addArrangedSubview(bannerButton)
        bannerView.addSubview(bannerStack)
        NSLayoutConstraint.activate([
            bannerStack.topAnchor.constraint(equalTo: bannerView.topAnchor, constant: 7),
            bannerStack.bottomAnchor.constraint(equalTo: bannerView.bottomAnchor, constant: -7),
            bannerStack.leadingAnchor.constraint(equalTo: bannerView.leadingAnchor, constant: 8),
            bannerStack.trailingAnchor.constraint(equalTo: bannerView.trailingAnchor, constant: -8),
        ])
        rootStack.addArrangedSubview(bannerView)
        let bannerWidth = bannerView.widthAnchor.constraint(equalTo: rootStack.widthAnchor)
        bannerWidthConstraint = bannerWidth
        bannerWidth.isActive = true

        // 10) 严格模式状态小字
        strictLabel.font = NSFont.systemFont(ofSize: 11)
        strictLabel.textColor = NSColor.secondaryLabelColor
        strictLabel.alignment = .center
        strictLabel.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(strictLabel)
        let strictWidth = strictLabel.widthAnchor.constraint(equalTo: rootStack.widthAnchor)
        strictWidthConstraint = strictWidth
        strictWidth.isActive = true

        // 12) 底部：分隔线 + 设置 / 退出
        footerDivider.wantsLayer = true
        footerDivider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        rootStack.addArrangedSubview(footerDivider)
        footerDivider.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true
        footerDivider.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let settingsButton = NSButton(title: "设置", target: self, action: #selector(openSettings))
        settingsButton.bezelStyle = .inline
        settingsButton.font = NSFont.systemFont(ofSize: 12)
        settingsButton.translatesAutoresizingMaskIntoConstraints = false

        let exitButton = NSButton(title: "收起到后台", target: self, action: #selector(collapseToBackground))
        exitButton.bezelStyle = .inline
        exitButton.font = NSFont.systemFont(ofSize: 12)
        exitButton.toolTip = "收起到后台常驻运行；右键菜单栏图标可「彻底退出」"
        exitButton.translatesAutoresizingMaskIntoConstraints = false

        let footerRow = makeHorizontalStack(spacing: 8)
        footerRow.addArrangedSubview(settingsButton)
        footerRow.addArrangedSubview(makeSpacer())
        footerRow.addArrangedSubview(exitButton)
        rootStack.addArrangedSubview(footerRow)
        footerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor).isActive = true

        // 11) Toast：悬浮在底部（页脚上方）
        toastContainer.wantsLayer = true
        toastContainer.layer?.cornerRadius = 8
        toastContainer.translatesAutoresizingMaskIntoConstraints = false
        toastContainer.isHidden = true

        toastLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        toastLabel.textColor = NSColor.windowBackgroundColor
        toastLabel.alignment = .center
        toastLabel.lineBreakMode = .byWordWrapping
        toastLabel.maximumNumberOfLines = 3
        toastLabel.cell?.wraps = true
        toastLabel.cell?.isScrollable = false
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        toastContainer.addSubview(toastLabel)
        view.addSubview(toastContainer)

        NSLayoutConstraint.activate([
            toastLabel.topAnchor.constraint(equalTo: toastContainer.topAnchor, constant: 8),
            toastLabel.bottomAnchor.constraint(equalTo: toastContainer.bottomAnchor, constant: -8),
            toastLabel.leadingAnchor.constraint(equalTo: toastContainer.leadingAnchor, constant: 10),
            toastLabel.trailingAnchor.constraint(equalTo: toastContainer.trailingAnchor, constant: -10),
            toastContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            toastContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            toastContainer.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -6),
        ])
    }

    private func setupEntriesList() {
        entriesContainer.wantsLayer = true
        entriesContainer.layer?.cornerRadius = 6
        entriesContainer.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("entry"))
        column.title = ""
        column.resizingMask = .autoresizingMask
        entriesTableView.addTableColumn(column)
        entriesTableView.headerView = nil
        entriesTableView.rowHeight = 24
        entriesTableView.intercellSpacing = NSSize(width: 0, height: 0)
        entriesTableView.backgroundColor = .clear
        entriesTableView.selectionHighlightStyle = .none
        entriesTableView.allowsMultipleSelection = false
        entriesTableView.allowsEmptySelection = true
        entriesTableView.usesAlternatingRowBackgroundColors = false
        entriesTableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        entriesTableView.autoresizingMask = [.width]
        entriesTableView.frame = NSRect(x: 0, y: 0, width: 300, height: 0)
        entriesTableView.delegate = self
        entriesTableView.dataSource = self

        entriesScrollView.documentView = entriesTableView
        entriesScrollView.hasVerticalScroller = true
        entriesScrollView.hasHorizontalScroller = false
        entriesScrollView.autohidesScrollers = true
        entriesScrollView.drawsBackground = false
        entriesScrollView.contentView.drawsBackground = false
        entriesScrollView.borderType = .noBorder
        entriesScrollView.translatesAutoresizingMaskIntoConstraints = false
        entriesContainer.addSubview(entriesScrollView)

        entriesEmptyLabel.font = NSFont.systemFont(ofSize: 12)
        entriesEmptyLabel.textColor = NSColor.secondaryLabelColor
        entriesEmptyLabel.alignment = .center
        entriesEmptyLabel.translatesAutoresizingMaskIntoConstraints = false
        entriesContainer.addSubview(entriesEmptyLabel)

        NSLayoutConstraint.activate([
            entriesScrollView.topAnchor.constraint(equalTo: entriesContainer.topAnchor, constant: 2),
            entriesScrollView.bottomAnchor.constraint(equalTo: entriesContainer.bottomAnchor, constant: -2),
            entriesScrollView.leadingAnchor.constraint(equalTo: entriesContainer.leadingAnchor),
            entriesScrollView.trailingAnchor.constraint(equalTo: entriesContainer.trailingAnchor),
            entriesEmptyLabel.centerXAnchor.constraint(equalTo: entriesContainer.centerXAnchor),
            entriesEmptyLabel.centerYAnchor.constraint(equalTo: entriesContainer.centerYAnchor),
        ])
    }

    // MARK: - 布局辅助

    private func makeHorizontalStack(spacing: CGFloat) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func makeLabel(_ text: String,
                           font: NSFont,
                           color: NSColor = .labelColor,
                           alignment: NSTextAlignment = .left) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.alignment = alignment
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func makeCaptionLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 11)
        label.textColor = NSColor.secondaryLabelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    private func makeStatCell(value: NSTextField, caption: NSTextField) -> NSStackView {
        value.font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        value.textColor = NSColor.labelColor
        value.alignment = .center
        value.lineBreakMode = .byTruncatingTail
        value.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView(views: [value, caption])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func makeSpacer() -> NSView {
        let spacer = NSView()
        spacer.translatesAutoresizingMaskIntoConstraints = false
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        spacer.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return spacer
    }

    private func makeActionButton(title: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        button.font = NSFont.systemFont(ofSize: 12)
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }

    private func clearStack(_ stack: NSStackView) {
        for subview in stack.arrangedSubviews {
            stack.removeArrangedSubview(subview)
            subview.removeFromSuperview()
        }
    }

    private func updateLayerColors() {
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            entriesContainer.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            bannerView.layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.14).cgColor
            bannerView.layer?.borderColor = NSColor.systemOrange.withAlphaComponent(0.35).cgColor
            footerDivider.layer?.backgroundColor = NSColor.separatorColor.cgColor
            toastContainer.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.92).cgColor
        }
    }

    // MARK: - 订阅

    private func bind() {
        model.progressPublisher
            .sink { [weak self] _ in self?.refreshAll() }
            .store(in: &cancellables)

        model.settingsPublisher
            .sink { [weak self] _ in self?.refreshAll() }
            .store(in: &cancellables)

        model.notificationAuthorizationPublisher
            .sink { [weak self] _ in self?.refreshAll() }
            .store(in: &cancellables)

        model.toastPublisher
            .sink { [weak self] _ in self?.refreshAll() }
            .store(in: &cancellables)
    }

    // MARK: - 刷新

    private func refreshAll() {
        let snapshot = model.progress

        // 日期
        let day = snapshot.localDate
        let weekday = day.weekday(in: Calendar.sipMoment)
        let weekdayNames = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let index = min(max(weekday - 1, 0), 6)
        dateLabel.stringValue = "\(day.month)月\(day.day)日 \(weekdayNames[index])"

        // 进度环
        ringView.configure(with: snapshot)

        // 关键数字行
        drankValueLabel.stringValue = "\(snapshot.drankMl) ml"
        goalValueLabel.stringValue = "\(snapshot.goalMl) ml"
        if snapshot.isGoalReached {
            shortfallValueLabel.stringValue = "超出 \(snapshot.overMl) ml"
            shortfallValueLabel.textColor = NSColor.systemGreen
            shortfallCaptionLabel.stringValue = "今日达标"
            shortfallCaptionLabel.textColor = NSColor.systemGreen
        } else {
            shortfallValueLabel.stringValue = "\(snapshot.shortfallMl) ml"
            shortfallValueLabel.textColor = NSColor.labelColor
            shortfallCaptionLabel.stringValue = "还差"
            shortfallCaptionLabel.textColor = NSColor.secondaryLabelColor
        }
        expectedLabel.stringValue = "当前期望 \(snapshot.expectedMl) ml"

        // 下次提醒 / 暂停文案
        if snapshot.isPaused {
            if let until = snapshot.pauseUntil {
                nextReminderLabel.stringValue = "已暂停到 \(Self.hhmm(until))"
            } else {
                nextReminderLabel.stringValue = "已暂停"
            }
            nextReminderLabel.textColor = NSColor.systemOrange
        } else {
            nextReminderLabel.textColor = NSColor.secondaryLabelColor
            if let next = snapshot.nextCheckpoint {
                let minutes = snapshot.minutesToNextCheckpoint
                    ?? max(0, Int(next.at.timeIntervalSince(snapshot.now) / 60))
                nextReminderLabel.stringValue = "下次提醒 \(Self.hhmm(next.at)) · 还有 \(minutes) 分钟"
            } else {
                nextReminderLabel.stringValue = "今日没有更多检查点"
            }
        }

        // 暂停控制行
        updatePauseRow(isPaused: snapshot.isPaused)

        // 一键静默 / 专注控制行
        updateWellnessRow()

        // 快捷记录按钮
        updateQuickAdd(values: model.settings.goal.quickAddMl)

        // 撤销按钮
        undoButton.isEnabled = snapshot.undoAvailable

        // 今日记录列表
        updateEntries(snapshot.entries)

        // 通知权限提示条
        updateNotificationBanner(model.notificationAuthorization)

        // 严格模式状态
        updateStrictLabel(enabled: snapshot.strictModeEnabled, degraded: snapshot.strictDegraded)

        // Toast
        updateToast(model.toast)
    }

    private func updatePauseRow(isPaused: Bool) {
        guard pauseRowState != isPaused else { return }
        pauseRowState = isPaused
        clearStack(pauseRowStack)
        if isPaused {
            pauseRowStack.addArrangedSubview(makeActionButton(title: "恢复", action: #selector(resumeReminders)))
        } else {
            let oneHour = makeActionButton(title: PauseScope.oneHour.displayName, action: #selector(pauseOneHour))
            let today = makeActionButton(title: PauseScope.today.displayName, action: #selector(pauseToday))
            pauseRowStack.addArrangedSubview(oneHour)
            pauseRowStack.addArrangedSubview(today)
        }
    }

    private func updateWellnessRow() {
        let silenced = model.isSilenced
        let focusing = model.isFocusSessionActive
        let key = "\(silenced)-\(focusing)"
        guard wellnessRowState != key else { return }
        wellnessRowState = key
        clearStack(wellnessRowStack)
        if silenced {
            wellnessRowStack.addArrangedSubview(makeActionButton(title: "恢复静默", action: #selector(resumeSilence)))
        } else {
            wellnessRowStack.addArrangedSubview(makeActionButton(title: "静默 2 小时", action: #selector(silenceTwoHours)))
        }
        let focusTitle = focusing ? "退出专注" : "专注中"
        wellnessRowStack.addArrangedSubview(makeActionButton(title: focusTitle, action: #selector(toggleFocusSession)))
    }

    private func updateQuickAdd(values: [Int]) {
        guard quickAddValues != values else { return }
        quickAddValues = values
        clearStack(quickAddSection)

        guard !values.isEmpty else { return }
        let perRow = values.count <= 4 ? values.count : Int(ceil(Double(values.count) / 2.0))
        var start = 0
        while start < values.count {
            let end = min(start + perRow, values.count)
            let row = makeHorizontalStack(spacing: 6)
            row.distribution = .fillEqually
            for ml in values[start..<end] {
                let button = NSButton(title: "+\(ml) ml", target: self, action: #selector(quickAddClicked(_:)))
                button.bezelStyle = .rounded
                button.font = NSFont.systemFont(ofSize: 12)
                button.tag = ml
                button.translatesAutoresizingMaskIntoConstraints = false
                row.addArrangedSubview(button)
            }
            quickAddSection.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: quickAddSection.widthAnchor).isActive = true
            row.heightAnchor.constraint(equalToConstant: 26).isActive = true
            start = end
        }
    }

    private func updateEntries(_ entries: [IntakeEntry]) {
        if entriesInitialized && displayedEntries == entries { return }
        entriesInitialized = true
        let oldCount = displayedEntries.count
        displayedEntries = entries
        entriesTableView.reloadData()

        let isEmpty = entries.isEmpty
        entriesScrollView.isHidden = isEmpty
        entriesEmptyLabel.isHidden = !isEmpty
        entriesCountLabel.stringValue = isEmpty ? "" : "共 \(entries.count) 条"

        if !isEmpty && entries.count > oldCount {
            entriesTableView.scrollRowToVisible(0)
        }
    }

    private func updateNotificationBanner(_ authorization: NotificationAuthorization) {
        let hidden = authorization.canDeliver
        guard bannerHiddenState != hidden else { return }
        bannerHiddenState = hidden
        if hidden {
            bannerWidthConstraint?.isActive = false
            bannerView.isHidden = true
        } else {
            bannerView.isHidden = false
            bannerWidthConstraint?.isActive = true
            bannerLabel.stringValue = "通知未授权，已降级为菜单栏角标提醒"
            bannerButton.title = authorization == .denied ? "去系统设置" : "请求权限"
        }
    }

    private func updateStrictLabel(enabled: Bool, degraded: Bool) {
        let hidden = !enabled
        if strictHiddenState != hidden {
            strictHiddenState = hidden
            if hidden {
                strictWidthConstraint?.isActive = false
                strictLabel.isHidden = true
            } else {
                strictLabel.isHidden = false
                strictWidthConstraint?.isActive = true
            }
        }
        guard enabled else { return }
        if degraded {
            strictLabel.stringValue = "严格模式今日已降级"
            strictLabel.textColor = NSColor.systemOrange
        } else {
            strictLabel.stringValue = "严格模式已开启"
            strictLabel.textColor = NSColor.secondaryLabelColor
        }
    }

    private func updateToast(_ message: String?) {
        if let message = message, !message.isEmpty {
            toastLabel.stringValue = message
            toastContainer.isHidden = false
        } else {
            toastContainer.isHidden = true
            toastLabel.stringValue = ""
        }
    }

    // MARK: - 格式化

    private static func hhmm(_ date: Date) -> String {
        let minute = Calendar.sipMoment.minuteOfDay(of: date)
        return MinuteOfDay(clamping: minute).hhmm
    }

    private static func entryAttributedText(_ entry: IntakeEntry) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let time = hhmm(entry.occurredAtUTC)
        result.append(NSAttributedString(string: time, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        result.append(NSAttributedString(string: "    \(entry.amountMl) ml", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.labelColor,
        ]))
        result.append(NSAttributedString(string: "  ·  \(entry.source.displayName)", attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        return result
    }

    // MARK: - NSTableViewDataSource / NSTableViewDelegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        displayedEntries.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < displayedEntries.count else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("PopoverEntryCell")
        let cell: NSTableCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            cell = reused
        } else {
            cell = makeEntryCell(identifier: identifier)
        }
        cell.textField?.attributedStringValue = Self.entryAttributedText(displayedEntries[row])
        return cell
    }

    private func makeEntryCell(identifier: NSUserInterfaceItemIdentifier) -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = identifier

        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.addSubview(label)
        cell.textField = label

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    // MARK: - 动作

    @objc private func quickAddClicked(_ sender: NSButton) {
        model.log(amountMl: sender.tag)
    }

    @objc private func customLog() {
        submitCustomAmount()
    }

    @objc private func customFieldAction(_ sender: NSTextField) {
        submitCustomAmount()
    }

    private func submitCustomAmount() {
        if let amount = Int(customField.stringValue), IntakeEntry.isValidAmount(amount) {
            model.log(amountMl: amount, source: .custom)
            customField.stringValue = ""
        } else {
            model.showToast("请输入 1–2000 ml 的整数")
        }
    }

    @objc private func undoLast() {
        model.undoLast()
    }

    @objc private func pauseOneHour() {
        model.pause(.oneHour)
    }

    @objc private func pauseToday() {
        model.pause(.today)
    }

    @objc private func resumeReminders() {
        model.resume()
    }

    @objc private func collapseToBackground() {
        model.collapseToBackground()
    }

    @objc private func silenceTwoHours() {
        model.silenceAll(hours: 2)
    }

    @objc private func resumeSilence() {
        model.resumeSilence()
    }

    @objc private func toggleFocusSession() {
        model.setFocusSessionActive(!model.isFocusSessionActive)
    }

    @objc private func notificationBannerAction() {
        switch model.notificationAuthorization {
        case .denied:
            model.openNotificationSettings()
        default:
            model.requestNotificationAuthorization()
        }
    }

    @objc private func openSettings() {
        model.openSettings()
    }
}
