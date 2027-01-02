import Foundation
import AppKit
import Combine

// MARK: - 柱状图

/// 自绘每日饮水量柱状图（CoreGraphics）：柱形 + 虚线目标线 + 日期标注。
@MainActor
final class HistoryBarChartView: NSView {

    private var summaries: [DaySummary] = []

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(summaries: [DaySummary]) {
        self.summaries = summaries
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let bounds = self.bounds
        guard bounds.width > 20, bounds.height > 20 else { return }

        let leftInset: CGFloat = 4
        let rightInset: CGFloat = 4
        let topInset: CGFloat = 16
        let bottomInset: CGFloat = 16
        let chartRect = CGRect(
            x: leftInset,
            y: topInset,
            width: max(1, bounds.width - leftInset - rightInset),
            height: max(1, bounds.height - topInset - bottomInset)
        )

        let maxTotal = summaries.map { $0.totalMl }.max() ?? 0
        let goal = summaries.map { $0.goalMl }.max() ?? 2000

        // 全部为 0 时显示空状态
        if summaries.isEmpty || maxTotal <= 0 {
            let text = "暂无记录" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: SipTheme.Font.subhead,
                .foregroundColor: SipTheme.Color.textSecondary,
            ]
            let size = text.size(withAttributes: attrs)
            text.draw(
                at: NSPoint(
                    x: chartRect.midX - size.width / 2,
                    y: chartRect.midY - size.height / 2
                ),
                withAttributes: attrs
            )
            return
        }

        let maxValue = Double(max(goal, maxTotal, 1))
        let baselineY = chartRect.maxY

        // 目标线（虚线）
        let goalY = baselineY - CGFloat(Double(goal) / maxValue) * chartRect.height
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.setStrokeColor(SipTheme.Color.textSecondary.withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.move(to: CGPoint(x: chartRect.minX, y: goalY))
            ctx.addLine(to: CGPoint(x: chartRect.maxX, y: goalY))
            ctx.strokePath()
            ctx.restoreGState()
        }

        let goalText = "目标 \(goal) ml" as NSString
        let goalAttrs: [NSAttributedString.Key: Any] = [
            .font: SipTheme.Font.caption,
            .foregroundColor: SipTheme.Color.textSecondary,
        ]
        let goalSize = goalText.size(withAttributes: goalAttrs)
        let goalTextY = max(0, goalY - goalSize.height - 1)
        goalText.draw(at: NSPoint(x: chartRect.minX + 2, y: goalTextY), withAttributes: goalAttrs)

        // 柱形
        let count = summaries.count
        let slot = chartRect.width / CGFloat(count)
        let barWidth = min(max(2, slot * 0.62), 24)

        for (index, summary) in summaries.enumerated() {
            guard summary.totalMl > 0 else { continue }
            let ratio = min(1.0, Double(summary.totalMl) / maxValue)
            let barHeight = max(2, CGFloat(ratio) * chartRect.height)
            let x = chartRect.minX + slot * CGFloat(index) + (slot - barWidth) / 2
            let rect = CGRect(x: x, y: baselineY - barHeight, width: barWidth, height: barHeight)

            let color: NSColor = summary.metGoal
                ? SipTheme.Color.brand
                : SipTheme.Color.textSecondary.withAlphaComponent(0.45)
            color.setFill()

            let radius = min(2, barWidth / 2, barHeight / 2)
            let path = CGPath(
                roundedRect: rect,
                cornerWidth: radius,
                cornerHeight: radius,
                transform: nil
            )
            if let ctx = NSGraphicsContext.current?.cgContext {
                ctx.addPath(path)
                ctx.fillPath()
            }
        }

