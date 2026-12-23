import Foundation

/// 时钟抽象。Domain / Services 只依赖它，测试用 FakeClock 替换。
public protocol Clock: AnyObject {
    /// 墙钟，用于一切「几点」计算。
    var now: Date { get }
    /// 单调时钟（ContinuousClock 在系统睡眠期间继续走）。
    func monotonicNow() -> ContinuousClock.Instant
    /// 可取消地睡到某个墙钟时刻。已过期则立即返回。
    func sleep(until deadline: Date) async throws
}
