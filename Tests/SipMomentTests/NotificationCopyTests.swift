import Foundation
import SipMomentKit

enum NotificationCopyTests {
    static var suite: TestSuite {
        TestSuite(name: "NotificationCopy", cases: [
            TestCase(name: "opening 标题与正文含进度与缺口数字") {
                let copy = WaterCopy.make(
                    kind: .opening,
                    expectedMl: 300,
                    drankMl: 120,
                    shortfallMl: 180,
                    goalMl: 2000,
                    isSnoozeResume: false
                )
                try expect(copy.title.contains("上班了"), "标题应含「上班了」")
                try expect(copy.title.contains("已喝 120 / 2000 ml"), "标题应含进度")
                try expect(copy.body.contains("300"), "正文应含 expected")
                try expect(copy.body.contains("180"), "正文应含 shortfall")
                try expect(copy.body.contains("2000"), "正文应含 goal")
                try expectNil(copy.secondaryLine, "secondaryLine 应为 nil")
            },
            TestCase(name: "closing 标题含「收工」") {
                let copy = WaterCopy.make(
                    kind: .closing,
                    expectedMl: 1900,
                    drankMl: 1500,
                    shortfallMl: 400,
                    goalMl: 2000,
                    isSnoozeResume: false
                )
                try expect(copy.title.contains("收工"), "标题应含「收工」")
                try expect(copy.title.contains("已喝 1500 / 2000 ml"), "标题应含进度")
                try expect(copy.body.contains("1900"), "正文应含 expected")
                try expect(copy.body.contains("400"), "正文应含 shortfall")
            },
            TestCase(name: "regular 标题为「该喝水了 · 已喝 ...」") {
                let copy = WaterCopy.make(
                    kind: .regular,
                    expectedMl: 500,
                    drankMl: 200,
                    shortfallMl: 300,
                    goalMl: 2000,
                    isSnoozeResume: false
                )
                try expectEqual(copy.title, "该喝水了 · 已喝 200 / 2000 ml")
                try expect(copy.body.contains("500"), "正文应含 expected")
                try expect(copy.body.contains("300"), "正文应含 shortfall")
            },
            TestCase(name: "segmentStart 与 regular 文案一致") {
                let start = WaterCopy.make(
                    kind: .segmentStart,
                    expectedMl: 900,
                    drankMl: 600,
                    shortfallMl: 300,
                    goalMl: 2000,
                    isSnoozeResume: false
                )
                let regular = WaterCopy.make(
                    kind: .regular,
                    expectedMl: 900,
                    drankMl: 600,
                    shortfallMl: 300,
                    goalMl: 2000,
                    isSnoozeResume: false
                )
                try expectEqual(start.title, "该喝水了 · 已喝 600 / 2000 ml")
                try expectEqual(start, regular, "segmentStart 应与 regular 相同")
            },
            TestCase(name: "isSnoozeResume=true 时标题含「刚才说的那杯」且优先于 kind") {
                let copy = WaterCopy.make(
                    kind: .opening,
                    expectedMl: 500,
                    drankMl: 250,
                    shortfallMl: 250,
                    goalMl: 2000,
                    isSnoozeResume: true
                )
                try expect(copy.title.contains("刚才说的那杯"), "标题应含「刚才说的那杯」")
                try expect(copy.title.contains("已喝 250 / 2000 ml"), "标题应含进度")
                try expect(copy.body.contains("500"), "正文应含 expected")
                try expect(copy.body.contains("250"), "正文应含 shortfall")
                try expect(!copy.title.contains("上班了"), "应优先于 opening 文案")
            },
            TestCase(name: "closingSummary 达标率四舍五入") {
                let exact = WaterCopy.closingSummary(entryCount: 8, totalMl: 1500, goalMl: 2000)
                try expectEqual(exact.title, "今天收工")
                try expect(exact.body.contains("共记录 8 次 1500 ml"), "正文应含次数与总量")
                try expect(exact.body.contains("达标 75%"), "1500/2000 应为 75%")

                let third = WaterCopy.closingSummary(entryCount: 3, totalMl: 1000, goalMl: 3000)
                try expect(third.body.contains("达标 33%"), "1000/3000 应四舍五入为 33%")

                let twoThird = WaterCopy.closingSummary(entryCount: 3, totalMl: 2000, goalMl: 3000)
                try expect(twoThird.body.contains("达标 67%"), "2000/3000 应四舍五入为 67%")
            },
            TestCase(name: "closingSummary goal=0 时达标率为 0") {
                let copy = WaterCopy.closingSummary(entryCount: 0, totalMl: 500, goalMl: 0)
                try expect(copy.body.contains("达标 0%"), "goal=0 时 rate 应为 0")
                try expect(copy.body.contains("共记录 0 次 500 ml"), "仍应展示次数与总量")
            },
            TestCase(name: "goalReached 超出量 = max(0, drank - goal)") {
                let over = WaterCopy.goalReached(drankMl: 2200, goalMl: 2000)
                try expectEqual(over.title, "今日达标")
                try expect(over.body.contains("2200 / 2000 ml"), "正文应含进度")
                try expect(over.body.contains("超出 200 ml"), "应显示超出 200 ml")

                let exact = WaterCopy.goalReached(drankMl: 2000, goalMl: 2000)
                try expect(exact.body.contains("超出 0 ml"), "恰好达标超出应为 0")
            },
            TestCase(name: "secondaryLine 恒为 nil") {
                let copies = [
                    WaterCopy.make(kind: .opening, expectedMl: 0, drankMl: 0, shortfallMl: 0, goalMl: 2000, isSnoozeResume: false),
                    WaterCopy.make(kind: .regular, expectedMl: 0, drankMl: 0, shortfallMl: 0, goalMl: 2000, isSnoozeResume: true),
                    WaterCopy.closingSummary(entryCount: 1, totalMl: 200, goalMl: 2000),
                    WaterCopy.goalReached(drankMl: 2000, goalMl: 2000)
                ]
                for copy in copies {
                    try expectNil(copy.secondaryLine, "secondaryLine 应为 nil")
                }
            }
        ])
    }
}
