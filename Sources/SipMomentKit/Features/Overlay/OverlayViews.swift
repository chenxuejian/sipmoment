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
        self.remainingSeconds = max(0, request.countdownSeconds)
        self.isUnlocked = request.countdownSeconds <= 0
        super.init()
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
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor
        layer?.borderWidth = 1

        titleLabel.stringValue = idleText
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        titleLabel.textColor = NSColor.white.withAlphaComponent(0.92)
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
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            progressIndicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            progressIndicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            progressIndicator.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            progressIndicator.heightAnchor.constraint(equalToConstant: 6)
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

// MARK: - 严格模式全屏视图

/// 严格模式全屏界面（每屏一个实例，共享同一个 `BreakViewModel`）。
@MainActor
final class FullScreenBreakView: NSView {

    private let viewModel: BreakViewModel
    private var observerToken: UUID?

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
        layer?.backgroundColor = NSColor(red: 0.06, green: 0.09, blue: 0.13, alpha: 0.92).cgColor

        let request = viewModel.request

        // 标题
        headlineLabel.stringValue = request.headline
        headlineLabel.font = NSFont.systemFont(ofSize: 30, weight: .semibold)
        headlineLabel.textColor = NSColor.white
        headlineLabel.alignment = .center
        headlineLabel.maximumNumberOfLines = 0
        headlineLabel.lineBreakMode = .byWordWrapping

        // 说明文字
        detailLabel.stringValue = request.detail
        detailLabel.font = NSFont.systemFont(ofSize: 15)
        detailLabel.textColor = NSColor.white.withAlphaComponent(0.8)
        detailLabel.alignment = .center
        detailLabel.maximumNumberOfLines = 0
        detailLabel.lineBreakMode = .byWordWrapping
        detailLabel.isHidden = request.detail.isEmpty

        // 倒计时数字
        countdownLabel.font = NSFont.systemFont(ofSize: 44, weight: .semibold)
        countdownLabel.textColor = NSColor.white
        countdownLabel.alignment = .center

        // 解锁提示
        unlockHintLabel.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        unlockHintLabel.textColor = NSColor.white.withAlphaComponent(0.85)
        unlockHintLabel.alignment = .center

        // 确认按钮
        confirmButton.title = request.confirmButtonTitle ?? "我喝了 \(request.confirmAmountMl) ml"
        confirmButton.bezelStyle = .rounded
        confirmButton.controlSize = .large
        confirmButton.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        confirmButton.target = self
        confirmButton.action = #selector(confirmAction)

        // 稍后按钮
        snoozeButton.title = request.snoozeButtonTitle ?? "稍后 \(request.snoozeMinutes) 分钟"
        snoozeButton.bezelStyle = .rounded
        snoozeButton.controlSize = .large
        snoozeButton.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        snoozeButton.target = self
        snoozeButton.action = #selector(snoozeAction)

        // 长按跳过
        longPressControl.translatesAutoresizingMaskIntoConstraints = false
        longPressControl.onComplete = { [weak self] in
            self?.viewModel.onSkip?()
        }
        longPressControl.isHidden = !request.allowsLongPressSkip

        // 退出严格模式
        exitButton.bezelStyle = .rounded
        exitButton.controlSize = .regular
        exitButton.target = self
        exitButton.action = #selector(exitStrictMode)
        exitButton.translatesAutoresizingMaskIntoConstraints = false
        exitButton.isHidden = !request.allowsExitStrictMode

        let buttonRow = NSStackView(views: [confirmButton, snoozeButton])
        buttonRow.orientation = .horizontal
        buttonRow.alignment = .centerY
        buttonRow.spacing = 16

