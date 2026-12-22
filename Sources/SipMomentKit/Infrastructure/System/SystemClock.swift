import Foundation

/// 墙钟 + 单调时钟。`sleep(until:)` 用 `ContinuousClock`（睡眠期间继续走），
/// 到期若进程被冻结则唤醒后立刻返回 —— 由 reducer 的「过期不补发」判定兜底。
final class SystemClock: Clock {

    private let monotonic = ContinuousClock()

    var now: Date { Date() }

    func monotonicNow() -> ContinuousClock.Instant { monotonic.now }

    func sleep(until deadline: Date) async throws {
        let delta = deadline.timeIntervalSinceNow
        guard delta > 0 else { return }
        try await monotonic.sleep(for: .seconds(delta), tolerance: .milliseconds(500))
    }
}
