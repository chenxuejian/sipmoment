import Foundation
import AppKit

/// 纯 AppKit 实现：Popover 视图（stub，用于 swift build 通过）。
/// 原始 SwiftUI 版本因 @ObservedObject、@State、@FocusState 宏无法在 Command Line Tools 下编译。
final class PopoverView: NSViewController {

    private let model: AppModel
    private var dateLabel: NSTextField?
    private var infoLabel: NSTextField?
    private var customField: NSTextField?

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let frame = NSRect(x: 0, y: 0, width: 336, height: 500)
        view = NSView(frame: frame)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        setupUI()
        updateContent()
    }

    private func setupUI() {
        // Header
        let titleLabel = NSTextField(labelWithString: "饮刻")
        titleLabel.font = NSFont.systemFont(ofSize: 14, weight: .semibold)
        titleLabel.frame = NSRect(x: 16, y: view.bounds.maxY - 30, width: 100, height: 20)
        view.addSubview(titleLabel)

        let dateLabel = NSTextField(labelWithString: "")
        dateLabel.font = NSFont.systemFont(ofSize: 11)
        dateLabel.textColor = NSColor.secondaryLabelColor
        dateLabel.frame = NSRect(x: 200, y: view.bounds.maxY - 30, width: 120, height: 20)
        self.dateLabel = dateLabel
        view.addSubview(dateLabel)

        // Divider
        let divider1 = NSView(frame: NSRect(x: 0, y: view.bounds.maxY - 40, width: 336, height: 1))
        divider1.wantsLayer = true
        divider1.layer?.backgroundColor = NSColor.separatorColor.cgColor
        view.addSubview(divider1)

        // Progress ring placeholder (NSView subclass would be needed for actual ring drawing)
        let progressNote = NSTextField(labelWithString: "进度环（stub：原始 SwiftUI 进度环需 Xcode 编译）")
        progressNote.font = NSFont.systemFont(ofSize: 12)
        progressNote.textColor = NSColor.secondaryLabelColor
        progressNote.frame = NSRect(x: 16, y: view.bounds.maxY - 100, width: 300, height: 20)
        progressNote.alignment = .center
        view.addSubview(progressNote)

        // Shortfall info
        let infoLabel = NSTextField(labelWithString: "")
        infoLabel.font = NSFont.systemFont(ofSize: 13)
        infoLabel.frame = NSRect(x: 16, y: view.bounds.maxY - 130, width: 300, height: 20)
        self.infoLabel = infoLabel
        view.addSubview(infoLabel)

        // Quick log bar
        let quickNote = NSTextField(labelWithString: "快捷记录（stub：原始 SwiftUI Button 需 Xcode 编译）")
        quickNote.font = NSFont.systemFont(ofSize: 12)
        quickNote.textColor = NSColor.secondaryLabelColor
        quickNote.frame = NSRect(x: 16, y: view.bounds.maxY - 160, width: 300, height: 20)
        view.addSubview(quickNote)

        // Custom input
        let customField = NSTextField(frame: NSRect(x: 16, y: view.bounds.maxY - 200, width: 100, height: 24))
        customField.isBezeled = true
        customField.placeholderString = "自定义 ml..."
        self.customField = customField
        view.addSubview(customField)

        let logButton = NSButton(title: "记录", target: self, action: #selector(customLog))
        logButton.bezelStyle = .rounded
        logButton.frame = NSRect(x: 124, y: view.bounds.maxY - 200, width: 60, height: 24)
        view.addSubview(logButton)

        let undoButton = NSButton(title: "撤销上次", target: self, action: #selector(undoLast))
        undoButton.bezelStyle = .inline
        undoButton.frame = NSRect(x: 200, y: view.bounds.maxY - 200, width: 100, height: 24)
        view.addSubview(undoButton)

        // Footer divider
        let divider2 = NSView(frame: NSRect(x: 0, y: 60, width: 336, height: 1))
        divider2.wantsLayer = true
        divider2.layer?.backgroundColor = NSColor.separatorColor.cgColor
        view.addSubview(divider2)

        // Footer buttons
        let settingsButton = NSButton(title: "设置", target: self, action: #selector(openSettings))
        settingsButton.bezelStyle = .inline
        settingsButton.frame = NSRect(x: 16, y: 16, width: 60, height: 24)
        view.addSubview(settingsButton)

        let exitButton = NSButton(title: "退出", target: NSApp, action: #selector(NSApp.terminate(_:)))
        exitButton.bezelStyle = .inline
        exitButton.frame = NSRect(x: 280, y: 16, width: 60, height: 24)
        view.addSubview(exitButton)
    }

    private func updateContent() {
        // Update date label
        if let dateLabel = self.dateLabel {
            let day = model.progress.localDate
            let calendar = Calendar.sipMoment
            let weekday = day.weekday(in: calendar)
            let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
            let index = min(max(weekday - 1, 0), 6)
            dateLabel.stringValue = "\(day.month)月\(day.day)日 \(names[index])"
        }

        // Update info label
        if let infoLabel = self.infoLabel {
            if model.progress.isGoalReached {
                infoLabel.stringValue = "超出 \(model.progress.overMl) ml · 今日达标"
                infoLabel.textColor = NSColor.systemGreen
            } else {
                infoLabel.stringValue = "还差 \(model.progress.shortfallMl) ml"
                infoLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
                infoLabel.textColor = NSColor.labelColor
            }
        }
    }

    @objc private func customLog() {
        if let customField = self.customField {
            if let amount = Int(customField.stringValue), IntakeEntry.isValidAmount(amount) {
                model.log(amountMl: amount, source: .custom)
                customField.stringValue = ""
            } else {
                model.showToast("请输入 1–2000 ml 的整数")
            }
        }
    }

    @objc private func undoLast() {
        model.undoLast()
    }

    @objc private func openSettings() {
        model.openSettings()
    }
}
