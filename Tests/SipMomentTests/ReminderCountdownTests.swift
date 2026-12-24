import Foundation
import SipMomentKit

/// 各提醒事项实时倒计时的纯逻辑测试。
enum ReminderCountdownTests {

    private static func makeCP(_ taskID: TaskID, _ minute: Int, day: LocalDate) -> Checkpoint {
        let at = day.startOfDay(in: Calendar.sipMoment).addingTimeInterval(TimeInterval(minute * 60))
        let hh = String(format: "%02d:%02d", minute / 60, minute % 60)
        return Checkpoint(id: "\(taskID)-\(day.iso)-\(hh)", taskID: taskID,
                          localDate: day, at: at, kind: .regular, sequence: 0)
    }

    static var suite: TestSuite {
        TestSuite(name: "ReminderCountdown", cases: [
            TestCase(name: "按任务顺序计算各启用事项的下次倒计时") {
                let day = LocalDate(year: 2026, month: 12, day: 24)
                let cal = Calendar.sipMoment
                // now = 10:00
                let now = day.startOfDay(in: cal).addingTimeInterval(600 * 60)
                let cp = [
                    makeCP(TaskIDs.water, 540, day: day),   // 09:00 已过
                    makeCP(TaskIDs.water, 600, day: day),   // 10:00 恰好当前（不算未来）
                    makeCP(TaskIDs.water, 630, day: day),   // 10:30 → 30 分钟
                    makeCP(TaskIDs.eyeRest, 615, day: day), // 10:15 → 15 分钟
                    makeCP(TaskIDs.standUp, 660, day: day), // 11:00 → 60 分钟
                ]
                let result = ReminderCountdownService.countdowns(
                    now: now, checkpoints: cp, terminalIDs: [],
                    taskOrder: [TaskIDs.water, TaskIDs.eyeRest, TaskIDs.standUp],
                    displayNames: [TaskIDs.water: "喝水", TaskIDs.eyeRest: "护眼", TaskIDs.standUp: "起身"]
                )
                try expectEqual(result.count, 3)
                try expectEqual(result[0].taskID, TaskIDs.water)
                try expectEqual(result[0].secondsRemaining, 1800)
                try expectEqual(result[1].taskID, TaskIDs.eyeRest)
                try expectEqual(result[1].secondsRemaining, 900)
                try expectEqual(result[2].taskID, TaskIDs.standUp)
                try expectEqual(result[2].secondsRemaining, 3600)
                try expectEqual(result[1].displayName, "护眼")
            },

            TestCase(name: "忽略已终结检查点并顺延到下一个") {
                let day = LocalDate(year: 2026, month: 12, day: 24)
                let cal = Calendar.sipMoment
                let now = day.startOfDay(in: cal).addingTimeInterval(600 * 60)
                let first = makeCP(TaskIDs.water, 615, day: day)
                let second = makeCP(TaskIDs.water, 645, day: day)
                let result = ReminderCountdownService.countdowns(
                    now: now, checkpoints: [first, second], terminalIDs: [first.id],
                    taskOrder: [TaskIDs.water], displayNames: [TaskIDs.water: "喝水"]
                )
                try expectEqual(result.count, 1)
                try expectEqual(result[0].nextFireAt, second.at)
                try expectEqual(result[0].secondsRemaining, 2700)
            },

            TestCase(name: "今日无后续检查点时返回 nil 而非提前归零") {
                let day = LocalDate(year: 2026, month: 12, day: 24)
                let cal = Calendar.sipMoment
                let now = day.startOfDay(in: cal).addingTimeInterval(1200 * 60)
                let cp = [makeCP(TaskIDs.water, 630, day: day)]
                let result = ReminderCountdownService.countdowns(
                    now: now, checkpoints: cp, terminalIDs: [],
                    taskOrder: [TaskIDs.water, TaskIDs.eyeRest],
                    displayNames: [TaskIDs.water: "喝水"]
                )
                try expectEqual(result.count, 1)
                try expect(result[0].isFinishedToday)
                try expectNil(result[0].secondsRemaining)
                try expectNil(result[0].nextFireAt)
            },

            TestCase(name: "禁用任务（无检查点）不出现在结果中") {
                let day = LocalDate(year: 2026, month: 12, day: 24)
                let result = ReminderCountdownService.countdowns(
                    now: day.startOfDay(in: Calendar.sipMoment),
                    checkpoints: [makeCP(TaskIDs.water, 600, day: day)],
                    terminalIDs: [],
                    taskOrder: [TaskIDs.water, TaskIDs.stretch, TaskIDs.pomodoro],
                    displayNames: [:]
                )
                try expectEqual(result.count, 1)
                try expectEqual(result[0].taskID, TaskIDs.water)
            },

            TestCase(name: "剩余秒数向上取整且不为负") {
                let day = LocalDate(year: 2026, month: 12, day: 24)
                let cal = Calendar.sipMoment
                let cp = makeCP(TaskIDs.water, 601, day: day)
                let now = cp.at.addingTimeInterval(-0.4)
                let result = ReminderCountdownService.countdowns(
                    now: now, checkpoints: [cp], terminalIDs: [],
                    taskOrder: [TaskIDs.water], displayNames: [:]
                )
                try expectEqual(result[0].secondsRemaining, 1)
            },

            TestCase(name: "terminalIDs 只提取已终结状态") {
                let now = Date()
                let map: [String: ReminderState] = [
                    "a": .completed(entryID: "e1", amountMl: 250),
                    "b": .skipped(reason: .userAction),
                    "c": .missed(reason: .manualPause),
                    "d": .planned,
                    "e": .notified(deliveryID: "d1", notifiedAt: now, snoozeCount: 0),
                    "f": .snoozed(until: now, count: 1, originCheckpointID: "a"),
                ]
                let ids = ReminderCountdownService.terminalIDs(from: map)
                try expectEqual(ids, ["a", "b", "c"])
            },

            TestCase(name: "时间格式化 MM:SS 与 H:MM:SS 稳定显示") {
                try expectEqual(ReminderCountdownService.format(seconds: 0), "00:00")
                try expectEqual(ReminderCountdownService.format(seconds: 5), "00:05")
                try expectEqual(ReminderCountdownService.format(seconds: 65), "01:05")
                try expectEqual(ReminderCountdownService.format(seconds: 3599), "59:59")
                try expectEqual(ReminderCountdownService.format(seconds: 3600), "1:00:00")
                try expectEqual(ReminderCountdownService.format(seconds: 3661), "1:01:01")
                try expectEqual(ReminderCountdownService.format(seconds: -3), "00:00")
            },
        ])
    }
}
