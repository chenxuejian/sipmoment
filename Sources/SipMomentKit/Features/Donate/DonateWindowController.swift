import Foundation
import AppKit

// MARK: - 打赏窗口（完全本地图片，零网络请求）

/// 低调的可选打赏入口：仅展示本地收款码图片供扫码，不集成任何支付 SDK、不联网。
@MainActor
final class DonateWindowController: NSObject {

    private var window: NSWindow?

    func show() {
        if let window = window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let content = makeContentView()
        let newWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 438),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        newWindow.title = "支持饮刻"
        newWindow.contentView = content
        newWindow.isReleasedWhenClosed = false
        newWindow.standardWindowButton(.closeButton)?.keyEquivalent = "\u{1b}"
        newWindow.center()
        newWindow.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = newWindow
    }

    func close() {
        window?.close()
        window = nil
    }

    // MARK: - 界面搭建

    private func makeContentView() -> NSView {
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = SipTheme.Color.surfaceWindow.cgColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = SipTheme.Space.s3
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(greaterThanOrEqualTo: root.topAnchor, constant: SipTheme.Space.page),
            stack.centerYAnchor.constraint(equalTo: root.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: SipTheme.Space.page),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -SipTheme.Space.page),
        ])

        let title = NSTextField(labelWithString: "如果饮刻对你有帮助，欢迎请作者喝杯咖啡")
        title.font = SipTheme.Font.title3
        title.textColor = SipTheme.Color.textPrimary
        stack.addArrangedSubview(title)

        let subtitle = NSTextField(labelWithString: "完全自愿，不影响任何功能。用手机扫码即可。")
        subtitle.font = SipTheme.Font.caption
        subtitle.textColor = SipTheme.Color.textSecondary
        stack.addArrangedSubview(subtitle)

        let wechatCard = makeCodeCard(title: "微信支付", fileName: "wechat")
        let alipayCard = makeCodeCard(title: "支付宝", fileName: "alipay")
        let cardsRow = NSStackView(views: [wechatCard, alipayCard])
        cardsRow.orientation = .horizontal
        cardsRow.alignment = .centerY
        cardsRow.spacing = SipTheme.Space.s4
        cardsRow.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(cardsRow)
        cardsRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        wechatCard.widthAnchor.constraint(equalTo: cardsRow.widthAnchor, multiplier: 0.5, constant: -SipTheme.Space.s4 / 2).isActive = true

        let footer = NSTextField(labelWithString: "扫码后请以支付确认页显示的收款方信息为准 · 本地图片，零网络请求")
        footer.font = SipTheme.Font.caption
        footer.textColor = SipTheme.Color.textTertiary
        stack.addArrangedSubview(footer)

        return root
    }

    private func makeCodeCard(title: String, fileName: String) -> NSView {
        let card = NSView()
        card.wantsLayer = true
        card.layer?.cornerRadius = SipTheme.Radius.md
        card.layer?.backgroundColor = SipTheme.Color.surfaceCard.cgColor
        card.layer?.borderWidth = 1
        card.layer?.borderColor = SipTheme.Color.separatorStrong.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: title)
        label.font = SipTheme.Font.headline
        label.textColor = SipTheme.Color.textPrimary
        label.translatesAutoresizingMaskIntoConstraints = false

        let imageView = NSImageView()
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.image = Self.loadCodeImage(named: fileName)
        imageView.translatesAutoresizingMaskIntoConstraints = false

        card.addSubview(label)
        card.addSubview(imageView)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: card.topAnchor, constant: SipTheme.Space.s3),
            label.centerXAnchor.constraint(equalTo: card.centerXAnchor),

            imageView.topAnchor.constraint(equalTo: label.bottomAnchor, constant: SipTheme.Space.s2),
            imageView.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 228),
            imageView.heightAnchor.constraint(equalToConstant: 228),
            imageView.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -SipTheme.Space.s2),
        ])
        return card
    }

    /// 从应用包内加载收款码；开发调试（未打包）时回退到源码目录 `Resources/donate`。
    private static func loadCodeImage(named name: String) -> NSImage? {
        if let bundleDir = Bundle.main.resourceURL?.appendingPathComponent("donate", isDirectory: true) {
            let url = bundleDir.appendingPathComponent("\(name).jpg")
            if let image = NSImage(contentsOf: url) { return image }
        }
        let devURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/donate/\(name).jpg")
        return NSImage(contentsOf: devURL)
    }
}
