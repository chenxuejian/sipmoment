import Foundation

/// 解释性文案：给数字与原因，不催促（PRD 7.1 原则 2）。
public struct NotificationCopy: Equatable, Sendable {
    public let title: String
    public let body: String
    public let secondaryLine: String?

    public init(title: String, body: String, secondaryLine: String? = nil) {
        self.title = title
        self.body = body
        self.secondaryLine = secondaryLine
    }
}

/// 饮水任务的文案模板（纯函数）。
public enum WaterCopy {

    public static func make(kind: Checkpoint.Kind,
                     expectedMl: Int,
                     drankMl: Int,
                     shortfallMl: Int,
                     goalMl: Int,
                     isSnoozeResume: Bool) -> NotificationCopy {

        let progress = "已喝 \(drankMl) / \(goalMl) ml"

        if isSnoozeResume {
            return NotificationCopy(
                title: "刚才说的那杯 · \(progress)",
                body: "按现在进度应喝约 \(expectedMl) ml，还差 \(shortfallMl) ml。"
            )
        }

        switch kind {
        case .opening:
            return NotificationCopy(
                title: "上班了，先喝一口 · \(progress)",
                body: "今天目标 \(goalMl) ml，现在应喝约 \(expectedMl) ml，还差 \(shortfallMl) ml。先来一杯开个好头。"
            )
        case .closing:
            return NotificationCopy(
                title: "今天收工前 · \(progress)",
                body: "现在应喝约 \(expectedMl) ml，还差 \(shortfallMl) ml。喝完这杯就达标。"
            )
        case .regular, .segmentStart:
            return NotificationCopy(
                title: "该喝水了 · \(progress)",
                body: "现在应喝约 \(expectedMl) ml，还差 \(shortfallMl) ml。起来接杯水吧。"
            )
        }
    }

    /// 全屏强弹窗（及悬浮卡）的实时状态行：唯一事实源为当前当日实际记录。
    /// 文案包含「已喝 X / Y ml」「还差 Z ml」「今天 P%」，与 `ProgressService.snapshot` 同源。
    public static func statusLine(drankMl: Int, expectedMl: Int, goalMl: Int) -> String {
        let shortfall = ExpectedIntakeCalculator.shortfall(expectedMl: expectedMl, drankMl: drankMl)
        let percent = goalMl > 0 ? Int((Double(drankMl) / Double(goalMl) * 100).rounded()) : 0
        return "已喝 \(drankMl) / \(goalMl) ml · 还差 \(max(0, shortfall)) ml · 今天 \(percent)%"
    }

    /// 下班总结（P1-05 可选）
    public static func closingSummary(entryCount: Int, totalMl: Int, goalMl: Int) -> NotificationCopy {
        let rate = goalMl > 0 ? Int((Double(totalMl) / Double(goalMl) * 100).rounded()) : 0
        return NotificationCopy(
            title: "今天收工",
            body: "共记录 \(entryCount) 次 \(totalMl) ml，达标 \(rate)%。"
        )
    }

    /// 达标文案（P1-05）
    public static func goalReached(drankMl: Int, goalMl: Int) -> NotificationCopy {
        let over = max(0, drankMl - goalMl)
        return NotificationCopy(
            title: "今日达标",
            body: "\(drankMl) / \(goalMl) ml，超出 \(over) ml。"
        )
    }
}
