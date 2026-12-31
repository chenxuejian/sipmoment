import Foundation
import SipMomentKit

enum QuietPolicyTests {
    static var suite: TestSuite {
        TestSuite(name: "QuietPolicy", cases: [
            TestCase(name: "ManualPauseRule - 暂停中应静默") {
                let now = Date()
                var ctx = QuietContext(now: now, pauseUntil: now.addingTimeInterval(3600))
                let rule = ManualPauseRule()
                if case .suppress(let reason) = rule.evaluate(ctx) {
                    try expectEqual(reason, MissReason.manualPause)
                } else {
                    throw TestError.assertionFailed("应静默")
                }
            },
            TestCase(name: "ManualPauseRule - 未暂停应允许") {
                let ctx = QuietContext(now: Date())
                let rule = ManualPauseRule()
                try expect(rule.evaluate(ctx).isAllowed, "未暂停应允许")
            },
            TestCase(name: "SleepLockRule - 睡眠应静默") {
                var ctx = QuietContext(now: Date(), sleepState: .asleep)
                let rule = SleepLockRule()
                if case .suppress(let reason) = rule.evaluate(ctx) {
                    try expectEqual(reason, MissReason.sleep)
                } else {
                    throw TestError.assertionFailed("应静默")
                }
            },
            TestCase(name: "SleepLockRule - 锁屏应静默") {
                var ctx = QuietContext(now: Date(), sleepState: .locked)
                let rule = SleepLockRule()
                if case .suppress(let reason) = rule.evaluate(ctx) {
                    try expectEqual(reason, MissReason.lock)
                } else {
                    throw TestError.assertionFailed("应静默")
                }
            },
            TestCase(name: "MeetingWhitelistRule - 命中白名单应静默") {
                var ctx = QuietContext(now: Date(), frontmostBundleID: "us.zoom.xos")
                let rule = MeetingWhitelistRule()
                if case .suppress(let reason) = rule.evaluate(ctx) {
                    try expectEqual(reason, MissReason.meetingWhitelist)
                } else {
                    throw TestError.assertionFailed("应静默")
                }
            },
            TestCase(name: "MeetingWhitelistRule - 未命中应允许") {
                var ctx = QuietContext(now: Date(), frontmostBundleID: "com.example.app")
                let rule = MeetingWhitelistRule()
                try expect(rule.evaluate(ctx).isAllowed, "未命中应允许")
            },
            TestCase(name: "IdleRule - 超过阈值应静默") {
                var ctx = QuietContext(now: Date(), idleSeconds: 1000) // 默认阈值 15min=900s
                let rule = IdleRule()
                if case .suppress(let reason) = rule.evaluate(ctx) {
                    try expectEqual(reason, MissReason.idle)
                } else {
                    throw TestError.assertionFailed("应静默")
                }
            },
            TestCase(name: "LunchRule - 午休时间应静默") {
                let cal = Calendar.sipMoment
                let day = LocalDate(year: 2024, month: 1, day: 15)
                var ctx = QuietContext(now: cal.date(on: day, minuteOfDay: 750), calendar: cal, checkpointMinute: 750)
                let rule = LunchRule()
                if case .suppress(let reason) = rule.evaluate(ctx) {
                    try expectEqual(reason, MissReason.lunch)
                } else {
                    throw TestError.assertionFailed("应静默")
                }
            },
            TestCase(name: "GoalReachedRule - 达标应静默（仅饮水）") {
                var ctx = QuietContext(now: Date(), drankMl: 2000, taskID: TaskIDs.water)
                let rule = GoalReachedRule()
                if case .suppress(let reason) = rule.evaluate(ctx) {
                    try expectEqual(reason, MissReason.goalReached)
                } else {
                    throw TestError.assertionFailed("应静默")
                }
            },
            TestCase(name: "GoalReachedRule - 非饮水任务不静默") {
                var ctx = QuietContext(now: Date(), drankMl: 2000, taskID: TaskIDs.eyeRest)
                let rule = GoalReachedRule()
                try expect(rule.evaluate(ctx).isAllowed, "护眼任务不应因达标静默")
            },
            TestCase(name: "QuietPolicy 优先级排序 - 手动暂停最高") {
                let now = Date()
                var ctx = QuietContext(now: now, pauseUntil: now.addingTimeInterval(3600), sleepState: .asleep)
                let policy = QuietPolicy(rules: [SleepLockRule(), ManualPauseRule()])
                // 手动暂停 priority=1 最高，应先命中
                let reason = policy.firstSuppress(ctx)
                try expectEqual(reason, MissReason.manualPause, "应先命中手动暂停")
            },
            TestCase(name: "QuietPolicy 全链通过返回 allow") {
                // 固定非午休时刻（10:00），避免测试在真实时钟处于午休时段时误命中 LunchRule
                let cal = Calendar.sipMoment
                let day = LocalDate(year: 2024, month: 1, day: 15)
                let now = cal.date(on: day, minuteOfDay: 600)
                let ctx = QuietContext(now: now, calendar: cal, checkpointMinute: 600)
                let policy = QuietPolicy(rules: [ManualPauseRule(), SleepLockRule(), LunchRule()])
                try expect(policy.evaluate(ctx).isAllowed, "无静默条件应允许")
            }
        ])
    }
}