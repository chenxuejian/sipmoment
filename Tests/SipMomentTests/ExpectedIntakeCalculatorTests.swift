import Foundation
import SipMomentKit

enum ExpectedIntakeCalculatorTests {
    static var suite: TestSuite {
        TestSuite(name: "ExpectedIntakeCalculator", cases: [
            TestCase(name: "elapsedActiveMinutes - 上班前应为 0") {
                let cal = Calendar.sipMoment
                let date = cal.date(on: LocalDate(year: 2024, month: 1, day: 15), minuteOfDay: 480) // 08:00
                let schedule = WorkSchedule.default
                let result = ExpectedIntakeCalculator.elapsedActiveMinutes(at: date, schedule: schedule, calendar: cal)
                try expectEqual(result, 0, "08:00 在 08:30 之前，应为 0")
            },
            TestCase(name: "elapsedActiveMinutes - 上午段中段") {
                let cal = Calendar.sipMoment
                let date = cal.date(on: LocalDate(year: 2024, month: 1, day: 15), minuteOfDay: 600) // 10:00
                let schedule = WorkSchedule.default
                let result = ExpectedIntakeCalculator.elapsedActiveMinutes(at: date, schedule: schedule, calendar: cal)
                try expectEqual(result, 90, "10:00 - 08:30 = 90 分钟")
            },
            TestCase(name: "elapsedActiveMinutes - 午休期间保持上午段") {
                let cal = Calendar.sipMoment
                let date = cal.date(on: LocalDate(year: 2024, month: 1, day: 15), minuteOfDay: 750) // 12:30
                let schedule = WorkSchedule.default
                let result = ExpectedIntakeCalculator.elapsedActiveMinutes(at: date, schedule: schedule, calendar: cal)
                try expectEqual(result, 210, "午休期间只算上午段 08:30-12:00 = 210 分钟")
            },
            TestCase(name: "elapsedActiveMinutes - 下午段") {
                let cal = Calendar.sipMoment
                let date = cal.date(on: LocalDate(year: 2024, month: 1, day: 15), minuteOfDay: 900) // 15:00
                let schedule = WorkSchedule.default
                let result = ExpectedIntakeCalculator.elapsedActiveMinutes(at: date, schedule: schedule, calendar: cal)
                // 上午段 210 + 下午段 (15:00 - 13:30) = 210 + 90 = 300
                try expectEqual(result, 300, "上午 210 + 下午 90 = 300")
            },
            TestCase(name: "elapsedActiveMinutes - 下班后应为总活跃分钟") {
                let cal = Calendar.sipMoment
                let date = cal.date(on: LocalDate(year: 2024, month: 1, day: 15), minuteOfDay: 1100) // 18:20
                let schedule = WorkSchedule.default
                let result = ExpectedIntakeCalculator.elapsedActiveMinutes(at: date, schedule: schedule, calendar: cal)
                try expectEqual(result, 480, "下班后应为总活跃分钟 480")
            },
            TestCase(name: "expected - 上班前应为 0") {
                let cal = Calendar.sipMoment
                let date = cal.date(on: LocalDate(year: 2024, month: 1, day: 15), minuteOfDay: 480) // 08:00
                let schedule = WorkSchedule.default
                let result = ExpectedIntakeCalculator.expected(at: date, goalMl: 2000, schedule: schedule, calendar: cal)
                try expectEqual(result, 0, "上班前期望值应为 0")
            },
            TestCase(name: "expected - 上午段中段约 375ml") {
                let cal = Calendar.sipMoment
                let date = cal.date(on: LocalDate(year: 2024, month: 1, day: 15), minuteOfDay: 600) // 10:00
                let schedule = WorkSchedule.default
                let result = ExpectedIntakeCalculator.expected(at: date, goalMl: 2000, schedule: schedule, calendar: cal)
                // 90 / 480 * 2000 = 375
                try expectEqual(result, 375, "90/480 * 2000 = 375")
            },
            TestCase(name: "expected - 午休期间保持上午段进度") {
                let cal = Calendar.sipMoment
                let date = cal.date(on: LocalDate(year: 2024, month: 1, day: 15), minuteOfDay: 750) // 12:30
                let schedule = WorkSchedule.default
                let result = ExpectedIntakeCalculator.expected(at: date, goalMl: 2000, schedule: schedule, calendar: cal)
                // 210 / 480 * 2000 = 875
                try expectEqual(result, 875, "午休期间保持 210/480 * 2000 = 875")
            },
            TestCase(name: "expected - 下班后封顶为 goal") {
                let cal = Calendar.sipMoment
                let date = cal.date(on: LocalDate(year: 2024, month: 1, day: 15), minuteOfDay: 1100) // 18:20
                let schedule = WorkSchedule.default
                let result = ExpectedIntakeCalculator.expected(at: date, goalMl: 2000, schedule: schedule, calendar: cal)
                try expectEqual(result, 2000, "下班后封顶为 goal")
            },
            TestCase(name: "shortfall - 正常缺口") {
                let result = ExpectedIntakeCalculator.shortfall(expectedMl: 1000, drankMl: 600)
                try expectEqual(result, 400, "1000 - 600 = 400")
            },
            TestCase(name: "shortfall - 已超额应为 0") {
                let result = ExpectedIntakeCalculator.shortfall(expectedMl: 1000, drankMl: 1200)
                try expectEqual(result, 0, "超额时缺口为 0")
            },
            TestCase(name: "isGoalReached - 达标") {
                try expect(ExpectedIntakeCalculator.isGoalReached(drankMl: 2000, goalMl: 2000), "2000 >= 2000 应达标")
            },
            TestCase(name: "isGoalReached - 未达标") {
                try expect(!ExpectedIntakeCalculator.isGoalReached(drankMl: 1999, goalMl: 2000), "1999 < 2000 未达标")
            },
            TestCase(name: "achievement - 正常达成率") {
                let result = ExpectedIntakeCalculator.achievement(drankMl: 1000, goalMl: 2000)
                try expectEqual(result, 0.5, "1000/2000 = 0.5")
            },
            TestCase(name: "achievement - 超额") {
                let result = ExpectedIntakeCalculator.achievement(drankMl: 2500, goalMl: 2000)
                try expect(result > 1.0, "2500/2000 = 1.25 > 1.0")
            }
        ])
    }
}