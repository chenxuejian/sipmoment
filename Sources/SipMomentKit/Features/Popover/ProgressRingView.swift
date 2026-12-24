import Foundation
import AppKit
import Combine

// MARK: - 进度环视图

/// 自绘进度环（CoreGraphics）：底轨 + 进度弧 + 中心文案 + 暂停标记。
/// 注意：不要复用 `ProgressRingRenderer.ringImage`（那是 18px 菜单栏模板图）。
@MainActor
final class ProgressRingView: NSView {

    private let drankLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")

    private var progress: Double = 0
    private var displayedProgress: Double = 0
    private var animationFrom: Double = 0
    private var animationStart: CFTimeInterval = 0
    private var animationTimer: Timer?
    private var pulseStart: CFTimeInterval = 0
    private var pulseTimer: Timer?
    private var isPaused: Bool = false
    private var isGoalReached: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        setupLabels()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupLabels() {
        drankLabel.font = SipTheme.Font.number(16, weight: .semibold)
        drankLabel.textColor = SipTheme.Color.textPrimary
        drankLabel.alignment = .center
        drankLabel.lineBreakMode = .byTruncatingTail
        drankLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = SipTheme.Font.caption
        subtitleLabel.textColor = SipTheme.Color.textSecondary
        subtitleLabel.alignment = .center
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        let inner = NSStackView(views: [drankLabel, subtitleLabel])
        inner.orientation = .vertical
        inner.alignment = .centerX
        inner.spacing = 2
        inner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(inner)

        NSLayoutConstraint.activate([
            inner.centerXAnchor.constraint(equalTo: centerXAnchor),
            inner.centerYAnchor.constraint(equalTo: centerYAnchor),
            drankLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 112),
            subtitleLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 118),
        ])
    }

    /// 用最新快照刷新环与中心文案。
    func configure(with snapshot: ProgressSnapshot) {
        let newProgress = min(max(snapshot.achievement, 0), 1)
        let wasGoalReached = isGoalReached
        progress = newProgress
        isPaused = snapshot.isPaused
        isGoalReached = snapshot.isGoalReached

        // 进度弧插值（减少动效时直接跳变）
        if SipTheme.Motion.duration(SipTheme.Motion.slow) <= 0 {
            displayedProgress = newProgress
            stopAnimation()
        } else if abs(newProgress - displayedProgress) > 0.0005 {
            startAnimation(from: displayedProgress, to: newProgress)
        }
        // 首次达标：一次 0.2s 脉冲
        if isGoalReached && !wasGoalReached {
            startPulse()
        }

        drankLabel.stringValue = "已喝 \(snapshot.drankMl) ml"
        if snapshot.isPaused {
            drankLabel.textColor = SipTheme.Color.textSecondary
            subtitleLabel.stringValue = "已暂停 · 目标 \(snapshot.goalMl) ml"
            subtitleLabel.textColor = SipTheme.Color.warning
        } else if snapshot.isGoalReached {
            drankLabel.textColor = SipTheme.Color.success
            subtitleLabel.stringValue = snapshot.overMl > 0
                ? "今日达标 · 超出 \(snapshot.overMl) ml"
                : "今日达标"
            subtitleLabel.textColor = SipTheme.Color.success
        } else {
            drankLabel.textColor = SipTheme.Color.textPrimary
            subtitleLabel.stringValue = "目标 \(snapshot.goalMl) ml · \(snapshot.percent)%"
            subtitleLabel.textColor = SipTheme.Color.textSecondary
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.progressIndicator)
        setAccessibilityLabel("饮水进度")
        setAccessibilityValue("已喝 \(snapshot.drankMl) ml，目标 \(snapshot.goalMl) ml")
        needsDisplay = true
    }

    private func startAnimation(from: Double, to: Double) {
        animationFrom = from
        animationStart = CACurrentMediaTime()
        animationTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func stopAnimation() {
        animationTimer?.invalidate()
        animationTimer = nil
    }

    private func tick() {
        let duration = max(0.001, SipTheme.Motion.duration(SipTheme.Motion.slow))
        let t = min(1.0, (CACurrentMediaTime() - animationStart) / duration)
        let eased = 1 - pow(1 - t, 3)
        displayedProgress = animationFrom + (progress - animationFrom) * eased
        needsDisplay = true
        if t >= 1.0 {
            displayedProgress = progress
            stopAnimation()
            needsDisplay = true
        }
    }

    private func startPulse() {
        pulseStart = CACurrentMediaTime()
        pulseTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickPulse() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pulseTimer = timer
    }

    private func tickPulse() {
        if CACurrentMediaTime() - pulseStart > 0.25 {
            pulseTimer?.invalidate()
            pulseTimer = nil
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let lineWidth: CGFloat = 9
        let side = min(bounds.width, bounds.height)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = max((side - lineWidth) / 2, 1)
        ctx.setLineWidth(lineWidth)
        ctx.setLineCap(.round)

        // 底轨
        let trackColor = isPaused
            ? SipTheme.Color.textTertiary.withAlphaComponent(0.22)
            : SipTheme.Color.track
        ctx.setStrokeColor(trackColor.cgColor)
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
        ctx.strokePath()

        // 进度弧（从 12 点方向顺时针）
        let clamped = min(max(displayedProgress, 0), 1)
        if clamped > 0.001 {
            let color: NSColor
            if isPaused {
                color = SipTheme.Color.textTertiary
            } else if isGoalReached {
                color = SipTheme.Color.success
            } else {
                color = SipTheme.Color.brand
            }
            ctx.setStrokeColor(color.cgColor)
            let start = CGFloat.pi / 2
            let end = start - 2 * CGFloat.pi * CGFloat(clamped)
            ctx.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: true)
            ctx.strokePath()
        }

        // 达标脉冲：外扩淡出圆环（0.2s）
        let pulseElapsed = CACurrentMediaTime() - pulseStart
        if pulseStart > 0 && pulseElapsed < 0.2 {
            let t = pulseElapsed / 0.2
            ctx.setLineWidth(3)
            ctx.setStrokeColor(SipTheme.Color.success.withAlphaComponent(0.45 * (1 - t)).cgColor)
            let pulseRadius = radius + 7 * CGFloat(t)
            ctx.addArc(center: center, radius: pulseRadius, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
            ctx.strokePath()
        }

        // 暂停标记：右上角小圆徽章 + 双竖线
        if isPaused {
            let offset = radius * 0.7071
            let bx = center.x + offset
            let by = center.y + offset
            let badgeRadius: CGFloat = 8
            ctx.setFillColor(SipTheme.Color.warning.cgColor)
            ctx.fillEllipse(in: CGRect(x: bx - badgeRadius, y: by - badgeRadius,
                                       width: badgeRadius * 2, height: badgeRadius * 2))
            ctx.setFillColor(SipTheme.Color.textOnBrand.cgColor)
            let barWidth: CGFloat = 2.2
            let barHeight: CGFloat = 8
            ctx.fill(CGRect(x: bx - 3.6, y: by - barHeight / 2, width: barWidth, height: barHeight))
            ctx.fill(CGRect(x: bx + 1.4, y: by - barHeight / 2, width: barWidth, height: barHeight))
        }
    }
}
