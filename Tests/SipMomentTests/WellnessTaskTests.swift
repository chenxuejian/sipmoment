import Foundation
import SipMomentKit

enum WellnessTaskTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    private static func makeContext(settings: AppSettings = .default,
                                    drankMl: Int = 0,
                                    expectedMl: Int = 500,
                                    shortfallMl: Int = 500,
                                    isSnoozeResume: Bool = false) -> TaskContext {
        TaskContext(
            now: cal.date(on: day, minuteOfDay: 630),
            schedule: .default,
            settings: settings,
            calendar: cal,
            drankMl: drankMl,
            expectedMl: expectedMl,
            shortfallMl: shortfallMl,
            isSnoozeResume: isSnoozeResume
        )
    }

    static var suite: TestSuite {
        TestSuite(name: "WellnessTask", cases: [
            TestCase(name: "WaterTask 基本信息") {
                let task = WaterTask()
                try expectEqual(task.id, TaskIDs.water)
                try expectEqual(task.displayName, "饮水")
            },
            TestCase(name: "WaterTask checkpoints 默认 30 分钟间隔且与 CheckpointGenerator 一致") {
                let task = WaterTask()
                let cps = task.checkpoints(for: day, schedule: .default, settings: .default, calendar: cal)
                let expected = CheckpointGenerator.checkpoints(
                    for: day, schedule: .default, interval: 30,
                    taskID: TaskIDs.water, calendar: cal)
                try expectEqual(cps.count, 17)
                try expectEqual(cps, expected)
                try expect(cps.allSatisfy { $0.taskID == TaskIDs.water }, "taskID 均应为 water")
            },
            TestCase(name: "WaterTask policy 基础字段与 A 级强弹窗参数") {
                let task = WaterTask()
                let cp = CheckpointGenerator.checkpoints(
                    for: day, schedule: .default, interval: 60,
                    taskID: TaskIDs.water, calendar: cal)[0]
                let policy = task.policy(for: cp, context: makeContext())
                try expect(policy.allowsEscalation, "饮水允许升级")
                try expectEqual(policy.mergePriority, 100)
                try expectEqual(policy.mergeWindowSeconds, 90)
                try expect(policy.requiresShortfallGate, "饮水需要缺口门控")
                try expectNil(policy.maxPerDay, "饮水不限次数")
                try expect(policy.strongPopup, "默认开启 A 级强弹窗")
                let copy = try expectNotNil(policy.fullScreenCopy, "强弹窗应带参数化文案")
                try expectEqual(copy.headline, "喝口水，休息 10 秒")
                try expect(copy.shouldLogWater, "喝水确认应记录水量")

                var disabled = AppSettings.default
                disabled.reminder.strongPopupsEnabled = false
                let offPolicy = task.policy(for: cp, context: makeContext(settings: disabled))
                try expectEqual(offPolicy, .water, "关闭强弹窗总开关后应退回基础策略")
                try expectNil(offPolicy.fullScreenCopy)
            },
            TestCase(name: "WaterTask copy 与 WaterCopy.make 一致") {
                let task = WaterTask()
                let cp = CheckpointGenerator.checkpoints(
                    for: day, schedule: .default, interval: 60,
                    taskID: TaskIDs.water, calendar: cal)[0] // opening
                let context = makeContext(drankMl: 120, expectedMl: 300, shortfallMl: 180, isSnoozeResume: false)
                let copy = task.copy(for: cp, context: context)
                let expected = WaterCopy.make(
                    kind: cp.kind,
                    expectedMl: 300,
                    drankMl: 120,
                    shortfallMl: 180,
                    goalMl: 2000,
                    isSnoozeResume: false
                )
                try expectEqual(copy, expected)

                let resumeContext = makeContext(drankMl: 120, expectedMl: 300, shortfallMl: 180, isSnoozeResume: true)
                let resumeCopy = task.copy(for: cp, context: resumeContext)
                let resumeExpected = WaterCopy.make(
                    kind: cp.kind,
                    expectedMl: 300,
                    drankMl: 120,
                    shortfallMl: 180,
                    goalMl: 2000,
                    isSnoozeResume: true
                )
                try expectEqual(resumeCopy, resumeExpected)
                try expect(resumeCopy.title.contains("刚才说的那杯"), "续杯文案应含「刚才说的那杯」")
            },
            TestCase(name: "WaterTask snapshot 字段与百分比取整") {
                let task = WaterTask()
                let snapshot = try expectNotNil(task.snapshot(context: makeContext(drankMl: 500)), "饮水应有快照")
                try expectEqual(snapshot.taskID, TaskIDs.water)
                try expectEqual(snapshot.headline, "已喝 500 / 2000 ml")
                try expectEqual(snapshot.detail, "25%")
                try expectEqual(snapshot.done, 500)
                try expectEqual(snapshot.total, 2000)

                var settings = AppSettings.default
                settings.goal.dailyGoalMl = 3000
                let up = try expectNotNil(task.snapshot(context: makeContext(settings: settings, drankMl: 2000)))
                try expectEqual(up.detail, "67%", "2000/3000 应四舍五入为 67%")
                try expectEqual(up.headline, "已喝 2000 / 3000 ml")
                try expectEqual(up.done, 2000)
                try expectEqual(up.total, 3000)

                let down = try expectNotNil(task.snapshot(context: makeContext(settings: settings, drankMl: 1000)))
                try expectEqual(down.detail, "33%", "1000/3000 应四舍五入为 33%")
            },
            TestCase(name: "EyeRestTask 默认开启；关闭后 checkpoints 为空") {
                let task = EyeRestTask()
                try expectEqual(task.id, TaskIDs.eyeRest)
                try expectEqual(task.displayName, "护眼")
                let defaults = task.checkpoints(for: day, schedule: .default, settings: .default, calendar: cal)
                let expected = CheckpointGenerator.checkpoints(
                    for: day, schedule: .default, interval: 20,
                    taskID: TaskIDs.eyeRest, calendar: cal)
                try expectEqual(defaults, expected, "v2 默认开启护眼提醒")
                var off = AppSettings.default
                off.reminder.eyeRestEnabled = false
                try expectEqual(task.checkpoints(for: day, schedule: .default, settings: off, calendar: cal).count, 0)
            },
            TestCase(name: "EyeRestTask 开启后使用 eyeRestIntervalMinutes 且 taskID 正确") {
                let task = EyeRestTask()
                var settings = AppSettings.default
                settings.reminder.eyeRestEnabled = true
                settings.reminder.eyeRestIntervalMinutes = 30
                let cps = task.checkpoints(for: day, schedule: .default, settings: settings, calendar: cal)
                let expected = CheckpointGenerator.checkpoints(
                    for: day, schedule: .default, interval: 30,
                    taskID: TaskIDs.eyeRest, calendar: cal)
                try expectEqual(cps, expected)
                try expectEqual(cps.count, 17)
                try expect(cps.allSatisfy { $0.taskID == TaskIDs.eyeRest }, "taskID 均应为 eyeRest")
            },
            TestCase(name: "EyeRestTask policy、copy 与 snapshot") {
                let task = EyeRestTask()
                let cp = CheckpointGenerator.checkpoints(
                    for: day, schedule: .default, interval: 20,
                    taskID: TaskIDs.eyeRest, calendar: cal)[0]
                let policy = task.policy(for: cp, context: makeContext())
                try expect(!policy.allowsEscalation, "护眼不参与旧严格模式升级")
                try expectEqual(policy.mergePriority, 40)
                try expectEqual(policy.mergeWindowSeconds, 90)
                try expect(!policy.requiresShortfallGate, "护眼不参与缺口门控")
                try expectNil(policy.maxPerDay)
                try expect(policy.strongPopup, "默认开启 A 级强弹窗")
                let fs = try expectNotNil(policy.fullScreenCopy, "护眼强弹窗应带参数化文案")
                try expect(!fs.shouldLogWater, "护眼确认不记录水量")
                try expectEqual(fs.confirmButtonTitle, "已完成，继续工作")

                var settings = AppSettings.default
                settings.reminder.eyeRestDurationSeconds = 30
                let copy = task.copy(for: cp, context: makeContext(settings: settings))
                try expectEqual(copy.title, "看看远处")
                try expect(copy.body.contains("30 秒"), "正文应含护眼时长 30 秒")
                try expectNil(copy.secondaryLine)

                try expectNil(task.snapshot(context: makeContext()), "护眼无快照")
            },
            TestCase(name: "StandUpTask 默认开启；关闭后 checkpoints 为空") {
                let task = StandUpTask()
                try expectEqual(task.id, TaskIDs.standUp)
                try expectEqual(task.displayName, "起身")
                let defaults = task.checkpoints(for: day, schedule: .default, settings: .default, calendar: cal)
                let expected = CheckpointGenerator.checkpoints(
                    for: day, schedule: .default, interval: 60,
                    taskID: TaskIDs.standUp, calendar: cal)
                try expectEqual(defaults, expected, "v2 默认开启起身提醒")
                var off = AppSettings.default
                off.reminder.standUpEnabled = false
                try expectEqual(task.checkpoints(for: day, schedule: .default, settings: off, calendar: cal).count, 0)
            },
            TestCase(name: "StandUpTask 开启后使用 standUpIntervalMinutes 且 taskID 正确") {
                let task = StandUpTask()
                var settings = AppSettings.default
                settings.reminder.standUpEnabled = true
                settings.reminder.standUpIntervalMinutes = 45
                let cps = task.checkpoints(for: day, schedule: .default, settings: settings, calendar: cal)
                let expected = CheckpointGenerator.checkpoints(
                    for: day, schedule: .default, interval: 45,
                    taskID: TaskIDs.standUp, calendar: cal)
                try expectEqual(cps, expected)
                try expect(cps.count > 0, "开启后应生成检查点")
                try expect(cps.allSatisfy { $0.taskID == TaskIDs.standUp }, "taskID 均应为 standUp")
            },
            TestCase(name: "StandUpTask policy、copy 与 snapshot") {
                let task = StandUpTask()
                let cp = CheckpointGenerator.checkpoints(
                    for: day, schedule: .default, interval: 60,
                    taskID: TaskIDs.standUp, calendar: cal)[0]
                let policy = task.policy(for: cp, context: makeContext())
                try expect(!policy.allowsEscalation, "起身不参与旧严格模式升级")
                try expectEqual(policy.mergePriority, 60)
                try expectEqual(policy.mergeWindowSeconds, 90)
                try expect(!policy.requiresShortfallGate, "起身不参与缺口门控")
                try expectNil(policy.maxPerDay)
                try expect(policy.strongPopup, "默认开启 A 级强弹窗")
                let fs = try expectNotNil(policy.fullScreenCopy, "起身强弹窗应带参数化文案")
                try expect(!fs.shouldLogWater, "起身确认不记录水量")
                try expectEqual(fs.confirmButtonTitle, "已完成，继续工作")

                let copy = task.copy(for: cp, context: makeContext())
                try expectEqual(copy.title, "起来走两步")
                try expect(copy.body.contains("60 秒"), "正文应含起身时长 60 秒")
                try expectNil(copy.secondaryLine)

                try expectNil(task.snapshot(context: makeContext()), "起身无快照")
            }
        ])
    }
}
