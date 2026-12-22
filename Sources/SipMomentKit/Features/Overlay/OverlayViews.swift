import Foundation
import AppKit
import Combine

// MARK: - 严格模式视图模型（纯 AppKit 实现，用于 swift build 通过）
/// 原始 SwiftUI 版本因 @Published 宏无法在 Command Line Tools 下编译。
/// 此处替换为手动 Combine publishers。

@MainActor
final class BreakViewModel: NSObject {

    let request: FullScreenRequest

    var remainingSeconds: Int = 0
    var isUnlocked: Bool = false

    var onConfirm: (() -> Void)?
    var onSnooze: (() -> Void)?
    var onSkip: (() -> Void)?
    var onExitStrictMode: (() -> Void)?

    private var countdownTask: Task<Void, Never>?

    init(request: FullScreenRequest) {
        self.request = request
        self.remainingSeconds = max(0, request.countdownSeconds)
        self.isUnlocked = request.countdownSeconds <= 0
        super.init()
    }

    func start() {
        countdownTask?.cancel()
        guard !isUnlocked else { return }
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await ContinuousClock().sleep(for: .seconds(1))
                guard let self = self else { return }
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

// MARK: - 严格模式 NSView（stub，用于 swift build 通过）
/// 原始 SwiftUI FullScreenBreakView 因 SwiftUI 宏无法编译。
/// 此处提供纯 AppKit 占位视图。

final class FullScreenBreakView: NSView {

    private let viewModel: BreakViewModel

    init(viewModel: BreakViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = NSColor(red: 0.06, green: 0.09, blue: 0.13, alpha: 0.92).cgColor

        let note = NSTextField(labelWithString: "严格模式界面（stub：原始 SwiftUI FullScreenBreakView 需 Xcode 编译）")
        note.font = NSFont.systemFont(ofSize: 14)
        note.textColor = NSColor.white
        note.alignment = .center
        note.frame = NSRect(x: 0, y: 150, width: 640, height: 30)
        note.translatesAutoresizingMaskIntoConstraints = false
        addSubview(note)

        let countdown = NSTextField(labelWithString: "\(viewModel.remainingSeconds)")
        countdown.font = NSFont.systemFont(ofSize: 44, weight: .semibold)
        countdown.textColor = NSColor.white
        countdown.alignment = .center
        countdown.frame = NSRect(x: 0, y: 200, width: 640, height: 60)
        countdown.translatesAutoresizingMaskIntoConstraints = false
        addSubview(countdown)

        let headline = NSTextField(labelWithString: viewModel.request.headline)
        headline.font = NSFont.systemFont(ofSize: 30, weight: .semibold)
        headline.textColor = NSColor.white
        headline.alignment = .center
        headline.frame = NSRect(x: 0, y: 280, width: 640, height: 30)
        headline.translatesAutoresizingMaskIntoConstraints = false
        addSubview(headline)

        // Action buttons (stub)
        let confirmBtn = NSButton(title: "我喝了 \(viewModel.request.confirmAmountMl) ml", target: self, action: #selector(confirmAction))
        confirmBtn.bezelStyle = .rounded
        confirmBtn.frame = NSRect(x: 200, y: 100, width: 200, height: 36)
        confirmBtn.isEnabled = viewModel.isUnlocked
        addSubview(confirmBtn)

        let snoozeBtn = NSButton(title: "稍后 \(viewModel.request.snoozeMinutes) 分钟", target: self, action: #selector(snoozeAction))
        snoozeBtn.bezelStyle = .rounded
        snoozeBtn.frame = NSRect(x: 420, y: 100, width: 180, height: 36)
        snoozeBtn.isEnabled = viewModel.isUnlocked
        addSubview(snoozeBtn)

        let longPressNote = NSTextField(labelWithString: "长按 3 秒跳过这次（stub）")
        longPressNote.font = NSFont.systemFont(ofSize: 13)
        longPressNote.textColor = NSColor.white.withAlphaComponent(0.92)
        longPressNote.alignment = .center
        longPressNote.frame = NSRect(x: 0, y: 50, width: 640, height: 20)
        longPressNote.translatesAutoresizingMaskIntoConstraints = false
        addSubview(longPressNote)

        let exitBtn = NSButton(title: "退出严格模式", target: self, action: #selector(exitStrictMode))
        exitBtn.bezelStyle = .rounded
        exitBtn.frame = NSRect(x: 500, y: 380, width: 120, height: 24)
        addSubview(exitBtn)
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

// MARK: - 悬浮卡 NSView（stub，用于 swift build 通过）
/// 原始 SwiftUI FloatingCardView 因 SwiftUI 宏无法编译。

final class FloatingCardView: NSView {

    private let delivery: Delivery
    private let autoDismissAfter: TimeInterval
    private var remainingSeconds: Int
    private var dismissTask: Task<Void, Never>?

    private let onLog: (Int) -> Void
    private let onSnooze: (Int) -> Void
    private let onClose: () -> Void

    init(delivery: Delivery,
         autoDismissAfter: TimeInterval,
         onLog: @escaping (Int) -> Void,
         onSnooze: @escaping (Int) -> Void,
         onClose: @escaping () -> Void) {
        self.delivery = delivery
        self.autoDismissAfter = autoDismissAfter
        self.remainingSeconds = Int(autoDismissAfter)
        self.onLog = onLog
        self.onSnooze = onSnooze
        self.onClose = onClose
        super.init(frame: .zero)
        setupUI()
        startDismissTimer()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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
        headline.frame = NSRect(x: 16, y: 160, width: 200, height: 20)
        addSubview(headline)

        let closeBtn = NSButton(title: "×", target: self, action: #selector(closeAction))
        closeBtn.bezelStyle = .smallSquare
        closeBtn.frame = NSRect(x: 270, y: 160, width: 20, height: 20)
        addSubview(closeBtn)

        let body = NSTextField(labelWithString: delivery.body)
        body.font = NSFont.systemFont(ofSize: 11)
        body.textColor = NSColor.secondaryLabelColor
        body.maximumNumberOfLines = 2
        body.frame = NSRect(x: 16, y: 130, width: 270, height: 20)
        body.usesSingleLineMode = false
        body.lineBreakMode = .byTruncatingTail
        addSubview(body)

        let shortfall = delivery.shortfallMl.map { "还差 \($0) ml" }
        let info = NSTextField(labelWithString: shortfall ?? delivery.title)
        info.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        info.frame = NSRect(x: 16, y: 100, width: 270, height: 20)
        addSubview(info)

        let quickBtn = NSButton(title: "喝了 \(ReminderConstants.quickActionAmountMl) ml", target: self, action: #selector(quickLog))
        quickBtn.bezelStyle = .rounded
        quickBtn.frame = NSRect(x: 16, y: 50, width: 140, height: 30)
        addSubview(quickBtn)

        let snoozeBtn = NSButton(title: "稍后", target: self, action: #selector(snoozeAction))
        snoozeBtn.bezelStyle = .rounded
        snoozeBtn.frame = NSRect(x: 166, y: 50, width: 120, height: 30)
        addSubview(snoozeBtn)
    }

    private func startDismissTimer() {
        dismissTask = Task { [weak self] in
            while self?.remainingSeconds ?? 0 > 0 {
                try? await ContinuousClock().sleep(for: .seconds(1))
                if Task.isCancelled { return }
                self?.remainingSeconds -= 1
            }
        }
    }

    @objc private func closeAction() {
        onClose()
    }

    @objc private func quickLog() {
        onLog(ReminderConstants.quickActionAmountMl)
    }

    @objc private func snoozeAction() {
        onSnooze(ReminderConstants.notificationSnoozeMinutes)
    }
}