        // 日期标注
        let dateAttrs: [NSAttributedString.Key: Any] = [
            .font: SipTheme.Font.caption,
            .foregroundColor: SipTheme.Color.textSecondary,
        ]
        for (index, summary) in summaries.enumerated() {
            let shouldLabel: Bool
            if count <= 10 {
                shouldLabel = true
            } else {
                shouldLabel = (index % 5 == 0) || (index == count - 1)
            }
            guard shouldLabel else { continue }

            let label = "\(summary.localDate.month)/\(summary.localDate.day)" as NSString
            let size = label.size(withAttributes: dateAttrs)
            let centerX = chartRect.minX + slot * (CGFloat(index) + 0.5)
            var x = centerX - size.width / 2
            x = max(0, min(x, bounds.width - size.width))
            label.draw(at: NSPoint(x: x, y: baselineY + 2), withAttributes: dateAttrs)
        }
    }
}

// MARK: - 每日列表单元格

@MainActor
final class HistoryDayCellView: NSTableCellView {

    private let dateLabel = NSTextField(labelWithString: "")
    private let amountLabel = NSTextField(labelWithString: "")
    private let percentLabel = NSTextField(labelWithString: "")
    private let metLabel = NSTextField(labelWithString: "")
    private let countLabel = NSTextField(labelWithString: "")

    private static let weekdayNames = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        let mono = SipTheme.Font.number(11)

        dateLabel.font = SipTheme.Font.number(11, weight: .medium)
        dateLabel.textColor = SipTheme.Color.textPrimary
        dateLabel.alignment = .left

        amountLabel.font = mono
        amountLabel.textColor = SipTheme.Color.textPrimary
        amountLabel.alignment = .right

        percentLabel.font = mono
        percentLabel.textColor = SipTheme.Color.textSecondary
        percentLabel.alignment = .right

        metLabel.font = SipTheme.Font.number(11, weight: .semibold)
        metLabel.alignment = .center

        countLabel.font = mono
        countLabel.textColor = SipTheme.Color.textSecondary
        countLabel.alignment = .left
        countLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [dateLabel, amountLabel, percentLabel, metLabel, countLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        amountLabel.translatesAutoresizingMaskIntoConstraints = false
        percentLabel.translatesAutoresizingMaskIntoConstraints = false
        metLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),

            dateLabel.widthAnchor.constraint(equalToConstant: 86),
            amountLabel.widthAnchor.constraint(equalToConstant: 112),
            percentLabel.widthAnchor.constraint(equalToConstant: 42),
            metLabel.widthAnchor.constraint(equalToConstant: 16),
        ])
    }

    func configure(with summary: DaySummary) {
        // weekday 为 1=周日 … 7=周六（Foundation 口径），名称表以「周日」开头，直接减 1 索引
        let weekdayIndex = summary.localDate.weekday(in: Calendar.sipMoment) - 1
        let weekday = Self.weekdayNames[max(0, min(6, weekdayIndex))]
        let dateText = String(format: "%02d-%02d %@", summary.localDate.month, summary.localDate.day, weekday)
        dateLabel.stringValue = dateText

        amountLabel.stringValue = "\(summary.totalMl) / \(summary.goalMl) ml"
        let percent = Int((summary.achievementRate * 100).rounded())
        percentLabel.stringValue = "\(percent)%"
        metLabel.stringValue = summary.metGoal ? "✓" : "—"
        metLabel.textColor = summary.metGoal ? SipTheme.Color.success : SipTheme.Color.textTertiary
        countLabel.stringValue = "\(summary.entryCount) 条"
    }
}

// MARK: - 历史记录视图

