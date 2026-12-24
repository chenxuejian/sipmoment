import Foundation
import AppKit

/// 用 CoreGraphics 把进度环画成**模板图**（isTemplate = true，随菜单栏深浅自动适配）。
/// 模板图只使用 alpha 通道：轨道 alpha 低、进度弧 alpha 高。
/// 视觉规格见 `docs/UI-DESIGN-SPEC.md` 3.6 节（19pt / 2.6 线宽 / 轨道 0.22 / 角标 5.0）。
@MainActor
enum ProgressRingRenderer {

    static func ringImage(progress: Double,
                          size: CGFloat = 19,
                          lineWidth: CGFloat = 2.6,
                          isPaused: Bool = false,
                          isGoalReached: Bool = false,
                          badge: Int = 0) -> NSImage {

        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }

            let center = CGPoint(x: rect.midX, y: rect.midY)
            let radius = (min(rect.width, rect.height) - lineWidth) / 2
            context.setLineWidth(lineWidth)
            context.setLineCap(.round)

            // 轨道（0.22：更轻，突出进度弧）
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.22).cgColor)
            context.addArc(center: center, radius: radius,
                           startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
            context.strokePath()

            if isPaused {
                // 暂停：两条竖线（"||"），间距 0.36r、高 1.0r
                context.setStrokeColor(NSColor.black.withAlphaComponent(0.95).cgColor)
                context.setLineWidth(max(1.6, lineWidth * 0.8))
                let barHeight = radius * 1.0
                for offset in [-radius * 0.36, radius * 0.36] {
                    context.move(to: CGPoint(x: center.x + offset, y: center.y - barHeight / 2))
                    context.addLine(to: CGPoint(x: center.x + offset, y: center.y + barHeight / 2))
                }
                context.strokePath()
            } else {
                let clamped = max(0, min(1, progress))
                if clamped > 0.001 {
                    context.setStrokeColor(NSColor.black.withAlphaComponent(1.0).cgColor)
                    let end = -.pi / 2 + 2 * .pi * clamped
                    context.addArc(center: center, radius: radius,
                                   startAngle: -.pi / 2, endAngle: end, clockwise: false)
                    context.strokePath()
                }
                if isGoalReached {
                    // 达标：中心实心点 0.42r
                    context.setFillColor(NSColor.black.withAlphaComponent(0.95).cgColor)
                    let dot = max(1.8, radius * 0.42)
                    context.fillEllipse(in: CGRect(x: center.x - dot / 2, y: center.y - dot / 2, width: dot, height: dot))
                }
            }

            if badge > 0 {
                // 角标：右上角实心小圆，直径 5.0，外圈留 1px 透明环避免与进度弧粘连
                let dot: CGFloat = 5.0
                let origin = CGPoint(x: rect.maxX - dot, y: rect.maxY - dot)
                context.setBlendMode(.clear)
                context.fillEllipse(in: CGRect(x: origin.x - 1, y: origin.y - 1, width: dot + 2, height: dot + 2))
                context.setBlendMode(.normal)
                context.setFillColor(NSColor.black.withAlphaComponent(1.0).cgColor)
                context.fillEllipse(in: CGRect(x: origin.x, y: origin.y, width: dot, height: dot))
            }

            return true
        }
        image.isTemplate = true
        return image
    }
}
