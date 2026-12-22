import Foundation
import SipMomentKit

enum SnoozePlannerTests {
    static var suite: TestSuite {
        TestSuite(name: "SnoozePlanner", cases: [
            TestCase(name: "次数用尽应返回 exhausted") {
                let cal = Calendar.sipMoment
                let day = LocalDate(year: 2024, month: 1, day: 15)
                let cp = Checkpoint(id: "water-1", taskID: "water", localDate: day,
                                    at: cal.date(on: day, minuteOfDay: 600), kind: .regular, sequence: 0)
                let plan = SnoozePlanner.planSnooze(
                    checkpoint: cp, now: cp.at, minutes: 10, count: 2, limit: 2,
                    schedule: .default, checkpoints: [], calendar: cal)
                try expect(plan.outcome == .exhausted, "count=2, limit=2 应 exhausted")
            },
            TestCase(name: "正常重排应返回 reschedule 且 count+1") {
                let cal = Calendar.sipMoment
                let day = LocalDate(year: 2024, month: 1, day: 15)
                let cp = Checkpoint(id: "water-1", taskID: "water", localDate: day,
                                    at: cal.date(on: day, minuteOfDay: 600), kind: .regular, sequence: 0)
                let plan = SnoozePlanner.planSnooze(
                    checkpoint: cp, now: cp.at, minutes: 10, count: 0, limit: 2,
                    schedule: .default, checkpoints: [], calendar: cal)
                if case .reschedule(let at, let count) = plan.outcome {
                    try expectEqual(count, 1, "count 应为 0+1=1")
                    try expectEqual(at, cp.at.addingTimeInterval(600), "at 应为 now+10min")
                } else {
                    throw TestError.assertionFailed("应返回 reschedule")
                }
            },
            TestCase(name: "晚于下一检查点应合并") {
                let cal = Calendar.sipMoment
                let day = LocalDate(year: 2024, month: 1, day: 15)
                let cp = Checkpoint(id: "water-1", taskID: "water", localDate: day,
                                    at: cal.date(on: day, minuteOfDay: 600), kind: .regular, sequence: 0)
                let next = Checkpoint(id: "water-2", taskID: "water", localDate: day,
                                      at: cal.date(on: day, minuteOfDay: 660), kind: .regular, sequence: 1)
                // now=10:00, snooze 90min → 11:30，晚于 next(11:00) → 合并
                let plan = SnoozePlanner.planSnooze(
                    checkpoint: cp, now: cp.at, minutes: 90, count: 0, limit: 2,
                    schedule: .default, checkpoints: [cp, next], calendar: cal)
                if case .mergeIntoNext(let merged) = plan.outcome {
                    try expectEqual(merged.id, "water-2", "应合并到 water-2")
                } else {
                    throw TestError.assertionFailed("应返回 mergeIntoNext")
                }
            },
            TestCase(name: "落在下班后应返回 pastWorkHours") {
                let cal = Calendar.sipMoment
                let day = LocalDate(year: 2024, month: 1, day: 15)
                let cp = Checkpoint(id: "water-1", taskID: "water", localDate: day,
                                    at: cal.date(on: day, minuteOfDay: 1070), kind: .regular, sequence: 0)
                // now=17:50, snooze 30min → 18:20，超过 endMinute(1080=18:00)
                let plan = SnoozePlanner.planSnooze(
                    checkpoint: cp, now: cp.at, minutes: 30, count: 0, limit: 2,
                    schedule: .default, checkpoints: [], calendar: cal)
                try expect(plan.outcome == .pastWorkHours, "18:20 超过下班应 pastWorkHours")
            },
            TestCase(name: "负分钟数应钳制为 0") {
                let cal = Calendar.sipMoment
                let day = LocalDate(year: 2024, month: 1, day: 15)
                let cp = Checkpoint(id: "water-1", taskID: "water", localDate: day,
                                    at: cal.date(on: day, minuteOfDay: 600), kind: .regular, sequence: 0)
                let plan = SnoozePlanner.planSnooze(
                    checkpoint: cp, now: cp.at, minutes: -5, count: 0, limit: 2,
                    schedule: .default, checkpoints: [], calendar: cal)
                if case .reschedule(let at, _) = plan.outcome {
                    try expectEqual(at, cp.at, "负分钟应钳制为 0，at == now")
                } else {
                    throw TestError.assertionFailed("应返回 reschedule")
                }
            }
        ])
    }
}