import AppKit

// MARK: - 按钮

/// 按钮视觉层级：主操作唯一、次操作描边、文字操作无底。
enum SipButtonStyle {
    case primary
    case secondary
    case ghost
}

/// 统一按钮工厂。视觉规格见 `docs/UI-DESIGN-SPEC.md` 5.1 节。
@MainActor
enum SipButton {

    static func make(_ title: String,
                     style: SipButtonStyle,
                     target: AnyObject?,
                     action: Selector) -> NSButton {
        let button = NSButton(title: title, target: target, action: action)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setAccessibilityLabel(title)
        switch style {
        case .primary:
            button.bezelStyle = .rounded
            button.bezelColor = SipTheme.Color.brand
            button.font = SipTheme.Font.body
        case .secondary:
            button.bezelStyle = .rounded
            button.font = SipTheme.Font.body
        case .ghost:
            button.bezelStyle = .inline
            button.isBordered = false
            button.contentTintColor = SipTheme.Color.textSecondary
            button.font = SipTheme.Font.subhead
        }
        return button
    }
}

// MARK: - 卡片

/// 卡片容器：`surfaceCard` 底 + `radiusMd` 圆角 + 1px 描边，内边距默认 20。
final class SipCardView: NSView {

    private let contentStack = NSStackView()

    init(spacing: CGFloat = SipTheme.Space.s2,
         alignment: NSLayoutConstraint.Attribute = .leading) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = SipTheme.Radius.md
        layer?.borderWidth = 1
        contentStack.orientation = .vertical
        contentStack.alignment = alignment
        contentStack.spacing = spacing
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentStack)
        NSLayoutConstraint.activate([
            contentStack.topAnchor.constraint(equalTo: topAnchor, constant: SipTheme.Space.card),
            contentStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -SipTheme.Space.card),
            contentStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SipTheme.Space.card),
            contentStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SipTheme.Space.card),
        ])
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func add(_ view: NSView) {
        contentStack.addArrangedSubview(view)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = SipTheme.Color.surfaceCard.cgColor
            layer?.borderColor = SipTheme.Color.separatorStrong.cgColor
            // 系统「增强对比度」时描边加粗
            layer?.borderWidth = SipTheme.Accessibility.increaseContrast ? 1.5 : 1
        }
    }
}

// MARK: - 状态标签（pill）

/// 胶囊状态标签：浅色底 + 同色文字，高 18，左右内边距 6。
final class SipPillView: NSView {

    /// 胶囊高度（圆角取高度一半：CALayer 的 cornerRadius 不能超过短边一半，否则圆角路径退化为空）。
    static let height: CGFloat = 18

    private let label = NSTextField(labelWithString: "")

    init(text: String, tint: NSColor) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = SipPillView.height / 2
        layer?.masksToBounds = true

        label.stringValue = text
        label.font = SipTheme.Font.footnote
        label.textColor = tint
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(label)

        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            heightAnchor.constraint(equalToConstant: SipPillView.height),
        ])
        self.tint = tint
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var tint: NSColor = .labelColor

    /// 运行时更新文案与配色（健康提醒逐条「当前提醒方式」状态胶囊用）。
    func update(text: String, tint: NSColor) {
        label.stringValue = text
        label.textColor = tint
        self.tint = tint
        applyColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = SipTheme.Color.soft(tint).cgColor
        }
    }
}

// MARK: - 分组标题

@MainActor
enum SipSectionHeader {
    static func make(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = SipTheme.Font.headline
        label.textColor = SipTheme.Color.textSecondary
        return label
    }
}

// MARK: - 空态

@MainActor
enum SipEmptyState {
    /// 空态视图：40pt 图标 + 说明文案，居中。
    static func make(symbol: String, text: String) -> NSView {
        let icon = NSImageView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: 40, weight: .light)
            icon.image = image.withSymbolConfiguration(config)
        }
        icon.contentTintColor = SipTheme.Color.textTertiary
        icon.setAccessibilityElement(false)

        let label = NSTextField(labelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = SipTheme.Font.caption
        label.textColor = SipTheme.Color.textTertiary
        label.alignment = .center

        let stack = NSStackView(views: [icon, label])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = SipTheme.Space.s2
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }
}

// MARK: - 图标

