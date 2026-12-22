import Foundation
import SipMomentKit

enum SettingsValidatorTests {
    static var suite: TestSuite {
        TestSuite(name: "SettingsValidator", cases: [
            TestCase(name: "默认配置应无错误") {
                let errors = SettingsValidator.validate(.default)
                try expect(errors.isEmpty, "默认配置应通过校验，实际错误：\(errors)")
            },
            TestCase(name: "dailyGoalMl 超出范围应报错") {
                var s = AppSettings.default
                s.goal.dailyGoalMl = 100 // < 250
                let errors = SettingsValidator.validate(s)
                try expect(errors[.dailyGoalMl] != nil, "100ml 应报错")
                s.goal.dailyGoalMl = 20000 // > 10000
                let errors2 = SettingsValidator.validate(s)
                try expect(errors2[.dailyGoalMl] != nil, "20000ml 应报错")
            },
            TestCase(name: "cupCapacityMl 超出范围应报错") {
                var s = AppSettings.default
                s.goal.cupCapacityMl = 50 // < 100
                let errors = SettingsValidator.validate(s)
                try expect(errors[.cupCapacityMl] != nil, "50ml 应报错")
            },
            TestCase(name: "markMl 超出范围应报错") {
                var s = AppSettings.default
                s.goal.markMl = 30 // <= 50
                let errors = SettingsValidator.validate(s)
                try expect(errors[.markMl] != nil, "30ml 应报错")
                s.goal.markMl = 2000 // >= cupCapacityMl(1000)
                let errors2 = SettingsValidator.validate(s)
                try expect(errors2[.markMl] != nil, "2000ml >= 杯容量应报错")
            },
            TestCase(name: "snoozeMinutes 超出范围应报错") {
                var s = AppSettings.default
                s.reminder.snoozeMinutes = 3 // < 5
                let errors = SettingsValidator.validate(s)
                try expect(errors[.snoozeMinutes] != nil, "3 分钟应报错")
                s.reminder.snoozeMinutes = 200 // > 120
                let errors2 = SettingsValidator.validate(s)
                try expect(errors2[.snoozeMinutes] != nil, "200 分钟应报错")
            },
            TestCase(name: "snoozeLimit 超出范围应报错") {
                var s = AppSettings.default
                s.reminder.snoozeLimit = 6 // > 5
                let errors = SettingsValidator.validate(s)
                try expect(errors[.snoozeLimit] != nil, "6 应报错")
            },
            TestCase(name: "idleThresholdMinutes 超出范围应报错") {
                var s = AppSettings.default
                s.quiet.idleThresholdMinutes = 3 // < 5
                let errors = SettingsValidator.validate(s)
                try expect(errors[.idleThresholdMinutes] != nil, "3 分钟应报错")
            },
            TestCase(name: "strictDailyCap 超出范围应报错") {
                var s = AppSettings.default
                s.reminder.strictDailyCap = 0 // < 1
                let errors = SettingsValidator.validate(s)
                try expect(errors[.strictDailyCap] != nil, "0 应报错")
                s.reminder.strictDailyCap = 25 // > 20
                let errors2 = SettingsValidator.validate(s)
                try expect(errors2[.strictDailyCap] != nil, "25 应报错")
            },
            TestCase(name: "quickAddMl 为空应报错") {
                var s = AppSettings.default
                s.goal.quickAddMl = []
                let errors = SettingsValidator.validate(s)
                try expect(errors[.quickAdd] != nil, "空数组应报错")
            },
            TestCase(name: "quickAddMl 超出 1-2000 应报错") {
                var s = AppSettings.default
                s.goal.quickAddMl = [50, 3000] // 3000 > 2000
                let errors = SettingsValidator.validate(s)
                try expect(errors[.quickAdd] != nil, "3000 应报错")
            },
            TestCase(name: "多个错误同时报告") {
                var s = AppSettings.default
                s.goal.dailyGoalMl = 100
                s.reminder.snoozeMinutes = 3
                s.quiet.idleThresholdMinutes = 2
                let errors = SettingsValidator.validate(s)
                try expect(errors.count >= 3, "应报告至少 3 个错误")
            }
        ])
    }
}