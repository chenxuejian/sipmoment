import Foundation
import SipMomentKit

enum CheckpointGeneratorTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    private static func generate(schedule: WorkSchedule = .default,
                                 interval: Int = 60,
                                 taskID: TaskID = TaskIDs.water) -> [Checkpoint] {
        CheckpointGenerator.checkpoints(
            for: day, schedule: schedule, interval: interval,
            taskID: taskID, calendar: cal)
    }

    private static func minutes(of checkpoints: [Checkpoint]) -> [Int] {
        checkpoints.map { cal.minuteOfDay(of: $0.at) }
    }

    static var suite: TestSuite {
        TestSuite(name: "CheckpointGenerator", cases: [
            TestCase(name: "默认配置生成恰好 10 个检查点且时间依次正确") {
                let cps = generate()
                try expectEqual(cps.count, 10, "默认配置应生成 10 个检查点")
                let expected = [510, 570, 630, 690, 810, 870, 930, 990, 1050, 1080]
                try expectEqual(minutes(of: cps), expected,
                                "时间应依次为 08:30,09:30,10:30,11:30,13:30,14:30,15:30,16:30,17:30,18:00")
            },
            TestCase(name: "kind 分类正确（opening/segmentStart/closing/regular）") {
                let cps = generate()
                try expectEqual(cps.count, 10)
                try expect(cps[0].kind == .opening, "第一个应为 opening")
                try expectEqual(minutes(of: [cps[0]])[0], 510, "opening 应为 08:30")
                try expect(cps[4].kind == .segmentStart, "13:30 应为 segmentStart")
                try expectEqual(minutes(of: [cps[4]])[0], 810, "segmentStart 应为 13:30")
                try expect(cps[9].kind == .closing, "最后一个应为 closing")
                try expectEqual(minutes(of: [cps[9]])[0], 1080, "closing 应为 18:00")
                for index in [1, 2, 3, 5, 6, 7, 8] {
                    try expect(cps[index].kind == .regular, "索引 \(index) 应为 regular")
                }
            },
            TestCase(name: "午休期间不生成检查点") {
                let cps = generate()
                for cp in cps {
                    let minute = cal.minuteOfDay(of: cp.at)
                    try expect(!(minute >= 720 && minute < 810),
                               "午休区间 [12:00, 13:30) 内不应有检查点，实际 \(minute)")
                }
                try expect(!minutes(of: cps).contains(720), "12:00 不应生成检查点")
                try expect(!minutes(of: cps).contains(750), "12:30 不应生成检查点")
            },
            TestCase(name: "sequence 从 0 递增连续") {
                let cps = generate()
                for (index, cp) in cps.enumerated() {
                    try expectEqual(cp.sequence, index, "sequence 应为 \(index)")
                }
            },
            TestCase(name: "结果按时间升序排列") {
                let cps = generate()
                for i in 1..<cps.count {
                    try expect(cps[i - 1].at <= cps[i].at, "索引 \(i) 时间应不早于前一项")
                }
            },
            TestCase(name: "id 格式为 taskID-日期-HH:mm") {
                let cps = generate()
                try expectEqual(cps[0].id, "water-2024-01-15-08:30", "首个 id 格式")
                try expectEqual(cps[4].id, "water-2024-01-15-13:30", "13:30 id 格式")
                try expectEqual(cps[9].id, "water-2024-01-15-18:00", "18:00 id 格式")
                let ids = cps.map { $0.id }
                try expectEqual(Set(ids).count, ids.count, "所有 id 应唯一")
            },
            TestCase(name: "interval=30 时每 30 分钟生成检查点") {
                let cps = generate(interval: 30)
                try expectEqual(cps.count, 17, "interval=30 应生成 17 个检查点")
                let expected = [510, 540, 570, 600, 630, 660, 690,
                                810, 840, 870, 900, 930, 960, 990, 1020, 1050, 1080]
                try expectEqual(minutes(of: cps), expected, "每 30 分钟一个")
                // 午休开始前最后一个是 11:30，午休后第一个是 13:30
                try expect(!minutes(of: cps).contains(720), "12:00 不生成")
                try expect(!minutes(of: cps).contains(780), "13:00 不生成")
            },
            TestCase(name: "interval=120 时上午只有 08:30 与 10:30") {
                let cps = generate(interval: 120)
                try expectEqual(cps.count, 6, "interval=120 应生成 6 个检查点")
                let expected = [510, 630, 810, 930, 1050, 1080]
                try expectEqual(minutes(of: cps), expected,
                                "08:30,10:30,13:30,15:30,17:30,18:00")
                let morning = cps.filter { cal.minuteOfDay(of: $0.at) < 720 }
                try expectEqual(minutes(of: morning), [510, 630], "上午只有 08:30 与 10:30")
            },
            TestCase(name: "interval=200 大于段长时仍生成结构点且终止") {
                let cps = generate(interval: 200)
                try expectEqual(cps.count, 5, "应生成 5 个检查点")
                let expected = [510, 710, 810, 1010, 1080]
                try expectEqual(minutes(of: cps), expected,
                                "08:30,11:50,13:30,16:50,18:00")
                try expect(cps[0].kind == .opening, "含 opening")
                try expect(cps[2].kind == .segmentStart, "含 segmentStart")
                try expect(cps[4].kind == .closing, "含 closing")
            },
            TestCase(name: "非法时段（start >= lunchStart 或 afternoonStart >= end）返回空数组") {
                var s1 = WorkSchedule.default
                s1.startMinute = 720 // start == lunchStart
                try expectEqual(generate(schedule: s1).count, 0, "start == lunchStart 应返回空")

                var s2 = WorkSchedule.default
                s2.startMinute = 800 // start > lunchStart
                try expectEqual(generate(schedule: s2).count, 0, "start > lunchStart 应返回空")

                var s3 = WorkSchedule.default
                s3.afternoonStartMinute = 1080 // afternoonStart == end
                try expectEqual(generate(schedule: s3).count, 0, "afternoonStart == end 应返回空")

                var s4 = WorkSchedule.default
                s4.afternoonStartMinute = 1100 // afternoonStart > end
                try expectEqual(generate(schedule: s4).count, 0, "afternoonStart > end 应返回空")

                var s5 = WorkSchedule.default
                s5.lunchStartMinute = 900
                s5.afternoonStartMinute = 810 // lunchStart > afternoonStart
                try expectEqual(generate(schedule: s5).count, 0, "lunchStart > afternoonStart 应返回空")
            },
            TestCase(name: "不同 taskID 生成不同 id 前缀") {
                let water = generate(taskID: TaskIDs.water)
                let eye = generate(taskID: TaskIDs.eyeRest)
                try expectEqual(eye.count, water.count, "数量应一致")
                try expectEqual(eye[0].id, "eyeRest-2024-01-15-08:30", "eyeRest id 前缀")
                try expect(eye.allSatisfy { $0.taskID == TaskIDs.eyeRest }, "taskID 均应为 eyeRest")
                try expect(eye[0].id != water[0].id, "不同 taskID 的 id 应不同")
            },
            TestCase(name: "localDate 字段等于传入的 day") {
                let cps = generate()
                try expect(cps.allSatisfy { $0.localDate == day }, "所有检查点 localDate 应等于 day")
            },
            TestCase(name: "interval 为 0 或负数时钳制为 1 且终止") {
                let zero = generate(interval: 0)
                let negative = generate(interval: -10)
                // 上午 511...719 共 209 个，下午 811...1079 共 269 个，加 3 个结构点 = 481
                try expectEqual(zero.count, 481, "interval=0 应按 1 分钟步进并终止")
                try expectEqual(negative.count, 481, "interval=-10 应钳制为 1")
                let expected = Array(511...719) + Array(811...1079)
                let regularMinutes = minutes(of: zero).filter {
                    $0 != 510 && $0 != 810 && $0 != 1080
                }
                try expectEqual(regularMinutes, expected, "regular 应为每分钟一个")
                try expectEqual(zero.first?.id, "water-2024-01-15-08:30")
                try expectEqual(zero.last?.id, "water-2024-01-15-18:00")
            },
            TestCase(name: "lunchStart == afternoonStart（无午休）仍正常生成") {
                var s = WorkSchedule.default
                s.lunchStartMinute = 720
                s.afternoonStartMinute = 720 // 无午休
                let cps = generate(schedule: s)
                try expectEqual(cps.count, 11, "无午休时应生成 11 个检查点")
                let expected = [510, 570, 630, 690, 720, 780, 840, 900, 960, 1020, 1080]
                try expectEqual(minutes(of: cps), expected,
                                "08:30,09:30,10:30,11:30,12:00,13:00,14:00,15:00,16:00,17:00,18:00")
                try expect(cps[4].kind == .segmentStart, "12:00 应为 segmentStart")
                try expectEqual(cps[4].sequence, 4, "sequence 仍连续")
            }
        ])
    }
}
