import Foundation
import AppKit
import Combine

// MARK: - 严格模式视图模型

/// 严格模式全屏界面的状态与倒计时逻辑。
/// 多屏共享同一个实例：通过 `addObserver` 支持多个观察者（全屏视图每屏一个），
/// 同时保留 `onChange` 以兼容单回调订阅。
@MainActor
final class BreakViewModel: NSObject {

    let request: FullScreenRequest
    /// 倒计时总时长（用于进度条比例），至少为 1。
    let totalSeconds: Int

    var remainingSeconds: Int = 0 {
        didSet {
            if oldValue != remainingSeconds { notifyChange() }
        }
    }

    var isUnlocked: Bool = false {
        didSet {
            if oldValue != isUnlocked { notifyChange() }
        }
    }

    var onConfirm: (() -> Void)?
    var onSnooze: (() -> Void)?
    var onSkip: (() -> Void)?
    var onExitStrictMode: (() -> Void)?

    /// 单回调订阅（兼容旧接口）
    var onChange: (() -> Void)?

    private var observers: [UUID: () -> Void] = [:]
    private var countdownTask: Task<Void, Never>?

    init(request: FullScreenRequest) {
        self.request = request
        self.totalSeconds = max(1, request.countdownSeconds)
        self.remainingSeconds = max(0, request.countdownSeconds)
        self.isUnlocked = request.countdownSeconds <= 0
        super.init()
    }

    /// 解锁进度 0...1（1 表示倒计时结束、可确认）。
    var unlockProgress: Double {
        guard totalSeconds > 0 else { return 1 }
        return min(1, max(0, Double(totalSeconds - remainingSeconds) / Double(totalSeconds)))
    }

    /// 注册观察者，返回可用于移除的 token。支持多屏同时观察。
    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    func removeObserver(_ token: UUID) {
        observers.removeValue(forKey: token)
    }

    private func notifyChange() {
        onChange?()
        for handler in observers.values {
            handler()
        }
    }

    func start() {
        countdownTask?.cancel()
        guard !isUnlocked else { return }
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await ContinuousClock().sleep(for: .seconds(1))
                guard !Task.isCancelled, let self = self else { return }
                if self.remainingSeconds <= 1 {
                    self.remainingSeconds = 0
                    self.isUnlocked = true
                    return
                }
                self.remainingSeconds -= 1
            }
        }
    }

    func stop() {
        countdownTask?.cancel()
        countdownTask = nil
    }
}

// MARK: - 长按跳过控件

/// 可按住的自定义控件：按住满 3 秒触发 `onComplete`，提前松开则取消并重置。
@MainActor
final class LongPressSkipControl: NSView {

    var onComplete: (() -> Void)?

    private let holdDuration: TimeInterval = 3.0
    private let idleText = "长按 3 秒跳过这次"
    private let holdingText = "继续按住以跳过…"
    private let doneText = "已跳过"

    private let titleLabel = NSTextField(labelWithString: "")
    private let progressIndicator = NSProgressIndicator()

