import Foundation
import SipMomentKit

enum AppSettingsTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    static var suite: TestSuite {
        TestSuite(name: "AppSettings", cases: [
            TestCase(name: "默认目标与杯子设置") {
                let s = AppSettings.default
                try expectEqual(s.goal.dailyGoalMl, 2000)
                try expectEqual(s.goal.cupCapacityMl, 1000)
                try expectEqual(s.goal.markMl, 850)
                try expectEqual(s.goal.quickAddMl, [30, 50, 100])
            },
            TestCase(name: "默认提醒设置") {
                let r = AppSettings.default.reminder
                try expect(r.style == .gentle, "默认 style 应为 gentle")
                try expectEqual(r.snoozeMinutes, 15)
                try expectEqual(r.snoozeLimit, 2)
                try expect(r.mergeEnabled, "默认 mergeEnabled 应为 true")
                try expect(r.soundEnabled, "默认 soundEnabled 应为 true")
                try expectEqual(r.soundName, "Glass")
                try expect(!r.floatingCardEnabled, "默认 floatingCardEnabled 应为 false")
                try expect(!r.preNoticeEnabled, "默认 preNoticeEnabled 应为 false")
                try expectEqual(r.escalationDelaySeconds, 60)
                try expectEqual(r.strictDailyCap, 8)
                try expectNil(r.strictModeDegradedUntil, "默认无降级")
                try expect(r.eyeRestEnabled, "v2 默认 eyeRestEnabled 应为 true")
                try expectEqual(r.eyeRestIntervalMinutes, 20)
                try expectEqual(r.eyeRestDurationSeconds, 20)
                try expect(r.standUpEnabled, "v2 默认 standUpEnabled 应为 true")
                try expectEqual(r.standUpIntervalMinutes, 60)
                try expectEqual(r.standUpDurationSeconds, 60)
                try expectEqual(r.floatingCardSuppressHours, 24)
            },
            TestCase(name: "默认静默、通用、暂停与工作时段设置") {
                let s = AppSettings.default
                try expectEqual(s.quiet.idleThresholdMinutes, 15)
                try expectEqual(s.quiet.meetingWhitelist, QuietSettings.fallbackWhitelist)
                try expectEqual(s.quiet.meetingWhitelist.count, 5)
                try expect(!s.general.showDockIcon, "默认 showDockIcon 应为 false")
                try expect(!s.general.launchAtLogin, "默认 launchAtLogin 应为 false")
                try expect(!s.general.onboardingCompleted, "默认 onboardingCompleted 应为 false")
                try expectEqual(s.general.retentionDays, 0)
                try expectNil(s.pause.pauseUntil, "默认无暂停")
                try expectNil(s.pause.lastScope, "默认无上次暂停范围")
                try expectEqual(s.schedule, .default)
                try expectEqual(s.schedule.startMinute, 510)
                try expectEqual(s.schedule.lunchStartMinute, 720)
                try expectEqual(s.schedule.afternoonStartMinute, 810)
                try expectEqual(s.schedule.endMinute, 1080)
                try expectEqual(s.schedule.intervalMinutes, 30)
                try expectEqual(s.reminder.taskConfigs[TaskIDs.water]?.intervalMinutes, 30)
            },
            TestCase(name: "strictMode 计算属性 get/set") {
                var s = AppSettings.default
                try expect(!s.strictMode, "默认 strictMode 应为 false")
                s.strictMode = true
                try expect(s.strictMode, "set true 后应为 true")
                try expect(s.reminder.style == .strict, "应同步 reminder.style 为 strict")
                s.strictMode = false
                try expect(!s.strictMode, "set false 后应为 false")
                try expect(s.reminder.style == .gentle, "应同步 reminder.style 为 gentle")
                s.reminder.style = .strict
                try expect(s.strictMode, "直接改 style 后 strictMode 应为 true")
            },
            TestCase(name: "isPaused(at:) 未来 true / 过去 false / nil false") {
                let now = cal.date(on: day, minuteOfDay: 600)
                var s = AppSettings.default
                try expect(!s.isPaused(at: now), "pauseUntil 为 nil 应 false")
                s.pause.pauseUntil = now.addingTimeInterval(3600)
                try expect(s.isPaused(at: now), "未来应 true")
                s.pause.pauseUntil = now.addingTimeInterval(-1)
                try expect(!s.isPaused(at: now), "过去应 false")
                s.pause.pauseUntil = now
                try expect(!s.isPaused(at: now), "相等时刻应 false（严格大于）")
            },
            TestCase(name: "isStrictDegraded(at:) 未来 true / 过去 false / nil false") {
                let now = cal.date(on: day, minuteOfDay: 600)
                var s = AppSettings.default
                try expect(!s.isStrictDegraded(at: now), "nil 应 false")
                s.reminder.strictModeDegradedUntil = now.addingTimeInterval(600)
                try expect(s.isStrictDegraded(at: now), "未来应 true")
                s.reminder.strictModeDegradedUntil = now.addingTimeInterval(-600)
                try expect(!s.isStrictDegraded(at: now), "过去应 false")
            },
            TestCase(name: "PauseScope.oneHour.pauseUntil = now + 3600") {
                let now = cal.date(on: day, minuteOfDay: 600)
                let until = PauseScope.oneHour.pauseUntil(now: now, schedule: .default, calendar: cal)
                try expectEqual(until, now.addingTimeInterval(3600))
            },
            TestCase(name: "PauseScope.today 下班前 → 当日 endMinute") {
                let now = cal.date(on: day, minuteOfDay: 600) // 10:00
                let until = PauseScope.today.pauseUntil(now: now, schedule: .default, calendar: cal)
                let expected = cal.date(on: day, minuteOfDay: 1080) // 18:00
                try expectEqual(until, expected)
            },
            TestCase(name: "PauseScope.today 下班后 → 次日 00:00") {
                let now = cal.date(on: day, minuteOfDay: 1140) // 19:00
                let until = PauseScope.today.pauseUntil(now: now, schedule: .default, calendar: cal)
                let expected = day.nextDay(in: cal).startOfDay(in: cal)
                try expectEqual(until, expected)
                let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: until)
                try expectEqual(comps.year, 2024)
                try expectEqual(comps.month, 1)
                try expectEqual(comps.day, 16)
                try expectEqual(comps.hour, 0)
                try expectEqual(comps.minute, 0)
            },
            TestCase(name: "PauseScope.today 恰好下班时刻 → 次日 00:00") {
                let now = cal.date(on: day, minuteOfDay: 1080) // 18:00
                let until = PauseScope.today.pauseUntil(now: now, schedule: .default, calendar: cal)
                let expected = day.nextDay(in: cal).startOfDay(in: cal)
                try expectEqual(until, expected, "endOfWork > now 不成立，应顺延次日零点")
            },
            TestCase(name: "Codable roundtrip 相等") {
                var s = AppSettings.default
                s.schedule.intervalMinutes = 45
                s.goal.dailyGoalMl = 2500
                s.goal.quickAddMl = [100, 300]
                s.reminder.style = .strict
                s.reminder.strictModeDegradedUntil = cal.date(on: day, minuteOfDay: 700)
                s.reminder.eyeRestEnabled = true
                s.reminder.standUpEnabled = true
                s.quiet.idleThresholdMinutes = 20
                s.quiet.meetingWhitelist = ["com.example.meeting"]
                s.general.showDockIcon = true
                s.general.retentionDays = 365
                s.pause.pauseUntil = cal.date(on: day, minuteOfDay: 900)
                s.pause.lastScope = .today

                let data = try JSONEncoder().encode(s)
                let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
                try expectEqual(decoded, s)
                try expectEqual(decoded.pause.lastScope, .today)
            },
            TestCase(name: "AppSettings.default 通过 SettingsValidator.validate 无错误") {
                let errors = SettingsValidator.validate(.default)
                try expect(errors.isEmpty, "默认配置应无错误，实际：\(errors)")
            }
        ])
    }
}
