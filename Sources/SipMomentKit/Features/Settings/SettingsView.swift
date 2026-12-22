import Foundation
import AppKit

/// 纯 AppKit 实现：设置窗口（stub，用于 swift build 通过）。
/// 原始 SwiftUI 版本因 @ObservedObject 和多个 @State 宏无法在 Command Line Tools 下编译。
final class SettingsView: NSViewController {

    private let model: AppModel
    private var draft: AppSettings
    private var tabView: NSTabView?
    private var saveMessageLabel: NSTextField?
    private var quickAddField: NSTextField?

    init(model: AppModel) {
        self.model = model
        self.draft = model.settings
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let frame = NSRect(x: 0, y: 0, width: 640, height: 520)
        view = NSView(frame: frame)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        setupUI()
        reloadDraft()
    }

    private func setupUI() {
        // Tab control
        tabView = NSTabView(frame: NSRect(x: 12, y: 400, width: 616, height: 380))
        tabView?.selectTabViewItem(at: 0)

        let tabItems = [
            ("节奏", scheduleTabContent),
            ("目标", goalTabContent),
            ("提醒", reminderTabContent),
            ("数据", dataTabContent),
            ("通用", generalTabContent),
        ]

        for (title, content) in tabItems {
            let item = NSTabViewItem(identifier: NSUserInterfaceItemIdentifier(title))
            item.label = title
            let contentVC = NSViewController()
            contentVC.view = content
            item.view = contentVC.view
            tabView?.addTabViewItem(item)
        }

        view.addSubview(tabView!)

        // Divider
        let divider = NSView(frame: NSRect(x: 12, y: 396, width: 616, height: 1))
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        view.addSubview(divider)

        // Save message
        saveMessageLabel = NSTextField(labelWithString: "")
        saveMessageLabel?.font = NSFont.systemFont(ofSize: 11)
        saveMessageLabel?.textColor = NSColor.secondaryLabelColor
        saveMessageLabel?.frame = NSRect(x: 16, y: 360, width: 500, height: 20)
        view.addSubview(saveMessageLabel!)

        // Buttons
        let revertButton = NSButton(title: "还原", target: self, action: #selector(revertClicked))
        revertButton.bezelStyle = .inline
        revertButton.frame = NSRect(x: 460, y: 360, width: 60, height: 24)
        view.addSubview(revertButton)

        let saveButton = NSButton(title: "保存", target: self, action: #selector(saveClicked))
        saveButton.bezelStyle = .texturedRounded
        saveButton.keyEquivalent = "s"
        saveButton.keyEquivalentModifierMask = [.command]
        saveButton.frame = NSRect(x: 540, y: 360, width: 80, height: 24)
        view.addSubview(saveButton)
    }

    // MARK: - Tab Contents

    private var scheduleTabContent: NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 592, height: 360))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

        let note = NSTextField(labelWithString: "节奏设置（stub：原始 SwiftUI TimeField + TabView 需 Xcode 编译）")
        note.font = NSFont.systemFont(ofSize: 12)
        note.textColor = NSColor.secondaryLabelColor
        note.frame = NSRect(x: 10, y: 340, width: 570, height: 20)
        container.addSubview(note)

        return container
    }

    private var goalTabContent: NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 592, height: 360))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

        let note = NSTextField(labelWithString: "目标设置（stub：原始 SwiftUI 数字输入 + 快捷按钮需 Xcode 编译）")
        note.font = NSFont.systemFont(ofSize: 12)
        note.textColor = NSColor.secondaryLabelColor
        note.frame = NSRect(x: 10, y: 340, width: 570, height: 20)
        container.addSubview(note)

        return container
    }

    private var reminderTabContent: NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 592, height: 360))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

        let note = NSTextField(labelWithString: "提醒设置（stub：原始 SwiftUI Picker + Toggle 需 Xcode 编译）")
        note.font = NSFont.systemFont(ofSize: 12)
        note.textColor = NSColor.secondaryLabelColor
        note.frame = NSRect(x: 10, y: 340, width: 570, height: 20)
        container.addSubview(note)

        return container
    }

    private var dataTabContent: NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 592, height: 360))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

        let histVC = HistoryView(model: model)
        let histFrame = NSRect(x: 10, y: 280, width: 570, height: 200)
        histVC.view.frame = histFrame
        histVC.view.wantsLayer = true
        histVC.view.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        container.addSubview(histVC.view)

        let note = NSTextField(labelWithString: "数据导出/导入（stub：原始 SwiftUI 按钮需 Xcode 编译）")
        note.font = NSFont.systemFont(ofSize: 12)
        note.textColor = NSColor.secondaryLabelColor
        note.frame = NSRect(x: 10, y: 10, width: 570, height: 20)
        container.addSubview(note)

        return container
    }

    private var generalTabContent: NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 592, height: 360))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

        let diagVC = DiagnosticsView(model: model)
        let diagFrame = NSRect(x: 10, y: 20, width: 570, height: 300)
        diagVC.view.frame = diagFrame
        diagVC.view.wantsLayer = true
        diagVC.view.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        container.addSubview(diagVC.view)

        return container
    }

    // MARK: - Actions

    private func reloadDraft() {
        draft = model.settings
        model.resetValidationErrors()
    }

    @objc private func revertClicked() {
        reloadDraft()
        saveMessageLabel?.stringValue = ""
    }

    @objc private func saveClicked() {
        if model.saveSettings(draft) {
            saveMessageLabel?.stringValue = "已保存"
            saveMessageLabel?.textColor = NSColor.secondaryLabelColor
            draft = model.settings
        } else {
            saveMessageLabel?.stringValue = "未保存：请修正标红项"
            saveMessageLabel?.textColor = NSColor.systemRed
        }
    }
}

// MARK: - 设置窗口

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {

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
        let settingsVC = SettingsView(model: model)
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "饮刻 设置"
        newWindow.contentView = settingsVC.view
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        newWindow.center()
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = newWindow
    }

    func close() {
        window?.close()
    }
}
