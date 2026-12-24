import Foundation
import AppKit

/// 用 CoreGraphics 绘制菜单栏**彩色非模板图**（isTemplate = false），
/// 风格与 App Logo 一致：圆角方形青绿渐变底 + 中央白色→浅薄荷水滴（尖朝下）
/// + 明亮的白色进度环。浅色与深色菜单栏下均通过自适应描边与内缘高光保持清晰。
@MainActor
enum ProgressRingRenderer {

    /// 生成菜单栏状态图标。
    ///
    /// - Parameters:
    ///   - progress: 0...1 的饮水进度，顺时针自 12 点方向增长。
    ///   - size: 图标边长（pt），默认 21（20–22 区间，较原 19pt 更醒目）。
    ///   - lineWidth: 进度环线宽（pt）。
    ///   - isPaused: 暂停态显示双竖线并弱化进度弧。
    ///   - isGoalReached: 达标态满圈亮白进度 + 水滴高亮与星芒。
    ///   - badge: 无通知权限降级角标数量，> 0 时右上角显示醒目暖橙圆点。
    ///   - appearance: 菜单栏外观；nil 时从图形上下文或 App 有效外观解析。
    static func ringImage(progress: Double,
                          size: CGFloat = 21,
                          lineWidth: CGFloat = 2.4,
                          isPaused: Bool = false,
                          isGoalReached: Bool = false,
                          badge: Int = 0,
                          appearance: NSAppearance? = nil) -> NSImage {

        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let resolvedAppearance = appearance ?? NSAppearance.currentDrawing()
            let theme = IconTheme(appearance: resolvedAppearance)

            let side = min(rect.width, rect.height)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let tileInset = side * 0.04
            let tile = rect.insetBy(dx: tileInset, dy: tileInset)
            let tileSide = min(tile.width, tile.height)
            let cornerRadius = tileSide * 0.235
            let tilePath = CGPath(roundedRect: tile, cornerWidth: cornerRadius,
                                  cornerHeight: cornerRadius, transform: nil)

            // 1. 圆角方形渐变底（左上深青 → 右下浅青蓝，与 Logo 同色）
            drawTile(in: context, path: tilePath, tile: tile, colors: theme)

            // 2. 自适应细描边 + 内缘高光：浅色菜单栏压边、深色菜单栏提亮
            drawFrame(in: context, path: tilePath, tile: tile,
                      cornerRadius: cornerRadius, side: side, colors: theme)

            // 3. 进度环：半透明白轨道 + 实心白进度弧（12 点顺时针）
            drawRing(in: context, center: center, tileSide: tileSide, side: side,
                     lineWidth: lineWidth, progress: progress,
                     isPaused: isPaused, isGoalReached: isGoalReached, colors: theme)

            // 4. 中央语义：暂停双竖线 / 常态水滴
            if isPaused {
                drawPauseBars(in: context, center: center, side: side, colors: theme)
            } else {
                drawDrop(in: context, center: center, side: side,
                         highlighted: isGoalReached, colors: theme)
                if isGoalReached {
                    drawSparkle(in: context, center: center, side: side, color: theme.progress)
                }
            }

            // 5. 降级角标：右上角暖橙圆点，外圈透明间隔避免与进度弧粘连
            if badge > 0 {
                drawBadge(in: context, tile: tile, side: side, colors: theme)
            }

            return true
        }
        image.isTemplate = false
        return image
    }

    // MARK: - 分层绘制

    /// 圆角方形青绿渐变底。
    private static func drawTile(in context: CGContext,
                                 path: CGPath,
                                 tile: CGRect,
                                 colors: IconTheme) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [colors.gradientStart, colors.gradientEnd] as CFArray,
            locations: [0, 1]
        ) else { return }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(gradient,
                                   start: CGPoint(x: tile.minX, y: tile.maxY),
                                   end: CGPoint(x: tile.maxX, y: tile.minY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    /// 自适应描边与顶部内缘高光。
    private static func drawFrame(in context: CGContext,
                                  path: CGPath,
                                  tile: CGRect,
                                  cornerRadius: CGFloat,
                                  side: CGFloat,
                                  colors: IconTheme) {
        context.saveGState()
        context.addPath(path)
        context.setStrokeColor(colors.rim)
        context.setLineWidth(max(0.6, side * 0.038))
        context.strokePath()

        let highlightTile = tile.insetBy(dx: side * 0.055, dy: side * 0.055)
        let highlightPath = CGPath(roundedRect: highlightTile,
                                   cornerWidth: cornerRadius * 0.82,
                                   cornerHeight: cornerRadius * 0.82,
                                   transform: nil)
        context.addPath(highlightPath)
        context.setStrokeColor(colors.highlight)
        context.setLineWidth(max(0.4, side * 0.028))
        context.strokePath()
        context.restoreGState()
    }

    /// 轨道与进度弧：y 向上坐标系中 12 点为 pi/2，顺时针为角度递减。
    private static func drawRing(in context: CGContext,
                                 center: CGPoint,
                                 tileSide: CGFloat,
                                 side: CGFloat,
                                 lineWidth: CGFloat,
                                 progress: Double,
                                 isPaused: Bool,
                                 isGoalReached: Bool,
                                 colors: IconTheme) {
        let ringInset = side * 0.105
        let radius = max(1.0, tileSide / 2 - ringInset - lineWidth / 2)
        context.saveGState()
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)

        context.setStrokeColor(colors.track)
        context.addArc(center: center, radius: radius,
                       startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        context.strokePath()

        let clamped = max(0, min(1, progress))
        let effective = isGoalReached ? 1.0 : clamped
        if effective > 0.001 {
            context.setStrokeColor(isPaused ? colors.progressMuted : colors.progress)
            let start = CGFloat.pi / 2
            let end = start - 2 * .pi * CGFloat(effective)
            context.addArc(center: center, radius: radius,
                           startAngle: start, endAngle: end, clockwise: true)
            context.strokePath()
        }
        context.restoreGState()
    }

    /// 中央水滴：圆润顶部 + 向下尖端，白色→浅薄荷渐变并带柔和阴影。
    private static func drawDrop(in context: CGContext,
                                 center: CGPoint,
                                 side: CGFloat,
                                 highlighted: Bool,
                                 colors: IconTheme) {
        let height = side * 0.44
        let halfWidth = side * 0.15
        let tipY = center.y - height * 0.5
        let topY = center.y + height * 0.5
        let path = CGMutablePath()
        path.move(to: CGPoint(x: center.x, y: tipY))
        path.addCurve(to: CGPoint(x: center.x, y: topY),
                      control1: CGPoint(x: center.x - halfWidth * 1.12, y: tipY + height * 0.50),
                      control2: CGPoint(x: center.x - halfWidth * 1.12, y: topY))
        path.addCurve(to: CGPoint(x: center.x, y: tipY),
                      control1: CGPoint(x: center.x + halfWidth * 1.12, y: topY),
                      control2: CGPoint(x: center.x + halfWidth * 1.12, y: tipY + height * 0.50))
        path.closeSubpath()

        // 先填充底色以投射柔和阴影
        context.saveGState()
        context.setShadow(offset: CGSize(width: side * 0.01, height: -side * 0.035),
                          blur: side * 0.075, color: colors.dropShadow)
        context.setFillColor(colors.dropTop)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()

        // 再裁剪绘制白→浅薄荷渐变（达标时整体提亮为纯白）
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [colors.dropTop, highlighted ? colors.progress : colors.dropBottom] as CFArray,
            locations: [0, 1]
        ) else { return }
        context.saveGState()
        context.addPath(path)
        context.clip()
        context.drawLinearGradient(gradient,
                                   start: CGPoint(x: center.x, y: topY),
                                   end: CGPoint(x: center.x, y: tipY),
                                   options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    /// 暂停态双竖线（圆角端点）。
    private static func drawPauseBars(in context: CGContext,
                                      center: CGPoint,
                                      side: CGFloat,
                                      colors: IconTheme) {
        let barWidth = max(1.5, side * 0.085)
        let barHeight = side * 0.27
        let gap = side * 0.075
        let totalWidth = barWidth * 2 + gap
        let leftX = center.x - totalWidth / 2
        let rightX = center.x + totalWidth / 2 - barWidth
        let y = center.y - barHeight / 2
        let left = CGPath(roundedRect: CGRect(x: leftX, y: y, width: barWidth, height: barHeight),
                          cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)
        let right = CGPath(roundedRect: CGRect(x: rightX, y: y, width: barWidth, height: barHeight),
                           cornerWidth: barWidth / 2, cornerHeight: barWidth / 2, transform: nil)

        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -side * 0.02),
                          blur: side * 0.06, color: colors.dropShadow)
        context.setFillColor(colors.progress)
        context.addPath(left)
        context.addPath(right)
        context.fillPath()
        context.restoreGState()
    }

    /// 达标态星芒：位于水滴左上方，与进度环内侧保持清晰间距。
    private static func drawSparkle(in context: CGContext,
                                    center: CGPoint,
                                    side: CGFloat,
                                    color: CGColor) {
        let radius = side * 0.042
        let p = CGPoint(x: center.x - side * 0.185, y: center.y + side * 0.080)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: p.x, y: p.y + radius))
        path.addQuadCurve(to: CGPoint(x: p.x + radius, y: p.y),
                          control: CGPoint(x: p.x + radius * 0.18, y: p.y + radius * 0.18))
        path.addQuadCurve(to: CGPoint(x: p.x, y: p.y - radius),
                          control: CGPoint(x: p.x + radius * 0.18, y: p.y - radius * 0.18))
        path.addQuadCurve(to: CGPoint(x: p.x - radius, y: p.y),
                          control: CGPoint(x: p.x - radius * 0.18, y: p.y - radius * 0.18))
        path.addQuadCurve(to: CGPoint(x: p.x, y: p.y + radius),
                          control: CGPoint(x: p.x - radius * 0.18, y: p.y + radius * 0.18))
        path.closeSubpath()

        context.saveGState()
        context.setFillColor(color)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
    }

    /// 降级角标：右上角暖橙圆点，先以透明环清除下方渐变与进度弧避免粘连。
    private static func drawBadge(in context: CGContext,
                                  tile: CGRect,
                                  side: CGFloat,
                                  colors: IconTheme) {
        let dot = side * 0.28
        let gap = side * 0.045
        let center = CGPoint(x: tile.maxX - dot * 0.45, y: tile.maxY - dot * 0.45)
        let gapRect = CGRect(x: center.x - dot / 2 - gap,
                             y: center.y - dot / 2 - gap,
                             width: dot + 2 * gap, height: dot + 2 * gap)
        context.saveGState()
        context.setBlendMode(.clear)
        context.fillEllipse(in: gapRect)
        context.restoreGState()

        let dotRect = CGRect(x: center.x - dot / 2, y: center.y - dot / 2,
                             width: dot, height: dot)
        context.saveGState()
        context.setFillColor(colors.badgeFill)
        context.fillEllipse(in: dotRect)
        context.setStrokeColor(colors.rim)
        context.setLineWidth(max(0.5, side * 0.03))
        context.strokeEllipse(in: dotRect.insetBy(dx: 0.25, dy: 0.25))
        context.restoreGState()
    }

    // MARK: - 外观解析

    /// 按当前菜单栏外观解析设计令牌，避免动态色在非视图上下文中回退到错误外观。
    @MainActor
    private struct IconTheme {
        let gradientStart: CGColor
        let gradientEnd: CGColor
        let dropTop: CGColor
        let dropBottom: CGColor
        let rim: CGColor
        let highlight: CGColor
        let track: CGColor
        let progress: CGColor
        let progressMuted: CGColor
        let dropShadow: CGColor
        let badgeFill: CGColor

        init(appearance: NSAppearance?) {
            let target = appearance ?? NSAppearance.currentDrawing()
            func cg(_ color: NSColor) -> CGColor {
                var resolved: CGColor = color.cgColor
                target.performAsCurrentDrawingAppearance { resolved = color.cgColor }
                return resolved
            }
            gradientStart = cg(SipTheme.Color.menuBarIconGradientStart)
            gradientEnd = cg(SipTheme.Color.menuBarIconGradientEnd)
            dropTop = cg(SipTheme.Color.menuBarIconDropTop)
            dropBottom = cg(SipTheme.Color.menuBarIconDropBottom)
            rim = cg(SipTheme.Color.menuBarIconRim)
            highlight = cg(SipTheme.Color.menuBarIconHighlight)
            track = cg(SipTheme.Color.menuBarIconTrack)
            progress = cg(SipTheme.Color.menuBarIconProgress)
            progressMuted = cg(SipTheme.Color.menuBarIconProgressMuted)
            dropShadow = cg(SipTheme.Color.menuBarIconDropShadow)
            badgeFill = cg(SipTheme.Color.menuBarIconBadge)
        }
    }
}
