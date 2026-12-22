import Foundation
import AppKit

/// 纯 AppKit 实现：历史记录视图（stub，用于 swift build 通过）。
/// 原始 SwiftUI 版本因 @ObservedObject 宏无法在 Command Line Tools 下编译。
final class HistoryView: NSViewController {

    private let model: AppModel
    private var tableView: NSTableView?
    private var segmentControl: NSSegmentedControl?

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let frame = NSRect(x: 0, y: 0, width: 500, height: 300)
        view = NSView(frame: frame)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor

        setupUI()
    }

    private func setupUI() {
        let segment = NSSegmentedControl(labels: ["最近 7 天", "最近 30 天"],
                                         trackingMode: .selectOne,
                                         target: self,
                                         action: #selector(segmentChanged(_:)))
        segment.frame = NSRect(x: 12, y: view.bounds.maxY - 40, width: 200, height: 24)
        view.addSubview(segment)
        segmentControl = segment

        let label = NSTextField(labelWithString: "历史记录（stub 实现，原始 SwiftUI 版本需 Xcode 编译）")
        label.font = NSFont.systemFont(ofSize: 12)
        label.textColor = NSColor.secondaryLabelColor
        label.frame = NSRect(x: 12, y: view.bounds.maxY - 80, width: 400, height: 20)
        view.addSubview(label)
    }

    @objc private func segmentChanged(_ sender: NSSegmentedControl) {
        let days = sender.selectedSegment == 0 ? 7 : 30
        model.setHistoryRange(days)
    }
}