@MainActor
enum SipIcon {
    /// SF Symbols 图标，默认 14pt / medium。
    static func make(_ symbol: String, pointSize: CGFloat = 14, weight: NSFont.Weight = .medium) -> NSImageView {
        let view = NSImageView()
        view.translatesAutoresizingMaskIntoConstraints = false
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            view.image = image.withSymbolConfiguration(config)
        }
        view.setAccessibilityElement(false)
        return view
    }
}

// MARK: - 折叠区（高级选项）

/// 通用折叠组件：箭头 + 完整标题 + 内容区，点击标题行展开/收起。
///
/// 设计要点：
/// - 不使用系统 `.roundedDisclosure`（在 NSStackView 中会被压缩成「高...」且内容易被裁切）；
/// - 标题行是普通无边框按钮，抗压缩优先级为 required，保证标题完整显示；
/// - 以 `contentView.isHidden` 为唯一事实源，避免 state 与展开状态不同步；
/// - 箭头随展开状态切换（chevron.right / chevron.down），可访问性完整。
@MainActor
final class SipDisclosureView: NSView {

    private let titleButton: NSButton
    private let titleLabel: NSTextField
    private let chevronView: NSImageView
    private let contentView: NSView
    private let onChange: ((Bool) -> Void)?

    /// 当前是否展开（以 contentView.isHidden 为唯一事实源）。
    var isExpanded: Bool {
        get { !contentView.isHidden }
        set { setExpanded(newValue) }
    }

    init(title: String, content: NSView, initiallyExpanded: Bool = false, onChange: ((Bool) -> Void)? = nil) {
        self.contentView = content
        self.onChange = onChange
        self.titleButton = NSButton(title: "", target: nil, action: nil)
        self.titleLabel = NSTextField(labelWithString: title)
        self.chevronView = NSImageView()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        titleButton.isBordered = false
        titleButton.bezelStyle = .rounded
        titleButton.target = self
        titleButton.action = #selector(toggleAction)
        titleButton.setAccessibilityLabel(title)
        titleButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleButton.setContentHuggingPriority(.required, for: .horizontal)
        titleButton.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = SipTheme.Font.bodyMedium
        titleLabel.textColor = SipTheme.Color.brand
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        chevronView.contentTintColor = SipTheme.Color.brand
        chevronView.setAccessibilityElement(false)
        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.widthAnchor.constraint(equalToConstant: 14).isActive = true
        chevronView.heightAnchor.constraint(equalToConstant: 14).isActive = true

        let titleRow = NSStackView(views: [chevronView, titleLabel])
        titleRow.orientation = .horizontal
        titleRow.alignment = .centerY
        titleRow.spacing = SipTheme.Space.s2
        titleRow.translatesAutoresizingMaskIntoConstraints = false
        titleButton.addSubview(titleRow)
        NSLayoutConstraint.activate([
            titleRow.leadingAnchor.constraint(equalTo: titleButton.leadingAnchor, constant: 2),
            titleRow.trailingAnchor.constraint(equalTo: titleButton.trailingAnchor, constant: -2),
            titleRow.topAnchor.constraint(equalTo: titleButton.topAnchor, constant: 4),
            titleRow.bottomAnchor.constraint(equalTo: titleButton.bottomAnchor, constant: -4),
        ])

        contentView.translatesAutoresizingMaskIntoConstraints = false
        contentView.isHidden = !initiallyExpanded

        let stack = NSStackView(views: [titleButton, contentView])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = SipTheme.Space.s2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            // 内容区铺满整行宽度（对齐外层分组卡片）
            contentView.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        // disclosure 铺满外层 stack 宽度
        setContentHuggingPriority(.defaultLow, for: .horizontal)

        applyState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func toggleAction() {
        setExpanded(!isExpanded)
    }

    private func setExpanded(_ expanded: Bool) {
        contentView.isHidden = !expanded
        applyState()
        onChange?(expanded)
    }

    private func applyState() {
        let expanded = isExpanded
        let symbol = expanded ? "chevron.down" : "chevron.right"
        chevronView.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        titleButton.setAccessibilityValue(expanded ? "已展开" : "已收起")
        titleButton.toolTip = expanded ? "点击收起高级选项" : "点击展开高级选项"
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        chevronView.contentTintColor = SipTheme.Color.brand
        titleLabel.textColor = SipTheme.Color.brand
    }
}
