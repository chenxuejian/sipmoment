import Foundation
import AppKit
import Combine

// MARK: - 长按跳过控件

/// 可按住的自定义控件：按住满 3 秒触发 `onComplete`，提前松开则取消并重置。
@MainActor
final class LongPressSkipControl: NSView {

    var onComplete: (() -> Void)?

    private let holdDuration: TimeInterval = 3.0
    private let idleText = "长按 3 秒跳过这次"
    private let holdingText = "继续按住以跳过…"
    private let doneText = "已跳过"

    private let titleLabel = NSTextField(labelWithString: "")
    private let progressIndicator = NSProgressIndicator()

    private var timer: Timer?
    private var startTime: TimeInterval = 0
    private var isHolding = false
    private var didTrigger = false

    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    convenience init() {
        self.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        timer?.invalidate()
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = SipTheme.Radius.xl
        layer?.backgroundColor = SipTheme.Color.overlayControlFill.cgColor
        layer?.borderColor = SipTheme.Color.overlayControlStroke.cgColor
        layer?.borderWidth = 1

        titleLabel.stringValue = idleText
        titleLabel.font = SipTheme.Font.overlayLongPress
        titleLabel.textColor = SipTheme.Color.textOnOverlay
        titleLabel.alignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(titleLabel)

        progressIndicator.style = .bar
        progressIndicator.isIndeterminate = false
        progressIndicator.minValue = 0
        progressIndicator.maxValue = 1
        progressIndicator.doubleValue = 0
        progressIndicator.controlSize = .small
        progressIndicator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(progressIndicator)

        NSLayoutConstraint.activate([
            titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            progressIndicator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            progressIndicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            progressIndicator.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            progressIndicator.heightAnchor.constraint(equalToConstant: 8)
        ])
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard !isHolding else { return }
        isHolding = true
        didTrigger = false
        startTime = Date().timeIntervalSinceReferenceDate
        titleLabel.stringValue = holdingText
        progressIndicator.doubleValue = 0
        stopTimer()

        let t = Timer(timeInterval: 0.05, target: self, selector: #selector(handleTimer), userInfo: nil, repeats: true)
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    override func mouseDragged(with event: NSEvent) {
        guard isHolding else { return }
        let point = convert(event.locationInWindow, from: nil)
        if !bounds.contains(point) {
            cancelHold()
        }
    }

    override func mouseUp(with event: NSEvent) {
        if didTrigger {
            resetVisuals()
        } else if isHolding {
            cancelHold()
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            cancelHold()
        }
    }

    @objc private func handleTimer() {
        guard isHolding, !didTrigger else { return }
        let elapsed = Date().timeIntervalSinceReferenceDate - startTime
        let progress = min(1.0, elapsed / holdDuration)
        progressIndicator.doubleValue = progress
        if progress >= 1.0 {
            didTrigger = true
            isHolding = false
            stopTimer()
            titleLabel.stringValue = doneText
            onComplete?()
        }
    }

    private func cancelHold() {
        stopTimer()
        resetVisuals()
    }

    private func resetVisuals() {
        isHolding = false
        didTrigger = false
        progressIndicator.doubleValue = 0
        titleLabel.stringValue = idleText
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

// MARK: - 解锁进度条

/// 强弹窗倒计时解锁进度条：自绘圆角轨道 + 品牌色填充，随 `progress` 刷新。
@MainActor
final class OverlayProgressBar: NSView {

    var progress: Double = 0 {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let track = SipTheme.Color.overlayCountdownTrack
            let fill = SipTheme.Color.brand
            let radius = bounds.height / 2
            track.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
            let width = bounds.width * CGFloat(min(1, max(0, progress)))
            guard width > 0.5 else { return }
            fill.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: width, height: bounds.height),
                         xRadius: radius, yRadius: radius).fill()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
