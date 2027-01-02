import AppKit

/// 饮刻 SipMoment 设计令牌（Design Tokens）—— 全局唯一事实源。
///
/// 规则：
/// 1. 任何颜色、字号、间距、圆角、阴影、动效时长都必须先在此登记，再在界面代码中引用；
/// 2. 界面代码中禁止出现裸值（`NSColor.xxx`、`NSFont.systemFont(ofSize:)`、魔法数字间距）；
/// 3. 视觉规范见 `docs/UI-DESIGN-SPEC.md` 第 3 节。
enum SipTheme {

    // MARK: - 颜色

    enum Color {

        // MARK: 品牌色

        /// 品牌主色：进度弧、主按钮、选中态、链接。
        static let brand = dynamic(light: 0x1F7AEC, dark: 0x4D9BFF)
        static let brandHover = dynamic(light: 0x1A6CD4, dark: 0x66A9FF)
        static let brandPressed = dynamic(light: 0x155BB5, dark: 0x3A87E8)
        /// 通用悬停高亮（列表行 / 卡片 hover 反馈）。
        static let hoverFill = dynamicAlpha(light: (0x000000, 0.045), dark: (0xFFFFFF, 0.07))
        /// 品牌色浅底（pill、选中行背景）。
        static let brandSoft = NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return brand.withAlphaComponent(isDark ? 0.16 : 0.10)
        }

        // MARK: 语义状态色

        static let success = dynamic(light: 0x28A745, dark: 0x34C759)
        static let warning = dynamic(light: 0xE08600, dark: 0xFF9F0A)
        static let danger = dynamic(light: 0xD93025, dark: 0xFF453A)
        static let info = brand

        // MARK: 文本层级

        static let textPrimary = NSColor.labelColor
        static let textSecondary = NSColor.secondaryLabelColor
        static let textTertiary = NSColor.tertiaryLabelColor
        /// 品牌色底上的文字（浅色/深色一致）。
        static let textOnBrand = NSColor.white

        // MARK: 表面层级

