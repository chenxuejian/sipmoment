import Foundation
import AppKit
import Combine

/// 滚动视图文档视图：flipped 让内容从顶部开始排布。
private final class DiagnosticsFlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// 纯 AppKit 实现：诊断视图（完整诊断信息，可滚动）。
@MainActor
final class DiagnosticsView: NSViewController {

    private let model: AppModel
    private var cancellables = Set<AnyCancellable>()

    // 各信息行的值标签
    private var nextCheckpointLabel: NSTextField?
    private var policyDecisionLabel: NSTextField?
    private var notificationLabel: NSTextField?
    private var sleepLabel: NSTextField?
    private var todayLabel: NSTextField?
    private var launchAtLoginLabel: NSTextField?
    private var databaseLabel: NSTextField?
    private var databasePathLabel: NSTextField?
    private var quietTraceLabel: NSTextField?
    private var recentEventsLabel: NSTextField?

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar.sipMoment
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let backupFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar.sipMoment
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let frame = NSRect(x: 0, y: 0, width: 500, height: 400)
        view = NSView(frame: frame)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

        setupUI()
        subscribe()
        apply(model.diagnostics)
        model.refreshDiagnostics()
    }

    // MARK: - 布局

    private func setupUI() {
        let scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        view.addSubview(scrollView)

        let documentView = DiagnosticsFlippedDocumentView()
        documentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = documentView

        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.distribution = .fill
        content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        documentView.addSubview(content)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            documentView.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            documentView.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            documentView.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),

            content.topAnchor.constraint(equalTo: documentView.topAnchor, constant: 2),
            content.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: documentView.trailingAnchor, constant: -8),
            content.bottomAnchor.constraint(equalTo: documentView.bottomAnchor, constant: -8),
        ])

        nextCheckpointLabel = addSection(to: content, title: "下一次检查点")
        policyDecisionLabel = addSection(to: content, title: "策略结论")
        notificationLabel = addSection(to: content, title: "通知权限")
        sleepLabel = addSection(to: content, title: "睡眠状态")
        todayLabel = addSection(to: content, title: "今日")
        launchAtLoginLabel = addSection(to: content, title: "登录启动")
        databaseLabel = addSection(to: content, title: "数据库")
        databasePathLabel = addSection(to: content, title: "数据库路径", selectable: true, charWrapping: true)
        quietTraceLabel = addSection(to: content, title: "静默链", multiline: true)
        recentEventsLabel = addSection(to: content, title: "最近事件", multiline: true)
    }

    @discardableResult
    private func addSection(
        to content: NSStackView,
        title: String,
        selectable: Bool = false,
        charWrapping: Bool = false,
        multiline: Bool = false
    ) -> NSTextField {
        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        titleLabel.textColor = NSColor.secondaryLabelColor

        let valueLabel = NSTextField(labelWithString: "—")
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.font = NSFont.systemFont(ofSize: 11)
        valueLabel.textColor = NSColor.secondaryLabelColor
        valueLabel.isSelectable = selectable
        valueLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        if multiline {
            valueLabel.maximumNumberOfLines = 0
            valueLabel.lineBreakMode = .byWordWrapping
            valueLabel.preferredMaxLayoutWidth = 500
            valueLabel.isSelectable = true
        } else if charWrapping {
            valueLabel.maximumNumberOfLines = 0
            valueLabel.lineBreakMode = .byCharWrapping
            valueLabel.preferredMaxLayoutWidth = 500
            valueLabel.font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        } else {
            valueLabel.maximumNumberOfLines = 1
            valueLabel.lineBreakMode = .byTruncatingTail
        }

        let section = NSStackView(views: [titleLabel, valueLabel])
        section.orientation = .vertical
        section.alignment = .leading
        section.distribution = .fill
        section.spacing = 2
        section.translatesAutoresizingMaskIntoConstraints = false

        content.addArrangedSubview(section)
        NSLayoutConstraint.activate([
            section.widthAnchor.constraint(equalTo: content.widthAnchor),
            valueLabel.widthAnchor.constraint(equalTo: section.widthAnchor),
        ])
        return valueLabel
    }

    // MARK: - 订阅与刷新

    private func subscribe() {
        model.diagnosticsPublisher
            .sink { [weak self] snapshot in
                self?.apply(snapshot)
            }
            .store(in: &cancellables)
    }

    private func apply(_ d: DiagnosticsSnapshot) {
        nextCheckpointLabel?.stringValue = d.nextCheckpointText

        policyDecisionLabel?.stringValue = d.policyDecisionText
        policyDecisionLabel?.textColor = d.policyDecisionText.hasPrefix("不提醒")
            ? NSColor.systemOrange
            : NSColor.secondaryLabelColor

        notificationLabel?.stringValue = d.notificationAuthorization.displayName
        notificationLabel?.textColor = d.notificationAuthorization.canDeliver
            ? NSColor.secondaryLabelColor
            : NSColor.systemOrange

        sleepLabel?.stringValue = "\(d.sleepState) · 空闲 \(Int(d.idleSeconds)) 秒 · 前台 \(d.frontmostBundleID ?? "—")"

        todayLabel?.stringValue = "\(d.localDate) · 时区 \(d.timeZoneIdentifier) · 已流逝活跃 \(d.elapsedActiveMinutes) 分钟 · 今日检查点 \(d.checkpointsToday)"

        launchAtLoginLabel?.stringValue = d.launchAtLoginText

        let dbKB = d.databaseSizeBytes / 1024
        let walKB = d.walSizeBytes / 1024
        let latestBackup: String
        if let date = d.latestBackupDate {
            latestBackup = Self.backupFormatter.string(from: date)
        } else {
            latestBackup = "—"
        }
        databaseLabel?.stringValue = "\(dbKB) KB（含 WAL \(walKB) KB）· 备份 \(d.backupCount) 个（最新 \(latestBackup)）"

        databasePathLabel?.stringValue = d.databasePath.isEmpty ? "—" : d.databasePath

        applyQuietTrace(d.quietTrace)
        applyRecentEvents(d.recentEvents)
    }

    private func applyQuietTrace(_ rows: [QuietTraceRow]) {
        guard let label = quietTraceLabel else { return }
        if rows.isEmpty {
            label.textColor = NSColor.secondaryLabelColor
            label.stringValue = "—"
            return
        }
        let font = NSFont.monospacedSystemFont(ofSize: 10, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 1

        let result = NSMutableAttributedString()
        for (index, row) in rows.enumerated() {
            let line = "\(row.priority) · \(row.id) · \(row.verdict)"
            let color: NSColor = row.suppressed ? .systemOrange : .systemGreen
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph,
            ]
            result.append(NSAttributedString(string: line, attributes: attrs))
            if index < rows.count - 1 {
                result.append(NSAttributedString(string: "\n", attributes: attrs))
            }
        }
        label.textColor = NSColor.secondaryLabelColor
        label.attributedStringValue = result
    }

    private func applyRecentEvents(_ events: [EventRecord]) {
        guard let label = recentEventsLabel else { return }
        let recent = Array(events.prefix(10))
        if recent.isEmpty {
            label.textColor = NSColor.secondaryLabelColor
            label.stringValue = "暂无事件"
            return
        }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 1
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]

        let lines: [String] = recent.map { event in
            let time = Self.timeFormatter.string(from: event.occurredAtUTC)
            let reason = event.reason ?? "—"
            let checkpoint = event.checkpointID ?? "—"
            return "\(time)  \(event.kind)  \(reason)  \(checkpoint)"
        }
        label.attributedStringValue = NSAttributedString(
            string: lines.joined(separator: "\n"),
            attributes: attrs
        )
    }
}