        let stack = NSStackView(views: [
            headlineLabel,
            detailLabel,
            countdownLabel,
            unlockHintLabel,
            buttonRow,
            longPressControl
        ])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 14
        stack.setCustomSpacing(8, after: detailLabel)
        stack.setCustomSpacing(4, after: countdownLabel)
        stack.setCustomSpacing(24, after: unlockHintLabel)
        stack.setCustomSpacing(20, after: buttonRow)
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)
        addSubview(exitButton)

        NSLayoutConstraint.activate([
            // 主内容居中
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 40),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -40),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 60),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -40),

            // 文本宽度限制
            headlineLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
            detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 640),

            // 按钮尺寸
            confirmButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 170),
            confirmButton.heightAnchor.constraint(equalToConstant: 40),
            snoozeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            snoozeButton.heightAnchor.constraint(equalToConstant: 40),

            // 长按控件尺寸
            longPressControl.widthAnchor.constraint(equalToConstant: 280),
            longPressControl.heightAnchor.constraint(equalToConstant: 52),

            // 右上角退出按钮
            exitButton.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            exitButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24)
        ])
    }

    private func refreshUI() {
        let unlocked = viewModel.isUnlocked
        countdownLabel.isHidden = unlocked
        countdownLabel.stringValue = "\(viewModel.remainingSeconds)"
        unlockHintLabel.stringValue = unlocked ? "现在可以确认了" : "（\(viewModel.remainingSeconds) 秒后可确认）"
        confirmButton.isEnabled = unlocked
        snoozeButton.isEnabled = unlocked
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
        layer?.cornerRadius = 14
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOffset = NSSize(width: 0, height: 4)
        layer?.shadowOpacity = 0.25
        layer?.shadowRadius = 14

        let headline = NSTextField(labelWithString: "该补水了")
        headline.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        headline.textColor = NSColor.labelColor
        headline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headline)

        let closeBtn = NSButton(title: "×", target: self, action: #selector(closeAction))
        closeBtn.bezelStyle = .smallSquare
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeBtn)

        let body = NSTextField(labelWithString: delivery.body)
        body.font = NSFont.systemFont(ofSize: 11)
        body.textColor = NSColor.secondaryLabelColor
        body.maximumNumberOfLines = 2
        body.usesSingleLineMode = false
        body.lineBreakMode = .byTruncatingTail
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)

        let shortfall = delivery.shortfallMl.map { "还差 \($0) ml" }
        let info = NSTextField(labelWithString: shortfall ?? delivery.title)
        info.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        info.textColor = NSColor.labelColor
        info.lineBreakMode = .byTruncatingTail
        info.translatesAutoresizingMaskIntoConstraints = false
        addSubview(info)

        let quickBtn = NSButton(title: "喝了 \(ReminderConstants.quickActionAmountMl) ml", target: self, action: #selector(quickLog))
        quickBtn.bezelStyle = .rounded
        quickBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(quickBtn)

        let snoozeBtn = NSButton(title: "稍后", target: self, action: #selector(snoozeAction))
        snoozeBtn.bezelStyle = .rounded
        snoozeBtn.translatesAutoresizingMaskIntoConstraints = false
        addSubview(snoozeBtn)

        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = Double(totalSeconds)
        progressIndicator.doubleValue = Double(remainingSeconds)
        progressIndicator.controlSize = .small
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(progressIndicator)

        countdownLabel.font = NSFont.systemFont(ofSize: 10)
        countdownLabel.textColor = NSColor.secondaryLabelColor
        countdownLabel.alignment = .center
        countdownLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countdownLabel)

        NSLayoutConstraint.activate([
            headline.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            headline.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            headline.trailingAnchor.constraint(lessThanOrEqualTo: closeBtn.leadingAnchor, constant: -8),

            closeBtn.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            closeBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            closeBtn.widthAnchor.constraint(equalToConstant: 22),
            closeBtn.heightAnchor.constraint(equalToConstant: 22),

            body.topAnchor.constraint(equalTo: headline.bottomAnchor, constant: 4),
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            info.topAnchor.constraint(equalTo: body.bottomAnchor, constant: 6),
            info.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            info.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            quickBtn.topAnchor.constraint(equalTo: info.bottomAnchor, constant: 10),
            quickBtn.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            quickBtn.widthAnchor.constraint(equalToConstant: 140),
            quickBtn.heightAnchor.constraint(equalToConstant: 30),

            snoozeBtn.centerYAnchor.constraint(equalTo: quickBtn.centerYAnchor),
            snoozeBtn.leadingAnchor.constraint(equalTo: quickBtn.trailingAnchor, constant: 10),
            snoozeBtn.widthAnchor.constraint(equalToConstant: 110),
            snoozeBtn.heightAnchor.constraint(equalToConstant: 30),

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
        layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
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
