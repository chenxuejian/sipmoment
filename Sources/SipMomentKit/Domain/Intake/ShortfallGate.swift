import Foundation

public enum GateResult: Equatable, Sendable {
    case proceed
    case suppressed
}

/// 进度门控（P0-04 / PRD 7.4(3)）：只在真缺口时响。
/// 阈值公式集中在这一处：`max(150, ceil(0.08 × goal))`。
public enum ShortfallGate {

    public static let absoluteFloorMl = 150
    public static let ratio = 0.08

    public static func threshold(goalMl: Int) -> Int {
        let ratioPart = Int((Double(goalMl) * ratio).rounded(.up))
        return max(absoluteFloorMl, ratioPart)
    }

    /// 严格 ≥：`shortfall == threshold` 时提醒。
    public static func evaluate(shortfallMl: Int, goalMl: Int) -> GateResult {
        shortfallMl >= threshold(goalMl: goalMl) ? .proceed : .suppressed
    }
}