/// 纯 AppKit 实现：历史记录视图（统计 + 柱状图 + 每日列表）。
@MainActor
final class HistoryView: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    private let model: AppModel
    private var cancellables = Set<AnyCancellable>()

    private var segmentControl: NSSegmentedControl?
    private var summaryLabel: NSTextField?
    private var chartView: HistoryBarChartView?
    private var tableView: NSTableView?

    private var summaries: [DaySummary] = []
    /// 列表展示用：最近日期在前
    private var rows: [DaySummary] = []

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let frame = NSRect(x: 0, y: 0, width: 640, height: 420)
        // ThemeView：外观切换时自动重设固化颜色
        let rootView = ThemeView(frame: frame)
        rootView.backgroundColor = SipTheme.Color.surfaceCard
        view = rootView

        setupUI()
        subscribe()
        apply(model.history)
        model.refreshHistory()
    }

    private func setupUI() {
        let segment = NSSegmentedControl(labels: ["最近 7 天", "最近 30 天"],
                                         trackingMode: .selectOne,
                                         target: self,
                                         action: #selector(segmentChanged(_:)))
        segment.translatesAutoresizingMaskIntoConstraints = false
        segment.selectedSegment = model.historyRange == 30 ? 1 : 0
        view.addSubview(segment)
        segmentControl = segment

        let summary = NSTextField(labelWithString: "")
        summary.translatesAutoresizingMaskIntoConstraints = false
        summary.font = SipTheme.Font.number(11, weight: .medium)
        summary.textColor = SipTheme.Color.textSecondary
        summary.alignment = .right
        summary.lineBreakMode = .byTruncatingTail
        summary.setContentHuggingPriority(.defaultLow, for: .horizontal)
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.addSubview(summary)
        summaryLabel = summary

        let chart = HistoryBarChartView(frame: .zero)
        view.addSubview(chart)
        chartView = chart

        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder

        let table = NSTableView()
        table.headerView = nil
        table.rowHeight = 28
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.backgroundColor = .clear
        table.selectionHighlightStyle = .none
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.autoresizingMask = [.width]

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("day"))
        column.resizingMask = .autoresizingMask
        column.width = 560
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self

        scrollView.documentView = table
        view.addSubview(scrollView)
        tableView = table

        NSLayoutConstraint.activate([
            segment.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
            segment.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            segment.heightAnchor.constraint(equalToConstant: 24),

            summary.leadingAnchor.constraint(equalTo: segment.trailingAnchor, constant: 10),
            summary.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            summary.centerYAnchor.constraint(equalTo: segment.centerYAnchor),

            chart.topAnchor.constraint(equalTo: segment.bottomAnchor, constant: 6),
            chart.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            chart.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            chart.heightAnchor.constraint(equalToConstant: 120),

            scrollView.topAnchor.constraint(equalTo: chart.bottomAnchor, constant: 4),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func subscribe() {
        model.historyPublisher
            .sink { [weak self] list in
                self?.apply(list)
            }
            .store(in: &cancellables)
    }

    private func apply(_ list: [DaySummary]) {
        summaries = list
        rows = Array(list.reversed())

        if let segment = segmentControl {
            segment.selectedSegment = model.historyRange == 30 ? 1 : 0
        }

        let dayCount = list.count
        let metCount = list.filter { $0.metGoal }.count
        let avgRate = dayCount > 0
            ? list.reduce(0.0) { $0 + $1.achievementRate } / Double(dayCount)
            : 0
        let avgPercent = Int((avgRate * 100).rounded())
        let totalMl = list.reduce(0) { $0 + $1.totalMl }
        summaryLabel?.stringValue = "达标天数 \(metCount) / \(dayCount) 天 · 平均达标率 \(avgPercent)% · 总饮水 \(totalMl) ml"

        chartView?.update(summaries: list)
        tableView?.reloadData()
    }

    @objc private func segmentChanged(_ sender: NSSegmentedControl) {
        let days = sender.selectedSegment == 1 ? 30 : 7
        model.setHistoryRange(days)
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0, row < rows.count else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("HistoryDayCell")
        let cell: HistoryDayCellView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? HistoryDayCellView {
            cell = reused
        } else {
            let created = HistoryDayCellView(frame: .zero)
            created.identifier = identifier
            cell = created
        }
        cell.configure(with: rows[row])
        return cell
    }
}
