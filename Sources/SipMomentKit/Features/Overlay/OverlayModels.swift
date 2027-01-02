import Foundation
import AppKit
import Combine

// MARK: - 严格模式视图模型

/// 严格模式全屏界面的状态与倒计时逻辑。
/// 多屏共享同一个实例：通过 `addObserver` 支持多个观察者（全屏视图每屏一个），
/// 同时保留 `onChange` 以兼容单回调订阅。
@MainActor
final class BreakViewModel: NSObject {

    let request: FullScreenRequest
    /// 倒计时总时长（用于进度条比例），至少为 1。
    let totalSeconds: Int

    var remainingSeconds: Int = 0 {
        didSet {
            if oldValue != remainingSeconds { notifyChange() }
        }
    }

    var isUnlocked: Bool = false {
        didSet {
            if oldValue != isUnlocked { notifyChange() }
        }
    }

    /// 实时状态行（来自当前当日实际饮水记录）；变更时通知全屏视图调用 `refreshUI()`。
    var statusText: String? = nil {
        didSet {
            if oldValue != statusText { notifyChange() }
        }
    }

    var onConfirm: (() -> Void)?
    /// 点击三档容量按钮回调（参数为所选 ml）；喝水三档模式使用。
    var onQuickLog: ((Int) -> Void)?
    /// v2.12：聚合列表「全部完成」回调（参数为组内全部检查点 ID）。
    var onCompleteAll: (([String]) -> Void)?
    /// v3.4：Digest 逐项开关回调（任务 ID + 是否启用）。
    var onToggleItem: ((TaskID, Bool) -> Void)?
    /// v3.4：打开统一处理中心（重新启用已关闭项）。
    var onOpenBatchCenter: (() -> Void)?
    /// v3.4：本次弹窗内已被用户关闭的提醒项（即时从列表移除）。
    var disabledTaskIDs: Set<TaskID> = []
    var onSnooze: (() -> Void)?
    var onSkip: (() -> Void)?
    var onExitStrictMode: (() -> Void)?

    /// 单回调订阅（兼容旧接口）
    var onChange: (() -> Void)?

    private var observers: [UUID: () -> Void] = [:]
    private var countdownTask: Task<Void, Never>?

    init(request: FullScreenRequest) {
        self.request = request
        self.totalSeconds = max(1, request.countdownSeconds)
        self.remainingSeconds = max(0, request.countdownSeconds)
        self.isUnlocked = request.countdownSeconds <= 0
        super.init()
    }

    /// 解锁进度 0...1（1 表示倒计时结束、可确认）。
    var unlockProgress: Double {
        guard totalSeconds > 0 else { return 1 }
        return min(1, max(0, Double(totalSeconds - remainingSeconds) / Double(totalSeconds)))
    }

    /// 注册观察者，返回可用于移除的 token。支持多屏同时观察。
    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    func removeObserver(_ token: UUID) {
        observers.removeValue(forKey: token)
    }

    private func notifyChange() {
        onChange?()
        for handler in observers.values {
            handler()
        }
    }

    func start() {
        countdownTask?.cancel()
        guard !isUnlocked else { return }
        countdownTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await ContinuousClock().sleep(for: .seconds(1))
                guard !Task.isCancelled, let self = self else { return }
                if self.remainingSeconds <= 1 {
                    self.remainingSeconds = 0
                    self.isUnlocked = true
                    return
                }
                self.remainingSeconds -= 1
            }
        }
    }

    func stop() {
        countdownTask?.cancel()
        countdownTask = nil
    }
}
