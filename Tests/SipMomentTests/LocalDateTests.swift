import Foundation
import SipMomentKit

enum LocalDateTests {
    static var suite: TestSuite {
        TestSuite(name: "LocalDate", cases: [
            TestCase(name: "ISO 解析正常") {
                let d = LocalDate(iso: "2024-03-15")
                try expectNotNil(d)
                try expectEqual(d!.year, 2024)
                try expectEqual(d!.month, 3)
                try expectEqual(d!.day, 15)
            },
            TestCase(name: "ISO 解析非法输入返回 nil") {
                try expectNil(LocalDate(iso: "2024-13-15"), "月份 13 非法")
                try expectNil(LocalDate(iso: "2024-03-32"), "日 32 非法")
                try expectNil(LocalDate(iso: "2024-3"), "格式不对")
                try expectNil(LocalDate(iso: ""), "空串")
            },
            TestCase(name: "iso 格式化") {
                let d = LocalDate(year: 2024, month: 3, day: 5)
                try expectEqual(d.iso, "2024-03-05", "应补零")
            },
            TestCase(name: "startOfDay 返回当日零点") {
                let cal = Calendar.sipMoment
                let d = LocalDate(year: 2024, month: 3, day: 15)
                let start = d.startOfDay(in: cal)
                let comps = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: start)
                try expectEqual(comps.year, 2024)
                try expectEqual(comps.month, 3)
                try expectEqual(comps.day, 15)
                try expectEqual(comps.hour, 0)
                try expectEqual(comps.minute, 0)
                try expectEqual(comps.second, 0)
            },
            TestCase(name: "adding days 正负天数") {
                let cal = Calendar.sipMoment
                let d = LocalDate(year: 2024, month: 3, day: 15)
                let next = d.adding(days: 1, in: cal)
                try expectEqual(next.iso, "2024-03-16")
                let prev = d.adding(days: -1, in: cal)
                try expectEqual(prev.iso, "2024-03-14")
                let crossMonth = d.adding(days: 20, in: cal)
                try expectEqual(crossMonth.iso, "2024-04-04")
            },
            TestCase(name: "nextDay / previousDay") {
                let cal = Calendar.sipMoment
                let d = LocalDate(year: 2024, month: 12, day: 31)
                let next = d.nextDay(in: cal)
                try expectEqual(next.iso, "2025-01-01", "跨年")
                let prev = LocalDate(year: 2025, month: 1, day: 1).previousDay(in: cal)
                try expectEqual(prev.iso, "2024-12-31")
            },
            TestCase(name: "Comparable 比较") {
                let a = LocalDate(year: 2024, month: 3, day: 15)
                let b = LocalDate(year: 2024, month: 3, day: 16)
                let c = LocalDate(year: 2025, month: 3, day: 15)
                try expect(a < b, "同月日小应更小")
                try expect(a < c, "同年月小应更小")
                try expect(!(b < a), "反向不成立")
            },
            TestCase(name: "minuteOfDay 计算") {
                let cal = Calendar.sipMoment
                let d = LocalDate(year: 2024, month: 3, day: 15)
                let date = cal.date(on: d, minuteOfDay: 600) // 10:00
                try expectEqual(cal.minuteOfDay(of: date), 600, "10:00 = 600 分钟")
            },
            TestCase(name: "weekday 计算") {
                let cal = Calendar.sipMoment
                // 2024-03-15 是周五；Foundation 口径 1=周日 … 7=周六，周五 = 6
                let d = LocalDate(year: 2024, month: 3, day: 15)
                try expectEqual(d.weekday(in: cal), 6, "2024-03-15 应为周五")
                // 周日 = 1（回归：UI 曾按 0=周日 解读导致星期显示早一天）
                let sunday = LocalDate(year: 2024, month: 3, day: 17)
                try expectEqual(sunday.weekday(in: cal), 1, "2024-03-17 应为周日")
            }
        ])
    }
}