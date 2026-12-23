import Foundation
import SipMomentKit

enum IntakeEntryTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    private static func sampleDate() -> Date {
        cal.date(on: day, minuteOfDay: 600) // 10:00
    }

    static var suite: TestSuite {
        TestSuite(name: "IntakeEntry", cases: [
            TestCase(name: "isValidAmount 合法 1 / 2000，非法 0 / 2001 / -5") {
                try expect(IntakeEntry.isValidAmount(1), "1 应合法")
                try expect(IntakeEntry.isValidAmount(2000), "2000 应合法")
                try expect(IntakeEntry.isValidAmount(250), "250 应合法")
                try expect(!IntakeEntry.isValidAmount(0), "0 应非法")
                try expect(!IntakeEntry.isValidAmount(2001), "2001 应非法")
                try expect(!IntakeEntry.isValidAmount(-5), "-5 应非法")
            },
            TestCase(name: "make 生成字段完整正确") {
                let date = sampleDate()
                let entry = IntakeEntry.make(amountMl: 250, at: date, calendar: cal, source: .quickAdd)
                try expectEqual(entry.amountMl, 250)
                try expectEqual(entry.localDate, day, "localDate 应为当日")
                try expectEqual(entry.occurredAtUTC, date, "occurredAtUTC 应等于传入日期")
                try expectEqual(entry.createdAtUTC, date, "createdAtUTC 应等于传入日期")
                try expect(entry.source == .quickAdd, "source 应为 quickAdd")
                try expect(!entry.id.isEmpty, "id 应非空")
                try expectNil(entry.deletedAtUTC, "deletedAtUTC 默认应为 nil")
                try expect(entry.beverageType == .water, "beverageType 默认应为 water")
                try expectEqual(entry.hydrationFactor, 1.0, "hydrationFactor 默认应为 1.0")
                try expectNil(entry.externalID, "externalID 默认应为 nil")
            },
            TestCase(name: "make 的 source 原样保留") {
                let date = sampleDate()
                let entry = IntakeEntry.make(amountMl: 100, at: date, calendar: cal, source: .overlay)
                try expect(entry.source == .overlay, "source 应为 overlay")
            },
            TestCase(name: "isDeleted 默认 false，设置 deletedAtUTC 后 true") {
                let date = sampleDate()
                var entry = IntakeEntry.make(amountMl: 100, at: date, calendar: cal, source: .custom)
                try expect(!entry.isDeleted, "默认不应删除")
                entry.deletedAtUTC = date.addingTimeInterval(60)
                try expect(entry.isDeleted, "设置 deletedAtUTC 后应删除")
            },
            TestCase(name: "EntrySource.displayName 中文映射") {
                try expectEqual(EntrySource.quickAdd.displayName, "快捷记录")
                try expectEqual(EntrySource.custom.displayName, "自定义")
                try expectEqual(EntrySource.notificationAction.displayName, "通知动作")
                try expectEqual(EntrySource.overlay.displayName, "全屏确认")
                try expectEqual(EntrySource.importSource.displayName, "导入")
                try expectEqual(EntrySource.widget.displayName, "小组件")
                try expectEqual(EntrySource.allCases.count, 6)
            },
            TestCase(name: "BeverageType.displayName 中文映射") {
                try expectEqual(BeverageType.water.displayName, "水")
                try expectEqual(BeverageType.tea.displayName, "茶")
                try expectEqual(BeverageType.coffee.displayName, "咖啡")
                try expectEqual(BeverageType.sugary.displayName, "含糖饮料")
                try expectEqual(BeverageType.other.displayName, "其他")
                try expectEqual(BeverageType.allCases.count, 5)
            },
            TestCase(name: "EntrySource rawValue 与 import 特例") {
                try expectEqual(EntrySource.quickAdd.rawValue, "quickAdd")
                try expectEqual(EntrySource.importSource.rawValue, "import")
                try expectEqual(EntrySource(rawValue: "import"), .importSource)
            },
            TestCase(name: "Codable roundtrip 相等（含软删除与扩展字段）") {
                let date = sampleDate()
                var entry = IntakeEntry.make(amountMl: 500, at: date, calendar: cal, source: .notificationAction)
                entry.deletedAtUTC = date.addingTimeInterval(120)
                entry.beverageType = .tea
                entry.hydrationFactor = 0.8
                entry.externalID = "ext-001"
                let data = try JSONEncoder().encode(entry)
                let decoded = try JSONDecoder().decode(IntakeEntry.self, from: data)
                try expectEqual(decoded, entry)
                try expectEqual(decoded.localDate, day)
                try expect(decoded.isDeleted, "软删除状态应保留")
            }
        ])
    }
}
