import Foundation
import SipMomentKit

enum WorkScheduleTests {
    static var suite: TestSuite {
        TestSuite(name: "WorkSchedule", cases: [
            TestCase(name: "默认值正确") {
                let s = WorkSchedule.default
                try expectEqual(s.startMinute, 510, "08:30 = 510")
                try expectEqual(s.lunchStartMinute, 720, "12:00 = 720")
                try expectEqual(s.afternoonStartMinute, 810, "13:30 = 810")
                try expectEqual(s.endMinute, 1080, "18:00 = 1080")
                try expectEqual(s.intervalMinutes, 30, "默认间隔 30")
            },
            TestCase(name: "totalActiveMinutes 默认 480") {
                let s = WorkSchedule.default
                // 上午 510-720 = 210，下午 810-1080 = 270，合计 480
                try expectEqual(s.totalActiveMinutes, 480, "210 + 270 = 480")
            },
            TestCase(name: "validate 默认配置应有效") {
                let s = WorkSchedule.default
                try expect(s.validate().isValid, "默认配置应通过校验")
            },
            TestCase(name: "validate 时间非递增应报错") {
                var s = WorkSchedule.default
                s.lunchStartMinute = 400 // 早于 start
                let result = s.validate()
                try expect(!result.isValid, "应校验失败")
                try expect(result.errors[.start] != nil, "start 字段应有错误")
            },
            TestCase(name: "validate 间隔超出范围应报错") {
                var s = WorkSchedule.default
                s.intervalMinutes = 10 // 小于 15
                let result = s.validate()
                try expect(!result.isValid, "应校验失败")
                try expect(result.errors[.interval] != nil, "interval 字段应有错误")
            },
            TestCase(name: "validate 间隔边界 15 和 240 应有效") {
                var s1 = WorkSchedule.default
                s1.intervalMinutes = 15
                try expect(s1.validate().isValid, "15 应有效")
                var s2 = WorkSchedule.default
                s2.intervalMinutes = 240
                try expect(s2.validate().isValid, "240 应有效")
            },
            TestCase(name: "isLunch 午休区间判定") {
                let s = WorkSchedule.default
                try expect(s.isLunch(minute: 720), "12:00 应为午休")
                try expect(s.isLunch(minute: 809), "13:29 应为午休")
                try expect(!s.isLunch(minute: 719), "11:59 不应为午休")
                try expect(!s.isLunch(minute: 810), "13:30 不应为午休")
            },
            TestCase(name: "segments 两段正确") {
                let s = WorkSchedule.default
                let segs = s.segments
                try expectEqual(segs.count, 2, "应有 2 段")
                try expectEqual(segs[0].from, 510)
                try expectEqual(segs[0].to, 720)
                try expectEqual(segs[1].from, 810)
                try expectEqual(segs[1].to, 1080)
            },
            TestCase(name: "HHmm 格式化") {
                let s = WorkSchedule.default
                try expectEqual(s.startHHmm, "08:30")
                try expectEqual(s.lunchStartHHmm, "12:00")
                try expectEqual(s.afternoonStartHHmm, "13:30")
                try expectEqual(s.endHHmm, "18:00")
            }
        ])
    }
}