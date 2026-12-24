import Foundation
import SipMomentKit

/// 外观主题（跟随系统 / 明亮 / 暗黑）与提肛运动提醒的领域层校验。
enum AppearanceModeTests {

    static var suite: TestSuite {
        TestSuite(name: "AppearanceMode", cases: [
            TestCase(name: "AppearanceMode 三模式齐全且显示名与图标名稳定") {
                try expectEqual(AppearanceMode.allCases.count, 3)
                try expectEqual(AppearanceMode.system.rawValue, "system")
                try expectEqual(AppearanceMode.light.rawValue, "light")
                try expectEqual(AppearanceMode.dark.rawValue, "dark")
                try expectEqual(AppearanceMode.system.displayName, "跟随系统")
                try expectEqual(AppearanceMode.light.displayName, "明亮")
                try expectEqual(AppearanceMode.dark.displayName, "暗黑")
                for mode in AppearanceMode.allCases {
                    try expect(!mode.symbolName.isEmpty)
                }
            },

            TestCase(name: "GeneralSettings 默认外观为跟随系统，可往返编解码") {
                let d = GeneralSettings()
                try expectEqual(d.appearanceMode, .system)
                var s = GeneralSettings()
                s.appearanceMode = .dark
                s.showDockIcon = true
                let data = try JSONEncoder().encode(s)
                let decoded = try JSONDecoder().decode(GeneralSettings.self, from: data)
                try expectEqual(decoded.appearanceMode, .dark)
                try expect(decoded.showDockIcon)
            },

            TestCase(name: "旧版 GeneralSettings JSON 缺少 appearanceMode 时回落跟随系统") {
                let json = """
                {"showDockIcon":true,"retentionDays":365,"onboardingCompleted":true}
                """
                let decoded = try JSONDecoder().decode(GeneralSettings.self, from: Data(json.utf8))
                try expectEqual(decoded.appearanceMode, .system)
                try expectEqual(decoded.retentionDays, 365)
                try expect(decoded.showDockIcon)
                try expect(decoded.onboardingCompleted)
            },

            TestCase(name: "提肛运动提醒：B 级引导、默认关闭、开启后生成检查点与得体文案") {
                let task = PelvicFloorTask()
                try expectEqual(task.id, TaskIDs.pelvicFloor)
                try expectEqual(task.displayName, "提肛运动")
                let cal = Calendar.sipMoment
                let day = LocalDate(year: 2026, month: 12, day: 24)
                let off = task.checkpoints(for: day, schedule: .default, settings: .default, calendar: cal)
                try expectEqual(off.count, 0, "默认关闭")
                let cfg = try expectNotNil(TaskReminderConfig.defaults()[TaskIDs.pelvicFloor])
                try expectEqual(cfg.tier, .guided)
                try expectEqual(cfg.intervalMinutes, 60)
                try expect(!cfg.enabled)
                try expect(!cfg.strongPopup)

                var settings = AppSettings.default
                var on = cfg
                on.enabled = true
                settings.reminder.taskConfigs[TaskIDs.pelvicFloor] = on
                let checkpoints = task.checkpoints(for: day, schedule: .default, settings: settings, calendar: cal)
                try expect(checkpoints.count > 0, "开启后应生成检查点")
                try expect(checkpoints.allSatisfy { $0.taskID == TaskIDs.pelvicFloor })
                let ctx = TaskContext(now: cal.date(on: day, minuteOfDay: 600),
                                      schedule: .default, settings: settings, calendar: cal,
                                      drankMl: 0, expectedMl: 0, shortfallMl: 0, isSnoozeResume: false)
                let copy = task.copy(for: checkpoints[0], context: ctx)
                try expectEqual(copy.title, "做一组提肛运动")
                try expect(copy.body.contains("收紧盆底肌"))
                let policy = task.policy(for: checkpoints[0], context: ctx)
                try expect(!policy.allowsEscalation)
                try expect(!policy.strongPopup)
                try expectNil(policy.fullScreenCopy)
            },
        ])
    }
}
