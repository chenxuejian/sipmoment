import AppKit

/// 主题感知容器视图：把 `layer.backgroundColor` / `layer.borderColor` 绑定到动态色（`SipTheme.Color`），
/// 在视图有效外观变化时（系统深浅色切换、手动切换明亮/暗黑）自动重新解析并重设。
///
/// 背景：`SipTheme.Color` 全部是 `NSColor(name: nil)` 动态色，绘制时自动解析；但
/// `layer?.backgroundColor = color.cgColor` 在赋值时刻即固化为静态 CGColor，外观切换后过期，
/// 界面会出现「切了主题颜色不变」的 stale 问题。本视图统一处理该问题，
/// 用法：`let view = ThemeView(); view.backgroundColor = .surfaceCard`。
///
/// 注意：仅处理背景色与描边色；阴影（`SipTheme.Shadow.apply`）含深色判断，
/// 需视图自行在 `viewDidChangeEffectiveAppearance` 中重新应用。
@MainActor
final class ThemeView: NSView {

    /// 背景动态色；设置后立即按当前外观解析。
    var backgroundColor: NSColor? {
        didSet { applyColors() }
    }

    /// 描边动态色；设置后立即按当前外观解析。
    var borderColor: NSColor? {
        didSet { applyColors() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    /// 在「当前绘制外观」上下文中重新解析动态色，避免 cgColor 固化过期。
    private func applyColors() {
        guard let layer = layer else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if let backgroundColor = self.backgroundColor {
                layer.backgroundColor = backgroundColor.cgColor
            }
            if let borderColor = self.borderColor {
                layer.borderColor = borderColor.cgColor
            }
        }
    }
}