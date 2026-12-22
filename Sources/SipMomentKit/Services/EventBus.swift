import Foundation

enum AppEvent: Sendable {
    case reminder(ReminderEvent)
    case intakeChanged
    case settingsChanged
    case progressChanged
}

/// 事件总线（AsyncStream 多订阅者）。所有系统监视器往总线发事件，只有 `ReminderEngine` 消费 `.reminder`。
final class EventBus: @unchecked Sendable {

    private var continuations: [UUID: AsyncStream<AppEvent>.Continuation] = [:]
    private let lock = NSLock()

    func stream() -> AsyncStream<AppEvent> {
        let id = UUID()
        return AsyncStream { continuation in
            lock.lock()
            continuations[id] = continuation
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                guard let self = self else { return }
                self.lock.lock()
                self.continuations.removeValue(forKey: id)
                self.lock.unlock()
            }
        }
    }

    func publish(_ event: AppEvent) {
        lock.lock()
        let targets = Array(continuations.values)
        lock.unlock()
        for continuation in targets {
            continuation.yield(event)
        }
    }
}