        static let surfaceWindow = NSColor.windowBackgroundColor
        static let surfaceCard = NSColor.controlBackgroundColor
        static let surfaceElevated = dynamic(light: 0xFFFFFF, dark: 0x2C2C2E)
        static let surfaceSunken = dynamic(light: 0xF5F5F7, dark: 0x1C1C1E)
        /// 全屏遮罩底色（替换原先写死的深色）。
        static let surfaceOverlay = NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 0x0F / 255.0, green: 0x16 / 255.0, blue: 0x20 / 255.0, alpha: 0.94)
                : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.90)
        }
        /// 开启「减少透明」时的不透明遮罩底色。
        static let overlayOpaqueBackground = dynamic(light: 0xFFFFFF, dark: 0x0F1620)
        /// 遮罩上的正文（与 surfaceOverlay 成对）。
        static let textOnOverlay = dynamic(light: 0x1D1D1F, dark: 0xF5F5F7)
        static let textOnOverlaySecondary = dynamic(light: 0x6E6E73, dark: 0xA1A1A6)
        /// 遮罩内控件底色/描边（长按跳过条）。
        static let overlayControlFill = dynamicAlpha(light: (0x000000, 0.06), dark: (0xFFFFFF, 0.12))
        static let overlayControlStroke = dynamicAlpha(light: (0x000000, 0.12), dark: (0xFFFFFF, 0.22))
        /// 强弹窗中央内容卡片：与半透明遮罩分离，形成明确视觉层级（近不透明，杜绝背景透字）。
        static let overlayCardFill = NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark
                ? NSColor(srgbRed: 0x1C / 255.0, green: 0x24 / 255.0, blue: 0x30 / 255.0, alpha: 0.99)
                : NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.99)
        }
        static let overlayCardStroke = dynamicAlpha(light: (0x000000, 0.07), dark: (0xFFFFFF, 0.12))
        /// 强弹窗顶部类别徽章底色与图标色（品牌色系）。
        static let overlayBadgeFill = soft(brand, light: 0.10, dark: 0.18)
        static let overlayBadgeTint = brand
        /// 强弹窗倒计时进度轨道。
        static let overlayCountdownTrack = dynamicAlpha(light: (0x000000, 0.08), dark: (0xFFFFFF, 0.14))
        /// 强弹窗内容分隔线。
        static let overlayDivider = dynamicAlpha(light: (0x000000, 0.09), dark: (0xFFFFFF, 0.12))
        /// v2.12.1 聚合列表行底色（苹果原生 inset 列表风：浅色近灰白、深色微亮于卡片底）。
        static let overlayListRowFill = dynamic(light: 0xF5F5F7, dark: 0x26262A)
        /// v2.12.1 聚合列表行描边（与卡片描边同族，弱一层）。
        static let overlayListRowStroke = dynamicAlpha(light: (0x000000, 0.05), dark: (0xFFFFFF, 0.08))
        /// v3.5 次级操作按钮底色（稍后按钮等：比列表行底色更浅一档，Apple 官网次级按钮质感）。
        static let overlaySecondaryFill = dynamic(light: 0xEDEDF0, dark: 0x303034)
        /// v3.5 次级操作按钮描边（浅灰描边，与苹果次级按钮一致）。
        static let overlaySecondaryStroke = dynamicAlpha(light: (0x000000, 0.10), dark: (0xFFFFFF, 0.16))
        /// v3.5 文字操作按钮悬停底（管理提醒项 / 退出严格模式：悬停时铺一层浅底）。
        static let overlayTextButtonHover = dynamicAlpha(light: (0x000000, 0.05), dark: (0xFFFFFF, 0.10))

        // MARK: 线条与描边

        static let separator = NSColor.separatorColor
        static let separatorStrong = dynamic(light: 0xD1D1D6, dark: 0x48484A)
        /// 进度环轨道。
        static let track = NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return brand.withAlphaComponent(isDark ? 0.22 : 0.15)
        }

        // MARK: 菜单栏彩色图标（与 App Logo 同色系）

        /// 圆角方形渐变起点（左上深青，与 Logo 一致）。
        static let menuBarIconGradientStart = NSColor(hex: 0x216467)
        /// 圆角方形渐变终点（右下浅青蓝，与 Logo 一致）。
        static let menuBarIconGradientEnd = NSColor(hex: 0x86B5B7)
        /// 中央水滴渐变起点（顶部纯白）。
        static let menuBarIconDropTop = NSColor(hex: 0xFFFFFF)
        /// 中央水滴渐变终点（尖端浅薄荷，与 Logo 一致）。
        static let menuBarIconDropBottom = NSColor(hex: 0xC3E6DF)
        /// 图标细描边：浅色菜单栏深青压边、深色菜单栏浅薄荷提亮。
        static let menuBarIconRim = dynamicAlpha(light: (0x1A4E51, 0.55), dark: (0xBFE3E0, 0.60))
        /// 图标内缘高光。
        static let menuBarIconHighlight = NSColor.white.withAlphaComponent(0.22)
        /// 进度环轨道（半透明白）。
        static let menuBarIconTrack = NSColor.white.withAlphaComponent(0.32)
        /// 进度弧 / 暂停竖线（实心白）。
        static let menuBarIconProgress = NSColor.white
        /// 暂停态弱化进度弧。
        static let menuBarIconProgressMuted = NSColor.white.withAlphaComponent(0.40)
        /// 水滴与暂停竖线的柔和阴影。
        static let menuBarIconDropShadow = NSColor(hex: 0x0E3B3E, alpha: 0.28)
        /// 无通知权限降级角标（暖橙，与青绿底及白色进度弧形成强对比）。
        static let menuBarIconBadge = dynamic(light: 0xFF8A3D, dark: 0xFFB340)

        // MARK: 状态底色

        static func soft(_ base: NSColor, light: CGFloat = 0.10, dark: CGFloat = 0.16) -> NSColor {
            NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return base.withAlphaComponent(isDark ? dark : light)
            }
        }

        // MARK: 工具

        private static func dynamic(light: UInt32, dark: UInt32) -> NSColor {
            NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                return NSColor(hex: isDark ? dark : light)
            }
        }

        private static func dynamicAlpha(light: (UInt32, CGFloat), dark: (UInt32, CGFloat)) -> NSColor {
            NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let pair = isDark ? dark : light
                return NSColor(hex: pair.0, alpha: pair.1)
            }
        }
    }

    // MARK: - 字体

    enum Font {

        /// 辅助功能字号缩放系数（系统默认 13pt 时为 1.0）。
        static var scale: CGFloat {
            max(1.0, NSFont.systemFontSize / 13.0)
        }

        private static func font(_ size: CGFloat, weight: NSFont.Weight) -> NSFont {
            NSFont.systemFont(ofSize: (size * scale).rounded(), weight: weight)
        }

        private static func digits(_ size: CGFloat, weight: NSFont.Weight) -> NSFont {
            NSFont.monospacedDigitSystemFont(ofSize: (size * scale).rounded(), weight: weight)
        }

        /// 56 / semibold，等宽数字：全屏遮罩倒计时。
        static var display: NSFont { digits(56, weight: .semibold) }
        /// 34 / semibold：全屏遮罩主标题。
        static var title1: NSFont { font(34, weight: .semibold) }
        /// 22 / semibold：引导页标题、空态标题。
        static var title2: NSFont { font(22, weight: .semibold) }
        /// 17 / semibold：Popover 标题、设置页页标题。
        static var title3: NSFont { font(17, weight: .semibold) }
        /// 14 / semibold：卡片标题、分组标题。
        static var headline: NSFont { font(14, weight: .semibold) }
        /// 13 / regular：设置项正文、按钮。
        static var body: NSFont { font(13, weight: .regular) }
        /// 13 / medium：遮罩内长按条标题等强调正文。
        static var bodyMedium: NSFont { font(13, weight: .medium) }
        /// 15 / regular：全屏遮罩说明文字、强调正文。
        static var bodyLarge: NSFont { font(15, weight: .regular) }
        /// 15 / medium：全屏遮罩按钮。
        static var buttonLarge: NSFont { font(15, weight: .medium) }
        /// 12 / medium：次要正文、紧凑按钮、表格行。
        static var subhead: NSFont { font(12, weight: .medium) }
        /// 11 / regular：说明文字、单位、计数。
        static var caption: NSFont { font(11, weight: .regular) }
        /// 10 / medium：仅限徽标/角标数字，禁止用于正文。
        static var footnote: NSFont { font(10, weight: .medium) }
        /// 等宽数字（非标题场景，如数值、输入框）。
        static func number(_ size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
            digits(size, weight: weight)
        }
        /// 等宽正文字体：诊断日志。
        static var mono: NSFont {
            NSFont.monospacedSystemFont(ofSize: (11 * scale).rounded(), weight: .regular)
        }

        // MARK: 遮罩与大字号专用阶梯
        // 全屏强弹窗与悬浮卡专用，不复用 display/title1/bodyLarge/buttonLarge，
        // 以免改动 Popover、设置页等复用这些字号的界面布局。

        /// 96 / semibold，等宽数字：全屏遮罩倒计时（视觉焦点，层级最高）。
        static var overlayDisplay: NSFont { digits(96, weight: .semibold) }
        /// 52 / bold：全屏遮罩主标题。
        static var overlayTitle: NSFont { font(52, weight: .bold) }
        /// 44 / bold：全屏遮罩主标题（聚合列表模式专用，信息密度高时收紧一级）。
        static var overlayTitleLarge: NSFont { font(44, weight: .bold) }
        /// 22 / regular：全屏遮罩说明文字。
        static var overlayDetail: NSFont { font(22, weight: .regular) }
        /// 19 / medium：全屏遮罩解锁提示。
        static var overlayHint: NSFont { font(19, weight: .medium) }
        /// 20 / medium：全屏遮罩确认 / 稍后按钮。
        static var overlayButton: NSFont { font(20, weight: .medium) }
        /// 17 / medium：全屏遮罩长按跳过条标题。
        static var overlayLongPress: NSFont { font(17, weight: .medium) }
        /// 15 / semibold：全屏遮罩顶部类别徽章。
        static var overlayBadge: NSFont { font(15, weight: .semibold) }
        /// 17 / semibold：悬浮卡标题。
        static var floatingTitle: NSFont { font(17, weight: .semibold) }
        /// 13 / regular：悬浮卡正文。
        static var floatingBody: NSFont { font(13, weight: .regular) }
        /// 18 / semibold，等宽数字：悬浮卡数值。
        static var floatingInfo: NSFont { digits(18, weight: .semibold) }
        /// 14 / medium：悬浮卡按钮。
        static var floatingButton: NSFont { font(14, weight: .medium) }
        /// 11 / regular：悬浮卡倒计时。
        static var floatingCaption: NSFont { font(11, weight: .regular) }

        /// 按旧字号参数映射到最近的阶梯档位（用于 `textLabel(size:)` 这类通用工厂）。
        static func forSize(_ size: CGFloat) -> NSFont {
            switch size {
            case ..<11.5: return caption
            case ..<12.5: return subhead
            case ..<13.5: return body
            case ..<15.5: return bodyLarge
            case ..<17.5: return title3
            default: return title2
            }
        }
    }

    // MARK: - 间距（4pt 网格）

    enum Space {
        static let s1: CGFloat = 4
        static let s2: CGFloat = 8
        static let s3: CGFloat = 12
        static let s4: CGFloat = 16
        static let s5: CGFloat = 20
        static let s6: CGFloat = 24
        static let s8: CGFloat = 32
        /// 遮罩大字号排版专用间距（4pt 网格之间的微调档）。
        static let overlayTight: CGFloat = 6
        static let overlayLoose: CGFloat = 10
        static let overlayWide: CGFloat = 28
        /// 强弹窗中央卡片内边距与区块间距。
        static let overlayCardPadding: CGFloat = 44
        static let overlaySectionGap: CGFloat = 32
        /// v2.12.1 聚合列表：行内边距 / 行间距 / 摘要与列表间距。
        static let overlayListRowPaddingV: CGFloat = 10
        static let overlayListRowPaddingH: CGFloat = 14
        static let overlayListRowGap: CGFloat = 8
        static let overlayListTopGap: CGFloat = 12
        /// v3.5 摘要胶囊内边距（与 Apple pill 比例一致：上下 6、左右 16）。
        static let overlayPillPaddingV: CGFloat = 6
        static let overlayPillPaddingH: CGFloat = 16
        /// v3.5 类别徽章内边距（与摘要胶囊同族）。
        static let overlayBadgePaddingV: CGFloat = 6
        static let overlayBadgePaddingH: CGFloat = 14
        /// v3.5 徽章图标尺寸。
        static let overlayBadgeIconSize: CGFloat = 18
        /// 页面内边距。
        static let page: CGFloat = 16
        /// 卡片内边距。
        static let card: CGFloat = 20
        /// 分组卡片之间的纵向间距（页面级呼吸感）。
        static let sectionGap: CGFloat = 16
        /// 表单行之间的纵向间距。
        static let formRowGap: CGFloat = 10
    }

    // MARK: - 圆角

    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 10
        static let lg: CGFloat = 14
        static let xl: CGFloat = 18
        static let overlayCard: CGFloat = 28
        /// v2.12.1 聚合列表行圆角（与卡片 28 圆角保持比例）。
        static let overlayListRow: CGFloat = 12
        /// v3.5 类别徽章圆角（胶囊形，与摘要 pill 同族）。
        static let overlayBadge: CGFloat = 999
        static let pill: CGFloat = 999
    }

    // MARK: - 阴影

    enum Shadow {
        struct Spec {
            let color: NSColor
            let radius: CGFloat
            let yOffset: CGFloat
        }

        static let card = Spec(color: NSColor.black.withAlphaComponent(0.06), radius: 6, yOffset: -2)
        static let float = Spec(color: NSColor.black.withAlphaComponent(0.18), radius: 24, yOffset: -8)
        static let overlay = Spec(color: NSColor.black.withAlphaComponent(0.35), radius: 40, yOffset: -12)
        static let overlayCard = Spec(color: NSColor.black.withAlphaComponent(0.16), radius: 32, yOffset: -12)
        /// v3.5 强弹窗主按钮悬停投影（品牌色柔和扩散，Apple 主按钮质感）。
        static let overlayButtonGlow = Spec(color: NSColor(hex: 0x1F7AEC, alpha: 0.25), radius: 12, yOffset: -2)

        /// 深色模式下阴影减弱 40%。
        static func resolved(_ spec: Spec, isDark: Bool) -> Spec {
            guard isDark else { return spec }
            let alpha = min(1.0, spec.color.alphaComponent * 0.6)
            return Spec(color: spec.color.withAlphaComponent(alpha), radius: spec.radius, yOffset: spec.yOffset)
        }

        static func apply(_ spec: Spec, to layer: CALayer) {
            let isDark = NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let resolved = resolved(spec, isDark: isDark)
            layer.shadowColor = resolved.color.cgColor
            layer.shadowRadius = resolved.radius
            layer.shadowOffset = CGSize(width: 0, height: resolved.yOffset)
            layer.shadowOpacity = 1
        }
    }

    // MARK: - 动效

    enum Motion {
        static let fast: TimeInterval = 0.12
        static let base: TimeInterval = 0.20
        static let slow: TimeInterval = 0.32
        /// v3.5 强弹窗入场动效时长（克制、不过度表演）。
        static let overlayEntrance: TimeInterval = 0.30

        /// 系统开启「减少动效」时返回 0，否则返回原时长。
        static func duration(_ seconds: TimeInterval) -> TimeInterval {
            Accessibility.reduceMotion ? 0 : seconds
        }

        /// 克制的缓出曲线（impeccable 反模式清单：拒绝夸张弹跳，推荐 ease-out 类曲线）。
        static var easeOut: CAMediaTimingFunction {
            CAMediaTimingFunction(name: .easeOut)
        }
    }

    // MARK: - 辅助功能

    enum Accessibility {
        static var reduceMotion: Bool {
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
        static var reduceTransparency: Bool {
            NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        }
        static var increaseContrast: Bool {
            NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        }
    }
}

// MARK: - 颜色构造工具

extension NSColor {

    /// 用 0xRRGGBB 构造 sRGB 颜色。
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    /// 当前外观是否为深色。
    static var isDarkAppearance: Bool {
        NSApp?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
