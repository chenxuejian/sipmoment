import Foundation

/// 期望值 / 缺口的**唯一来源**。菜单栏、Popover、通知文案都必须调用这里。
/// 纯函数：同一 (goal, schedule, at, calendar) 恒等返回（P0-04 验收）。
///
/// [架构决策 D2] 口径：
/// - 上班前 → 0
/// - 上午段 / 午休 / 下午段 → round(goal × elapsed / total)，**午休期间保持当时进度值，不回落为 0**
/// - 下班后 → goal（封顶）
public enum ExpectedIntakeCalculator {

    /// 已流逝的活跃分钟数（只累加两个工作段内的分钟）。
    public static func elapsedActiveMinutes(at date: Date, schedule: WorkSchedule, calendar: Calendar) -> Int {
        let m = calendar.minuteOfDay(of: date)

        let morningTotal = max(0, schedule.lunchStartMinute - schedule.startMinute)
        let afternoonTotal = max(0, schedule.endMinute - schedule.afternoonStartMinute)

        let e1 = min(max(0, m - schedule.startMinute), morningTotal)
        let e2 = min(max(0, m - schedule.afternoonStartMinute), afternoonTotal)
        return e1 + e2
    }

    /// 某一时刻「按进度应喝多少」。
    public static func expected(at date: Date, goalMl: Int, schedule: WorkSchedule, calendar: Calendar) -> Int {
        let total = schedule.totalActiveMinutes
        guard total > 0, goalMl > 0 else { return 0 }

        let elapsed = elapsedActiveMinutes(at: date, schedule: schedule, calendar: calendar)
        if elapsed <= 0 { return 0 }              // 上班前
        if elapsed >= total { return goalMl }     // 下班后封顶

        let raw = Double(goalMl) * Double(elapsed) / Double(total)
        return Int(raw.rounded(.toNearestOrAwayFromZero))
    }

    /// 缺口 = max(0, expected − drank)。只统计当天，不做跨日结转。
    public static func shortfall(expectedMl: Int, drankMl: Int) -> Int {
        max(0, expectedMl - drankMl)
    }

    /// 是否已达标。
    public static func isGoalReached(drankMl: Int, goalMl: Int) -> Bool {
        goalMl > 0 && drankMl >= goalMl
    }

    /// 达成率（0...1+）。
    public static func achievement(drankMl: Int, goalMl: Int) -> Double {
        guard goalMl > 0 else { return 0 }
        return Double(drankMl) / Double(goalMl)
    }
}
