import Foundation
import AppKit

/// 纯 AppKit 实现：诊断视图（stub，用于 swift build 通过）。
/// 原始 SwiftUI 版本因 @ObservedObject 宏无法在 Command Line Tools 下编译。
final class DiagnosticsView: NSViewController {

    private let model: AppModel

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
    }

    private func setupUI() {
        let sections: [(String, String)] = [
            ("下一次检查点", model.diagnostics.nextCheckpointText),
            ("策略结论", model.diagnostics.policyDecisionText),
            ("通知权限", model.diagnostics.notificationAuthorization.displayName),
            ("睡眠状态", model.diagnostics.sleepState),
            ("数据库", "\(model.diagnostics.databaseSizeBytes / 1024) KB"),
        ]

        var y = view.bounds.maxY - 20
        for (title, value) in sections {
            let titleLabel = NSTextField(labelWithString: title)
            titleLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            titleLabel.frame = NSRect(x: 12, y: y - 24, width: 200, height: 16)
            view.addSubview(titleLabel)

            let valueLabel = NSTextField(labelWithString: value)
            valueLabel.font = NSFont.systemFont(ofSize: 11)
            valueLabel.textColor = NSColor.secondaryLabelColor
            valueLabel.frame = NSRect(x: 12, y: y - 40, width: 400, height: 16)
            view.addSubview(valueLabel)

            y -= 60
        }

        let noteLabel = NSTextField(labelWithString: "诊断详情（stub 实现，原始 SwiftUI 版本需 Xcode 编译）")
        noteLabel.font = NSFont.systemFont(ofSize: 10)
        noteLabel.textColor = NSColor.systemOrange
        noteLabel.frame = NSRect(x: 12, y: y - 20, width: 400, height: 16)
        view.addSubview(noteLabel)
    }
}
