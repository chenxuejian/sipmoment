import Foundation
import AppKit

// MARK: - 各提醒事项倒计时区块

/// Popover 主面板中的「提醒倒计时」卡片：为每个启用事项显示距离下次提醒的实时倒计时。
///
/// 设计要点：
/// - 数据来自 `AppModel.countdowns`（与检查点同源、每秒刷新）；
/// - 行视图按 taskID 复用，仅在剩余秒数变化时更新文字，避免重建视图造成闪烁；
/// - 图标与层级色按任务类型区分，视觉层级清晰。
@MainActor
final class ReminderCountdownSection: NSView {

    private let titleLabel = NSTextField(labelWithString: "提醒倒计时")
    /// 右上角入口：打开「统一处理提醒」强弹窗（查看全部提醒项 / 批量修改 / 统一确认）。
    private let batchButton = NSButton()
    /// 由 PopoverView 注入：打开统一处理强弹窗。
    var onOpenBatchCenter: (() -> Void)?
    private let stack = NSStackView()
    private var rows: [TaskID: CountdownRow] = [:]
    private var displayedOrder: [TaskID] = []
    private var initialized = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = SipTheme.Radius.md
        layer?.borderWidth = 1

        titleLabel.font = SipTheme.Font.headline
        titleLabel.textColor = SipTheme.Color.textSecondary
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = SipTheme.Space.s1
        stack.translatesAutoresizingMaskIntoConstraints = false

        batchButton.title = "统一处理"
        batchButton.bezelStyle = .inline
        batchButton.isBordered = false
        batchButton.contentTintColor = SipTheme.Color.brand
        batchButton.font = SipTheme.Font.caption
        batchButton.target = self
        batchButton.action = #selector(batchButtonTapped)
        batchButton.setAccessibilityLabel("统一处理提醒")
        batchButton.translatesAutoresizingMaskIntoConstraints = false
        batchButton.setContentHuggingPriority(.required, for: .horizontal)
        batchButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        addSubview(titleLabel)
        addSubview(batchButton)
        addSubview(stack)
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: SipTheme.Space.card),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SipTheme.Space.card),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: batchButton.leadingAnchor, constant: -8),

            batchButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            batchButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SipTheme.Space.card),

            stack.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: SipTheme.Space.s2),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SipTheme.Space.card),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SipTheme.Space.card),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -SipTheme.Space.card),
        ])
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
        for row in rows.values { row.applyColors() }
    }

    func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = SipTheme.Color.surfaceCard.cgColor
            layer?.borderColor = SipTheme.Color.separatorStrong.cgColor
            batchButton.contentTintColor = SipTheme.Color.brand
        }
    }

    /// 用最新倒计时刷新各行。
    func configure(with items: [ReminderCountdown],
                   symbols: [TaskID: String],
                   tiers: [TaskID: ReminderTier]) {
        let order = items.map { $0.taskID }
        if !initialized || order != displayedOrder {
            initialized = true
            displayedOrder = order
            rebuildRows(items: items, symbols: symbols, tiers: tiers)
        }
        for item in items {
            rows[item.taskID]?.update(seconds: item.secondsRemaining)
        }
    }

    @objc private func batchButtonTapped() {
        onOpenBatchCenter?()
    }

    private func rebuildRows(items: [ReminderCountdown],
                             symbols: [TaskID: String],
                             tiers: [TaskID: ReminderTier]) {
        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        rows.removeAll()

        guard !items.isEmpty else {
            let empty = NSTextField(labelWithString: "当前没有启用的提醒事项")
            empty.font = SipTheme.Font.subhead
            empty.textColor = SipTheme.Color.textTertiary
            empty.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(empty)
            return
        }

        for item in items {
            let tier = tiers[item.taskID] ?? .gentle
            let row = CountdownRow(
                name: item.displayName,
                symbol: symbols[item.taskID] ?? "bell",
                tier: tier
            )
            rows[item.taskID] = row
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }
}

// MARK: - 单行倒计时

@MainActor
private final class CountdownRow: NSView {

    private let iconView: NSImageView
    private let nameLabel: NSTextField
    private let timeLabel: NSTextField
    private let tier: ReminderTier
    private var lastText: String?

    init(name: String, symbol: String, tier: ReminderTier) {
        self.tier = tier
        self.iconView = SipIcon.make(symbol, pointSize: 13)
        self.nameLabel = NSTextField(labelWithString: name)
        self.timeLabel = NSTextField(labelWithString: "")
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = SipTheme.Font.subhead
        nameLabel.textColor = SipTheme.Color.textPrimary
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        timeLabel.font = SipTheme.Font.number(13, weight: .medium)
        timeLabel.alignment = .right
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        timeLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(nameLabel)
        addSubview(timeLabel)
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: SipTheme.Space.s2),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            timeLabel.leadingAnchor.constraint(greaterThanOrEqualTo: nameLabel.trailingAnchor, constant: SipTheme.Space.s2),
            timeLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            timeLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            heightAnchor.constraint(equalToConstant: 24),
        ])
        applyColors()
        setAccessibilityElement(true)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let tint: NSColor
            switch tier {
            case .strong: tint = SipTheme.Color.brand
            case .guided: tint = SipTheme.Color.warning
            case .gentle: tint = SipTheme.Color.textSecondary
            }
            iconView.contentTintColor = tint
            timeLabel.textColor = tint
        }
    }

    func update(seconds: Int?) {
        let text: String
        let color: NSColor
        if let seconds = seconds {
            text = ReminderCountdownService.format(seconds: seconds)
            color = tintColor
        } else {
            text = "今日已结束"
            color = SipTheme.Color.textTertiary
        }
        guard lastText != text else { return }
        lastText = text
        timeLabel.stringValue = text
        timeLabel.textColor = color
        setAccessibilityLabel("\(nameLabel.stringValue) \(text)")
    }

    private var tintColor: NSColor {
        switch tier {
        case .strong: return SipTheme.Color.brand
        case .guided: return SipTheme.Color.warning
        case .gentle: return SipTheme.Color.textSecondary
        }
    }
}
