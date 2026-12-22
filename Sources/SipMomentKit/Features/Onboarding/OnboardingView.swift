import Foundation
import AppKit

/// 纯 AppKit 实现：引导视图（stub，用于 swift build 通过）。
/// 原始 SwiftUI 版本因 @ObservedObject 和 @State 宏无法在 Command Line Tools 下编译。
final class OnboardingView: NSViewController {

    private let model: AppModel
    private var onFinish: () -> Void
    private var stepLabel: NSTextField?
    private var scheduleField1: NSTextField?
    private var scheduleField2: NSTextField?
    private var scheduleField3: NSTextField?
    private var scheduleField4: NSTextField?
    private var intervalField: NSTextField?
    private var goalField: NSTextField?
    private var cupField: NSTextField?
    private var markField: NSTextField?

    init(model: AppModel, onFinish: @escaping () -> Void) {
        self.model = model
        self.onFinish = onFinish
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let frame = NSRect(x: 0, y: 0, width: 520, height: 460)
        view = NSView(frame: frame)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        setupUI()
    }

    private func setupUI() {
        // Header
        let title = NSTextField(labelWithString: "饮刻 SipMoment")
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        title.frame = NSRect(x: 20, y: 420, width: 300, height: 24)
        view.addSubview(title)

        stepLabel = NSTextField(labelWithString: "1 / 3")
        stepLabel?.font = NSFont.systemFont(ofSize: 12)
        stepLabel?.textColor = NSColor.secondaryLabelColor
        stepLabel?.frame = NSRect(x: 440, y: 420, width: 60, height: 24)
        view.addSubview(stepLabel!)

        // Divider
        let divider = NSView(frame: NSRect(x: 0, y: 400, width: 520, height: 1))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        view.addSubview(divider)

        // Step content placeholder
        let noteLabel = NSTextField(labelWithString: "引导向导（stub 实现，原始 SwiftUI 版本需 Xcode 编译）")
        noteLabel.font = NSFont.systemFont(ofSize: 12)
        noteLabel.textColor = NSColor.secondaryLabelColor
        noteLabel.frame = NSRect(x: 20, y: 350, width: 480, height: 20)
        view.addSubview(noteLabel)

        // Footer
        let footerDivider = NSView(frame: NSRect(x: 0, y: 12, width: 520, height: 1))
        footerDivider.wantsLayer = true
        footerDivider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        view.addSubview(footerDivider)

        let skipButton = NSButton(title: "跳过全部，用默认值", target: self, action: #selector(skipAll))
        skipButton.bezelStyle = .inline
        skipButton.frame = NSRect(x: 20, y: 16, width: 200, height: 24)
        view.addSubview(skipButton)

        let doneButton = NSButton(title: "完成", target: self, action: #selector(done))
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"
        doneButton.frame = NSRect(x: 380, y: 16, width: 100, height: 24)
        view.addSubview(doneButton)
    }

    @objc private func skipAll() {
        var fallback = model.settings
        fallback.general.onboardingCompleted = true
        _ = model.saveSettings(fallback)
        onFinish()
    }

    @objc private func done() {
        var fallback = model.settings
        fallback.general.onboardingCompleted = true
        _ = model.saveSettings(fallback)
        onFinish()
    }
}

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {

    private var window: NSWindow?
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func show() {
        if let window = window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let onboardingView = OnboardingView(model: model) { [weak self] in
            self?.close()
        }
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 460),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "饮刻 · 初次设置"
        newWindow.contentView = onboardingView.view
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        newWindow.center()
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = newWindow
    }

    func close() {
        window?.close()
        window = nil
    }
}
