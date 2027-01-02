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

// MARK: - 分段选择器（提醒模式等二选一设置）

/// 苹果原生分段控制器风格的二选一控件：两个等宽选项按钮，选中项品牌色浅底 + 主色文字。
/// 用于「提醒模式」这类语义直观、选项固定的设置，比下拉更易理解。
@MainActor
final class SipSegmentedControl: NSView {

    /// 选中项变化回调（参数为选中项的 rawValue）。
    var onSelect: ((String) -> Void)?

    private let options: [(title: String, value: String)]
    private var buttons: [NSButton] = []
    private var selectedValue: String

    init(options: [(title: String, value: String)], selected: String) {
        self.options = options
        self.selectedValue = selected
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = SipTheme.Radius.md
        layer?.borderWidth = 1

        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (index, option) in options.enumerated() {
            let button = NSButton(title: option.title, target: self, action: #selector(segmentClicked(_:)))
            button.tag = index
            button.bezelStyle = .rounded
            button.setAccessibilityLabel(option.title)
            button.setAccessibilityValue(selected == option.value ? "已选中" : "未选中")
            button.translatesAutoresizingMaskIntoConstraints = false
            button.contentTintColor = selected == option.value
                ? SipTheme.Color.brand
                : SipTheme.Color.textSecondary
            buttons.append(button)
            stack.addArrangedSubview(button)
        }
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
        ])
        applyColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 外部同步选中态（设置页 reload 时用）。
    func select(value: String) {
        selectedValue = value
        for (index, button) in buttons.enumerated() {
            let isSelected = options[index].value == value
            button.contentTintColor = isSelected
                ? SipTheme.Color.brand
                : SipTheme.Color.textSecondary
            button.setAccessibilityValue(isSelected ? "已选中" : "未选中")
        }
        applyColors()
    }

    @objc private func segmentClicked(_ sender: NSButton) {
        guard sender.tag >= 0, sender.tag < options.count else { return }
        let value = options[sender.tag].value
        guard value != selectedValue else { return }
        select(value: value)
        onSelect?(value)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = SipTheme.Color.surfaceSunken.cgColor
            layer?.borderColor = SipTheme.Color.separatorStrong.cgColor
        }
    }
}

// MARK: - 悬停反馈（列表行 / 卡片）

/// 为普通 NSView 增加鼠标悬停高亮反馈：进入时铺一层品牌色浅底，离开时还原。
/// 用于「今日记录」「倒计时行」等可交互列表行的即视反馈。
@MainActor
final class SipHoverHighlight: NSView {

    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area = hoverTrackingArea {
            removeTrackingArea(area)
        }
        let area = NSTrackingArea(rect: bounds,
                                  options: [.mouseEnteredAndExited, .activeAlways],
                                  owner: self, userInfo: nil)
        hoverTrackingArea = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard isHovered else { return }
        SipTheme.Color.hoverFill.setFill()
        bounds.fill()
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

// MARK: - 强弹窗自绘按钮（v3.5 Apple 风格视觉重构）

/// 强弹窗专用自绘按钮：胶囊圆角 + 悬停/禁用反馈 + 克制动效。
///
/// 设计要点（对齐 apple.com 官网按钮质感）：
/// - `.primary`：品牌色填充 + 白字，悬停轻微加深；
/// - `.secondary`：浅灰底 + 深灰描边 + 主文字色，悬停加深一档；
/// - 悬停反馈走 `NSAnimationContext`（0.12s easeOut），禁用态整体降到 45% 不透明度；
/// - 全部颜色来自 `SipTheme`，禁止裸值。
@MainActor
final class SurfaceButton: NSButton {

    enum SurfaceStyle {
        case primary
        case secondary
    }

    private let style: SurfaceStyle
    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    init(title: String, style: SurfaceStyle, target: AnyObject?, action: Selector?) {
        self.style = style
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        isBordered = false
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        font = SipTheme.Font.overlayButton
        setAccessibilityLabel(title)
        applyState(animated: false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer = layer else { return }
        let fill: NSColor
        let text: NSColor
        switch style {
        case .primary:
            fill = isHovered ? SipTheme.Color.brandPressed : SipTheme.Color.brand
            text = SipTheme.Color.textOnBrand
        case .secondary:
            fill = isHovered
                ? SipTheme.Color.soft(SipTheme.Color.brand, light: 0.10, dark: 0.16)
                : SipTheme.Color.overlaySecondaryFill
            text = SipTheme.Color.textOnOverlay
        }
        layer.backgroundColor = fill.cgColor
        layer.cornerRadius = bounds.height / 2
        layer.borderWidth = style == .secondary ? 1 : 0
        layer.borderColor = (style == .secondary ? SipTheme.Color.overlaySecondaryStroke : .clear).cgColor
        contentTintColor = text
        // 悬停时轻微上浮投影（仅 primary，Apple 主按钮质感）
        if style == .primary, isHovered {
            SipTheme.Shadow.apply(SipTheme.Shadow.overlayButtonGlow, to: layer)
        } else {
            layer.shadowOpacity = 0
        }
        alphaValue = isEnabled ? 1.0 : 0.45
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
        guard isEnabled else { return }
        isHovered = true
        applyState(animated: true)
    }

    override func mouseExited(with event: NSEvent) {
        guard isEnabled else { return }
        isHovered = false
        applyState(animated: true)
    }

    /// 悬停/禁用状态切换时重绘（含动画）。
    private func applyState(animated: Bool) {
        guard animated, SipTheme.Motion.duration(SipTheme.Motion.fast) > 0 else {
            needsDisplay = true
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = SipTheme.Motion.fast
            context.timingFunction = SipTheme.Motion.easeOut
            self.animator().alphaValue = isEnabled ? 1.0 : 0.45
        }
        needsDisplay = true
    }
}

/// 强弹窗文字操作按钮（管理提醒项 / 退出严格模式）：无边框、品牌色文字、悬停铺浅底。
@MainActor
final class TextActionButton: NSButton {

    private var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    init(title: String, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        isBordered = false
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
        font = SipTheme.Font.overlayHint
        contentTintColor = SipTheme.Color.brand
        setAccessibilityLabel(title)
        layer?.cornerRadius = SipTheme.Radius.sm
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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
        applyHover()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyHover()
    }

    private func applyHover() {
        guard let layer = layer else { return }
        let duration = SipTheme.Motion.duration(SipTheme.Motion.fast)
        let target = isHovered ? SipTheme.Color.overlayTextButtonHover : NSColor.clear
        guard duration > 0 else {
            layer.backgroundColor = target.cgColor
            return
        }
        let animation = CABasicAnimation(keyPath: "backgroundColor")
        animation.fromValue = layer.backgroundColor
        animation.toValue = target.cgColor
        animation.duration = duration
        animation.timingFunction = SipTheme.Motion.easeOut
        layer.backgroundColor = target.cgColor
        layer.add(animation, forKey: "backgroundColor")
    }
}
