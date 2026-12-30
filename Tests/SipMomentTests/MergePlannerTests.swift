import Foundation
import SipMomentKit

enum MergePlannerTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    private static func cp(_ id: String, minute: Int, second: Int = 0) -> Checkpoint {
        Checkpoint(
            id: id,
            taskID: TaskIDs.water,
            localDate: day,
            at: cal.date(on: day, minuteOfDay: minute).addingTimeInterval(TimeInterval(second)),
            kind: .regular,
            sequence: 0)
    }

    private static func candidate(_ id: String,
                                  minute: Int,
                                  second: Int = 0,
                                  state: ReminderState = .planned,
                                  priority: Int = 0) -> MergeCandidate {
        MergeCandidate(
            checkpoint: cp(id, minute: minute, second: second),
            state: state,
            mergePriority: priority)
    }

    static var suite: TestSuite {
        TestSuite(name: "MergePlanner", cases: [
            TestCase(name: "空候选返回空结果") {
                let groups = MergePlanner.planMerges([])
                try expectEqual(groups.count, 0, "空输入应返回空数组")
            },
            TestCase(name: "单个候选生成 1 个 group，primary 为其本身、secondary 为 nil") {
                let c = candidate("a", minute: 600)
                let groups = MergePlanner.planMerges([c])
                try expectEqual(groups.count, 1, "应生成 1 组")
                try expectEqual(groups[0].primary, c.checkpoint, "primary 应为该候选")
                try expectNil(groups[0].secondary, "secondary 应为 nil")
            },
            TestCase(name: "两个 ±90 秒内同状态候选合并为 1 组") {
                let a = candidate("a", minute: 600)          // 10:00:00
                let b = candidate("b", minute: 600, second: 60) // 10:01:00
                let groups = MergePlanner.planMerges([b, a])
                try expectEqual(groups.count, 1, "应合并为 1 组")
                try expectEqual(groups[0].primary.id, "a", "较早者优先作为 primary")
                try expectEqual(groups[0].secondary?.id, "b", "secondary 应为 b")
            },
            TestCase(name: "两个时间相差超过 90 秒分为 2 组") {
                let a = candidate("a", minute: 600)            // 10:00:00
                let b = candidate("b", minute: 600, second: 120) // 10:02:00
                let groups = MergePlanner.planMerges([a, b])
                try expectEqual(groups.count, 2, "相差 120 秒应分为 2 组")
                try expectEqual(groups[0].primary.id, "a")
                try expectNil(groups[0].secondary)
                try expectEqual(groups[1].primary.id, "b")
                try expectNil(groups[1].secondary)
            },
            TestCase(name: "三个时间相近候选 maxItems=2 只合并 2 个，另一个单独成组") {
                let a = candidate("a", minute: 600)             // 10:00:00
                let b = candidate("b", minute: 600, second: 30)  // 10:00:30
                let c = candidate("c", minute: 600, second: 60)  // 10:01:00
                let groups = MergePlanner.planMerges([a, b, c])
                try expectEqual(groups.count, 2, "应生成 2 组（1 合并组 + 1 单独组）")
                try expectEqual(groups[0].primary.id, "a")
                try expectEqual(groups[0].secondary?.id, "b")
                try expectEqual(groups[1].primary.id, "c", "第 3 项应单独成组")
                try expectNil(groups[1].secondary, "单独组 secondary 为 nil")
            },
            TestCase(name: "escalated 候选被排除，不参与合并且不出现在结果中") {
                let now = cal.date(on: day, minuteOfDay: 600)
                let escalated = ReminderState.escalated(windowID: "w1", shownAt: now, unlockableAt: now)
                let a = candidate("esc1", minute: 600, state: escalated)
                let b = candidate("plan1", minute: 600, second: 10, state: .planned)
                let c = candidate("esc2", minute: 605, state: escalated)
                let groups = MergePlanner.planMerges([a, b, c])
                try expectEqual(groups.count, 1, "仅非 escalated 候选参与")
                try expectEqual(groups[0].primary.id, "plan1")
                try expectNil(groups[0].secondary)

                let onlyEscalated = MergePlanner.planMerges([a, c])
                try expectEqual(onlyEscalated.count, 0, "全为 escalated 时结果为空")
            },
            TestCase(name: "mergePriority 高的候选成为 primary") {
                let low = candidate("low", minute: 600, priority: 1)
                let high = candidate("high", minute: 600, second: 60, priority: 5)
                let groups = MergePlanner.planMerges([low, high])
                try expectEqual(groups.count, 1, "应合并为 1 组")
                try expectEqual(groups[0].primary.id, "high", "优先级高者应为 primary")
                try expectEqual(groups[0].secondary?.id, "low", "低优先级为 secondary")
            },
            TestCase(name: "时间差恰好 90 秒合并，91 秒不合并") {
                let a = candidate("a", minute: 600)
                let at90 = candidate("b90", minute: 601, second: 30) // 10:01:30 = +90s
                let merged = MergePlanner.planMerges([a, at90])
                try expectEqual(merged.count, 1, "恰好 90 秒（≤ window）应合并")
                try expectEqual(merged[0].primary.id, "a")
                try expectEqual(merged[0].secondary?.id, "b90")

                let at91 = candidate("b91", minute: 601, second: 31) // +91s
                let split = MergePlanner.planMerges([a, at91])
                try expectEqual(split.count, 2, "91 秒（> window）不应合并")
                try expectEqual(split[0].primary.id, "a")
                try expectEqual(split[1].primary.id, "b91")
            },
            TestCase(name: "不同状态候选不合并，且不同状态会中断贪心分组") {
                let a = candidate("a", minute: 600, state: .planned)
                let b = candidate("b", minute: 600, second: 30, state: .preNotice)
                let c = candidate("c", minute: 601, state: .planned)
                let groups = MergePlanner.planMerges([a, b, c])
                try expectEqual(groups.count, 3, "状态不同且中间不同状态中断分组，应各自成组")
                try expectEqual(groups[0].primary.id, "a")
                try expectNil(groups[0].secondary)
                try expectEqual(groups[1].primary.id, "b")
                try expectNil(groups[1].secondary)
                try expectEqual(groups[2].primary.id, "c")
                try expectNil(groups[2].secondary)
            },
            TestCase(name: "同状态类型但关联值不同的候选可合并") {
                let now = cal.date(on: day, minuteOfDay: 600)
                let s1 = ReminderState.notified(deliveryID: "d1", notifiedAt: now, snoozeCount: 0)
                let s2 = ReminderState.notified(deliveryID: "d2", notifiedAt: now, snoozeCount: 2)
                let a = candidate("a", minute: 600, state: s1)
                let b = candidate("b", minute: 600, second: 30, state: s2)
                let groups = MergePlanner.planMerges([a, b])
                try expectEqual(groups.count, 1, "mergeKind 相同（notified）应合并")
                try expectEqual(groups[0].primary.id, "a")
                try expectEqual(groups[0].secondary?.id, "b")
            },
            TestCase(name: "windowSeconds=0 仅合并同一时刻，负值钳制为 0") {
                let a = candidate("a", minute: 600)
                let same = candidate("same", minute: 600)
                let near = candidate("near", minute: 600, second: 1)

                let zeroSame = MergePlanner.planMerges([a, same], windowSeconds: 0)
                try expectEqual(zeroSame.count, 1, "window=0 且同一时刻应合并")
                try expectEqual(zeroSame[0].secondary?.id, "same")

                let zeroNear = MergePlanner.planMerges([a, near], windowSeconds: 0)
                try expectEqual(zeroNear.count, 2, "window=0 且相差 1 秒不应合并")

                let negSame = MergePlanner.planMerges([a, same], windowSeconds: -10)
                try expectEqual(negSame.count, 1, "负 window 钳制为 0，同一时刻应合并")
                let negNear = MergePlanner.planMerges([a, near], windowSeconds: -10)
                try expectEqual(negNear.count, 2, "负 window 钳制为 0，相差 1 秒不合并")
            },
            TestCase(name: "maxItems=1 时每组仅取 1 项，其余单独成组") {
                let a = candidate("a", minute: 600)
                let b = candidate("b", minute: 600, second: 30)
                let groups = MergePlanner.planMerges([a, b], maxItems: 1)
                try expectEqual(groups.count, 2, "maxItems=1 应生成 2 个单元素组")
                try expectEqual(groups[0].primary.id, "a")
                try expectNil(groups[0].secondary, "maxItems=1 时无 secondary")
                try expectEqual(groups[1].primary.id, "b")
                try expectNil(groups[1].secondary)

                let clamped = MergePlanner.planMerges([a, b], maxItems: 0)
                try expectEqual(clamped.count, 2, "maxItems=0 钳制为 1")
                try expectNil(clamped[0].secondary)
            },
            TestCase(name: "结果按 primary 时间排序稳定") {
                let c = candidate("c", minute: 610) // 10:10
                let a = candidate("a", minute: 600) // 10:00
                let b = candidate("b", minute: 605) // 10:05
                let groups = MergePlanner.planMerges([c, a, b])
                try expectEqual(groups.count, 3, "彼此相差 > 90 秒应各自成组")
                try expectEqual(groups.map { $0.primary.id }, ["a", "b", "c"],
                                "应按时间升序输出")
            },
            TestCase(name: "相同时间不同 mergePriority 时高优先级在前") {
                let low = candidate("low", minute: 600, priority: 1)
                let high = candidate("high", minute: 600, priority: 10)
                let groups = MergePlanner.planMerges([low, high])
                try expectEqual(groups.count, 1, "同一时刻同状态应合并")
                try expectEqual(groups[0].primary.id, "high", "高优先级为 primary")
                try expectEqual(groups[0].secondary?.id, "low", "低优先级为 secondary")
            },

            // MARK: v2.12 融合提醒：N 项合并 / 去重 / 摘要文案

            TestCase(name: "maxItems=3 时三项窗口内合并为一组，items 按优先级排序") {
                let a = candidate("a", minute: 600, priority: 1)     // 10:00:00
                let b = candidate("b", minute: 600, second: 30, priority: 100) // 10:00:30 高优先级
                let c = candidate("c", minute: 600, second: 60, priority: 50)  // 10:01:00
                let groups = MergePlanner.planMerges([a, b, c], maxItems: 3)
                try expectEqual(groups.count, 1, "三项都在窗口内且 maxItems=3 应合并为一组")
                try expectEqual(groups[0].items.count, 3, "items 应含 3 项")
                try expectEqual(groups[0].items.map(\.id), ["b", "c", "a"],
                                "items 应按 mergePriority 降序排列")
                try expectEqual(groups[0].primary.id, "b", "最高优先级为 primary")
                try expectEqual(groups[0].secondary?.id, "c", "次项为 c")
            },
            TestCase(name: "maxItems=2 时三项窗口内取优先级前 2 合并、溢出项单独成组") {
                let a = candidate("a", minute: 600, priority: 1)
                let b = candidate("b", minute: 600, second: 30, priority: 100)
                let c = candidate("c", minute: 600, second: 60, priority: 50)
                let groups = MergePlanner.planMerges([a, b, c], maxItems: 2)
                try expectEqual(groups.count, 2, "应生成 2 组（1 合并组 + 1 单独组）")
                // 贪心分组以触发项（时间最早）为锚点；组内按 mergePriority 取前 2（b、c），
                // 溢出项 a 单独成组（不丢弃，走独立通道）。最终按 primary 时间升序输出。
                try expectEqual(groups[0].items.map(\.id), ["a"], "溢出项 a 单独成组（时间最早）")
                try expectEqual(groups[1].items.map(\.id), ["b", "c"], "合并组取优先级前 2")
            },
            TestCase(name: "相同 checkpointID 去重，只保留一次") {
                let a = candidate("dup", minute: 600, priority: 5)
                let dup = candidate("dup", minute: 600, second: 30, priority: 5)
                let b = candidate("b", minute: 600, second: 60, priority: 1)
                let groups = MergePlanner.planMerges([a, dup, b], maxItems: 3)
                try expectEqual(groups.count, 1, "去重后应合并为一组")
                try expectEqual(groups[0].items.count, 2, "重复 ID 只保留一次")
                try expectEqual(groups[0].items.map(\.id), ["dup", "b"],
                                "去重后保留先出现者（时间最早）")
            },
            TestCase(name: "summaryText 输出「N 项待办」") {
                let a = candidate("a", minute: 600)
                let b = candidate("b", minute: 600, second: 30)
                let single = MergePlanner.planMerges([a], maxItems: 3)
                try expectEqual(MergePlanner.summaryText(for: single[0]), "1 项待办",
                                "单项组摘要为「1 项待办」")
                let merged = MergePlanner.planMerges([a, b], maxItems: 3)
                try expectEqual(MergePlanner.summaryText(for: merged[0]), "2 项待办",
                                "两项组摘要为「2 项待办」")
            },
            TestCase(name: "subtitle 输出 HH:mm 时间列表") {
                let a = candidate("a", minute: 600)          // 10:00
                let b = candidate("b", minute: 600, second: 30) // 10:00（同分钟）
                let groups = MergePlanner.planMerges([a, b], maxItems: 3)
                let subtitle = MergePlanner.subtitle(for: groups[0], calendar: cal)
                try expectEqual(subtitle, "10:00 · 10:00", "subtitle 应为时间用 · 连接")
            }
        ])
    }
}
