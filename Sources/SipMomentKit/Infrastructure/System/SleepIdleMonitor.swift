import Foundation
import AppKit
import CoreGraphics

/// 睡眠 / 唤醒 / 锁屏 / 解锁 / 空闲 事件源。只发事件，不判断业务。
///
/// 权限：`CGEventSource.secondsSinceLastEventType` 只读时间戳，不需要 TCC 授权（C5）。
@MainActor
final class SleepIdleMonitor {

    private(set) var sleepState: SleepState = .awake
    private(set) var idleSeconds: Double = 0

    /// 往总线发事件的回调（由 AppContainer 注入）。
    var onEvent: ((ReminderEvent) -> Void)?

    private var observers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var idleTask: Task<Void, Never>?
    private var isIdle = false
    private var started = false

    private let log = AppLog(category: "sleepIdle")

    // MARK: 生命周期

    func start() {
        guard !started else { return }
        started = true

        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleSleep() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleWake() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleLock() }
        })
        observers.append(center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleUnlock() }
        })

        // 锁屏 / 解锁（分布式通知；备选方案是 CGSessionCopyCurrentDictionary）
        let distributed = DistributedNotificationCenter.default()
        distributedObservers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleLock() }
        })
        distributedObservers.append(distributed.addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.handleUnlock() }
        })

        startIdleLoop()
    }

    func stop() {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers.removeAll()
        for observer in distributedObservers { DistributedNotificationCenter.default().removeObserver(observer) }
        distributedObservers.removeAll()
        idleTask?.cancel()
        idleTask = nil
        started = false
    }

    // MARK: 睡眠 / 锁屏

    private func handleSleep() {
        guard sleepState != .asleep else { return }
        sleepState = .asleep
        log.event("sleep")
        onEvent?(.sleep)
    }

    private func handleWake() {
        guard sleepState != .awake else { return }
        sleepState = .awake
        log.event("wake")
        onEvent?(.wake(at: Date()))
    }

    private func handleLock() {
        guard sleepState != .locked else { return }
        sleepState = .locked
        log.event("lock")
        onEvent?(.lock)
    }

    private func handleUnlock() {
        guard sleepState == .locked else { return }
        sleepState = .awake
        log.event("unlock")
        onEvent?(.unlock)
    }

    // MARK: 空闲（30 s 一次，只读时间戳，不监听具体事件）

    private func startIdleLoop() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await ContinuousClock().sleep(for: .seconds(30))
                guard let self = self else { return }
                self.pollIdle()
            }
        }
        // 立即读一次，避免启动后 30 s 内空闲状态是陈旧值
        pollIdle()
    }

    /// 读系统空闲秒数。`0xFFFFFFFF` 即 `kCGAnyInputEventType`。
    static func currentIdleSeconds() -> Double {
        let anyEvent = CGEventType(rawValue: 0xFFFFFFFF) ?? .null
        let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEvent)
        return max(0, seconds)
    }

    func pollIdle() {
        let seconds = SleepIdleMonitor.currentIdleSeconds()
        idleSeconds = seconds
        let threshold = Double(currentIdleThresholdMinutes) * 60

        if seconds >= threshold, !isIdle {
            isIdle = true
            log.event("idleBegan")
            onEvent?(.idleBegan)
        } else if seconds < threshold, isIdle {
            isIdle = false
            log.event("idleEnded")
            onEvent?(.idleEnded)
        }
    }

    /// 由容器在设置变更时更新。
    var currentIdleThresholdMinutes: Int = 15
}