    private var timer: Timer?
    private var startTime: TimeInterval = 0
    private var isHolding = false
    private var didTrigger = false

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    convenience init() {
        self.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        timer?.invalidate()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = SipTheme.Radius.xl
        layer?.backgroundColor = SipTheme.Color.overlayControlFill.cgColor
        layer?.borderColor = SipTheme.Color.overlayControlStroke.cgColor
        layer?.borderWidth = 1

        titleLabel.stringValue = idleText
        titleLabel.font = SipTheme.Font.overlayLongPress
        titleLabel.textColor = SipTheme.Color.textOnOverlay
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        progressIndicator.doubleValue = 0
        progressIndicator.controlSize = .small
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(progressIndicator)

        NSLayoutConstraint.activate([
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            progressIndicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            progressIndicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            progressIndicator.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            progressIndicator.heightAnchor.constraint(equalToConstant: 8)
        ])
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard !isHolding else { return }
        isHolding = true
        didTrigger = false
        startTime = Date().timeIntervalSinceReferenceDate
        titleLabel.stringValue = holdingText
        progressIndicator.doubleValue = 0
        stopTimer()

        let t = Timer(timeInterval: 0.05, target: self, selector: #selector(handleTimer), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    override func mouseDragged(with event: NSEvent) {
        guard isHolding else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !bounds.contains(point) {
            cancelHold()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if didTrigger {
            resetVisuals()
        } else if isHolding {
            cancelHold()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            cancelHold()
        }
    }

    @objc private func handleTimer() {
        guard isHolding, !didTrigger else { return }
        let elapsed = Date().timeIntervalSinceReferenceDate - startTime
        let progress = min(1.0, elapsed / holdDuration)
        progressIndicator.doubleValue = progress
        if progress >= 1.0 {
            didTrigger = true
            isHolding = false
            stopTimer()
            titleLabel.stringValue = doneText
            onComplete?()
        }
    }

    private func cancelHold() {
        stopTimer()
        resetVisuals()
    }

    private func resetVisuals() {
        isHolding = false
        didTrigger = false
        progressIndicator.doubleValue = 0
        titleLabel.stringValue = idleText
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

// MARK: - 解锁进度条

/// 强弹窗倒计时解锁进度条：自绘圆角轨道 + 品牌色填充，随 `progress` 刷新。
@MainActor
final class OverlayProgressBar: NSView {

    var progress: Double = 0 {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let track = SipTheme.Color.overlayCountdownTrack
            let fill = SipTheme.Color.brand
            let radius = bounds.height / 2
            track.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
            let width = bounds.width * CGFloat(min(1, max(0, progress)))
            guard width > 0.5 else { return }
            fill.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: width, height: bounds.height),
                         xRadius: radius, yRadius: radius).fill()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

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
    private let dividerView = NSView()
    private let countdownProgress = OverlayProgressBar()
    private let headlineLabel = NSTextField(wrappingLabelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let countdownLabel = NSTextField(labelWithString: "")
    private let unlockHintLabel = NSTextField(labelWithString: "")
    private let confirmButton = NSButton(title: "", target: nil, action: nil)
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

        // 说明文字
        detailLabel.stringValue = request.detail
        detailLabel.font = SipTheme.Font.overlayDetail
        detailLabel.textColor = SipTheme.Color.textOnOverlaySecondary
        detailLabel.alignment = .center
        detailLabel.maximumNumberOfLines = 0
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.isHidden = request.detail.isEmpty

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

        // 确认按钮（主操作：品牌色填充）
        confirmButton.title = request.confirmButtonTitle ?? "我喝了 \(request.confirmAmountMl) ml"
        confirmButton.bezelStyle = .rounded
        confirmButton.controlSize = .large
        confirmButton.bezelColor = SipTheme.Color.brand
        confirmButton.font = SipTheme.Font.overlayButton
        confirmButton.target = self
        confirmButton.action = #selector(confirmAction)
        confirmButton.setAccessibilityLabel(confirmButton.title)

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

        let buttonRow = NSStackView(views: [confirmButton, snoozeButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = SipTheme.Space.s4

        // 中央卡片内容层级：徽章 → 标题 → 说明 → 分隔线 → 倒计时 → 进度条 → 提示 → 按钮 → 长按
        let cardStack = NSStackView(views: [
            badgeView,
            headlineLabel,
            detailLabel,
            dividerView,
            countdownLabel,
            countdownProgress,
            unlockHintLabel,
            buttonRow,
            longPressControl
        ])
        cardStack.orientation = .vertical
        cardStack.alignment = .centerX
        cardStack.spacing = SipTheme.Space.s4
        cardStack.setCustomSpacing(SipTheme.Space.s5, after: badgeView)
        cardStack.setCustomSpacing(SipTheme.Space.s3, after: headlineLabel)
        cardStack.setCustomSpacing(SipTheme.Space.overlaySectionGap, after: detailLabel)
        cardStack.setCustomSpacing(SipTheme.Space.overlaySectionGap, after: dividerView)
        cardStack.setCustomSpacing(SipTheme.Space.s4, after: countdownLabel)
        cardStack.setCustomSpacing(SipTheme.Space.s3, after: countdownProgress)
        cardStack.setCustomSpacing(SipTheme.Space.overlaySectionGap, after: unlockHintLabel)
        cardStack.setCustomSpacing(SipTheme.Space.s5, after: buttonRow)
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
            snoozeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 190),
            snoozeButton.heightAnchor.constraint(equalToConstant: 56),

            // 长按控件尺寸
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
        let unlocked = viewModel.isUnlocked
        countdownLabel.isHidden = unlocked
        countdownLabel.stringValue = "\(viewModel.remainingSeconds)"
        countdownProgress.isHidden = unlocked
        countdownProgress.progress = viewModel.unlockProgress
        unlockHintLabel.stringValue = unlocked ? "现在可以确认了" : "（\(viewModel.remainingSeconds) 秒后可确认）"
        confirmButton.isEnabled = unlocked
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
                color = NSColor.isDarkAppearance
                    ? NSColor(hex: 0x0F1620)
                    : NSColor(hex: 0xFFFFFF)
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
        viewModel.onConfirm?()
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
        let info = NSTextField(labelWithString: shortfall ?? delivery.title)
        info.font = SipTheme.Font.floatingInfo
        info.textColor = SipTheme.Color.textPrimary
        info.lineBreakMode = .byTruncatingTail
        info.translatesAutoresizingMaskIntoConstraints = false
        addSubview(info)

        let quickBtn = SipButton.make("喝了 \(ReminderConstants.quickActionAmountMl) ml", style: .primary, target: self, action: #selector(quickLog))
        quickBtn.font = SipTheme.Font.floatingButton
        addSubview(quickBtn)

        let snoozeBtn = SipButton.make("稍后", style: .secondary, target: self, action: #selector(snoozeAction))
        snoozeBtn.font = SipTheme.Font.floatingButton
        addSubview(snoozeBtn)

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

            info.topAnchor.constraint(equalTo: body.bottomAnchor, constant: 6),
            info.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            info.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            quickBtn.topAnchor.constraint(equalTo: info.bottomAnchor, constant: 10),
            quickBtn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            quickBtn.widthAnchor.constraint(equalToConstant: 150),
            quickBtn.heightAnchor.constraint(equalToConstant: 36),

            snoozeBtn.centerYAnchor.constraint(equalTo: quickBtn.centerYAnchor),
            snoozeBtn.leadingAnchor.constraint(equalTo: quickBtn.trailingAnchor, constant: 10),
            snoozeBtn.widthAnchor.constraint(equalToConstant: 112),
            snoozeBtn.heightAnchor.constraint(equalToConstant: 36),

            progressIndicator.topAnchor.constraint(equalTo: quickBtn.bottomAnchor, constant: 10),
            progressIndicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            progressIndicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            progressIndicator.heightAnchor.constraint(equalToConstant: 6),

            countdownLabel.topAnchor.constraint(equalTo: progressIndicator.bottomAnchor, constant: 4),
            countdownLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            countdownLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            countdownLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -10)
        ])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = SipTheme.Color.surfaceElevated.cgColor
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopDismissTimer()
        }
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

    @objc private func quickLog() {
        stopDismissTimer()
        onLog(ReminderConstants.quickActionAmountMl)
    }

    @objc private func snoozeAction() {
        stopDismissTimer()
        onSnooze(ReminderConstants.notificationSnoozeMinutes)
    }
}
