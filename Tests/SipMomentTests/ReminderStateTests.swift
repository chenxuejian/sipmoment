import Foundation
import SipMomentKit

enum ReminderStateTests {
    static var suite: TestSuite {
        TestSuite(name: "ReminderState", cases: [
            TestCase(name: "终态判定 - completed/skipped/missed 为终态") {
                try expect(ReminderState.completed(entryID: "e1", amountMl: 200).isTerminal, "completed 应终态")
                try expect(ReminderState.skipped(reason: .userAction).isTerminal, "skipped 应终态")
                try expect(ReminderState.missed(reason: .lunch).isTerminal, "missed 应终态")
            },
            TestCase(name: "终态判定 - 非终态") {
                try expect(!ReminderState.planned.isTerminal, "planned 非终态")
                try expect(!ReminderState.preNotice.isTerminal, "preNotice 非终态")
                let now = Date()
                try expect(!ReminderState.notified(deliveryID: "d1", notifiedAt: now, snoozeCount: 0).isTerminal, "notified 非终态")
                try expect(!ReminderState.escalated(windowID: "w1", shownAt: now, unlockableAt: now).isTerminal, "escalated 非终态")
                try expect(!ReminderState.snoozed(until: now, count: 1, originCheckpointID: "c1").isTerminal, "snoozed 非终态")
            },
            TestCase(name: "活跃态判定 - notified/escalated/snoozed 为活跃") {
                let now = Date()
                try expect(ReminderState.notified(deliveryID: "d1", notifiedAt: now, snoozeCount: 0).isActive, "notified 应活跃")
                try expect(ReminderState.escalated(windowID: "w1", shownAt: now, unlockableAt: now).isActive, "escalated 应活跃")
                try expect(ReminderState.snoozed(until: now, count: 1, originCheckpointID: "c1").isActive, "snoozed 应活跃")
            },
            TestCase(name: "活跃态判定 - 非活跃") {
                try expect(!ReminderState.planned.isActive, "planned 非活跃")
                try expect(!ReminderState.completed(entryID: "e1", amountMl: 200).isActive, "completed 非活跃")
            },
            TestCase(name: "kindLabel 稳定标签") {
                try expectEqual(ReminderState.planned.kindLabel, "planned")
                try expectEqual(ReminderState.preNotice.kindLabel, "preNotice")
                try expectEqual(ReminderState.completed(entryID: "e1", amountMl: 200).kindLabel, "completed")
                try expectEqual(ReminderState.skipped(reason: .userAction).kindLabel, "skipped")
                try expectEqual(ReminderState.missed(reason: .lunch).kindLabel, "missed")
            },
            TestCase(name: "MissReason displayName 覆盖") {
                try expectEqual(MissReason.gateSuppressed.displayName, "缺口未达门限")
                try expectEqual(MissReason.snoozeLimit.displayName, "稍后次数用尽")
                try expectEqual(MissReason.pastWorkHours.displayName, "已过下班")
                try expectEqual(MissReason.lunch.displayName, "午休")
            },
            TestCase(name: "SkipReason displayName 覆盖") {
                try expectEqual(SkipReason.userAction.displayName, "用户跳过")
                try expectEqual(SkipReason.longPressExit.displayName, "长按退出")
                try expectEqual(SkipReason.strictDegraded.displayName, "严格模式降级")
            },
            TestCase(name: "mergeKind 与 kindLabel 一致") {
                try expectEqual(ReminderState.planned.mergeKind, ReminderState.planned.kindLabel)
                try expectEqual(ReminderState.missed(reason: .lunch).mergeKind, "missed")
            }
        ])
    }
}