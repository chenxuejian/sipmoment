import Foundation
import SipMomentKit

enum PolicyPipelineTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)

    private static func makeCheckpoint(taskID: TaskID = TaskIDs.water,
                                       minute: Int = 600,
                                       kind: Checkpoint.Kind = .regular) -> Checkpoint {
        let hhmm = MinuteOfDay(clamping: minute).hhmm
        return Checkpoint(
            id: "\(taskID)-\(day.iso)-\(hhmm)",
            taskID: taskID,
            localDate: day,
            at: cal.date(on: day, minuteOfDay: minute),
            kind: kind,
            sequence: 0
        )
    }

    private static func makeContext(nowMinute: Int = 600,
                                    drankMl: Int = 0,
                                    settings: AppSettings = .default,
                                    quiet: QuietContext? = nil) -> ReminderContext {
        let now = cal.date(on: day, minuteOfDay: nowMinute)
        let quietContext = quiet ?? QuietContext(
            now: now,
            schedule: .default,
            settings: settings,
            calendar: cal,
            drankMl: drankMl
        )
        return ReminderContext(
            now: now,
            schedule: .default,
            settings: settings,
            calendar: cal,
            drankMl: drankMl,
            quietContext: quietContext,
            strictEscalationsToday: 0,
            isSnoozeResume: false
        )
    }

    static var suite: TestSuite {
        TestSuite(name: "PolicyPipeline", cases: [
            TestCase(name: "空 stages 的 PolicyPipeline 返回 .proceed") {
                let pipeline = PolicyPipeline(stages: [])
                let decision = pipeline.evaluate(makeCheckpoint(), context: makeContext())
                try expectEqual(decision, .proceed)
            },
            TestCase(name: "QuietStage 暂停中 → .suppress(.manualPause)") {
                let now = cal.date(on: day, minuteOfDay: 600)
                let quiet = QuietContext(
                    now: now,
                    schedule: .default,
                    settings: .default,
                    calendar: cal,
                    pauseUntil: now.addingTimeInterval(3600)
                )
                let stage = QuietStage(rules: [ManualPauseRule()])
                let decision = stage.evaluate(makeCheckpoint(), context: makeContext(nowMinute: 600, quiet: quiet))
                try expectEqual(decision, .suppress(.manualPause))
            },
            TestCase(name: "QuietStage 无静默条件 → .proceed") {
                let stage = QuietStage(rules: [ManualPauseRule(), SleepLockRule(), LunchRule(), GoalReachedRule()])
                let decision = stage.evaluate(makeCheckpoint(minute: 600), context: makeContext(nowMinute: 600, drankMl: 0))
                try expectEqual(decision, .proceed)
            },
            TestCase(name: "GateStage 缺口小于阈值 → .suppress(.gateSuppressed)") {
                // 默认日程 10:30（630）：elapsed=120，expected=2000*120/480=500，阈值 max(150, ceil(160))=160
                let stage = GateStage()
                let decision = stage.evaluate(makeCheckpoint(minute: 630), context: makeContext(nowMinute: 630, drankMl: 400))
                try expectEqual(decision, .suppress(.gateSuppressed))
            },
            TestCase(name: "GateStage 缺口足够 → .proceed（含阈值边界）") {
                let stage = GateStage()
                let enough = stage.evaluate(makeCheckpoint(minute: 630), context: makeContext(nowMinute: 630, drankMl: 0))
                try expectEqual(enough, .proceed)
                // expected=500，drank=340 → shortfall=160 == threshold → 严格 ≥ 应通过
                let boundary = stage.evaluate(makeCheckpoint(minute: 630), context: makeContext(nowMinute: 630, drankMl: 340))
                try expectEqual(boundary, .proceed, "shortfall == threshold 应通过")
                // drank=341 → shortfall=159 < 160 → 拦截
                let below = stage.evaluate(makeCheckpoint(minute: 630), context: makeContext(nowMinute: 630, drankMl: 341))
                try expectEqual(below, .suppress(.gateSuppressed))
            },
            TestCase(name: "管道顺序：前一个 stage 命中后后续不再覆盖") {
                let now = cal.date(on: day, minuteOfDay: 630)
                let quiet = QuietContext(
                    now: now,
                    schedule: .default,
                    settings: .default,
                    calendar: cal,
                    pauseUntil: now.addingTimeInterval(3600)
                )
                let context = makeContext(nowMinute: 630, drankMl: 400, quiet: quiet) // 暂停且缺口不足
                let checkpoint = makeCheckpoint(minute: 630)

                let quietFirst = PolicyPipeline(stages: [QuietStage(rules: [ManualPauseRule()]), GateStage()])
                try expectEqual(quietFirst.evaluate(checkpoint, context: context), .suppress(.manualPause))

                let gateFirst = PolicyPipeline(stages: [GateStage(), QuietStage(rules: [ManualPauseRule()])])
                try expectEqual(gateFirst.evaluate(checkpoint, context: context), .suppress(.gateSuppressed))
            },
            TestCase(name: "GateStage(requiresGate: false) 恒返回 .proceed") {
                let stage = GateStage(requiresGate: false)
                let decision = stage.evaluate(makeCheckpoint(taskID: TaskIDs.eyeRest, minute: 630),
                                              context: makeContext(nowMinute: 630, drankMl: 2000))
                try expectEqual(decision, .proceed)
            },
            TestCase(name: "GateStage 不区分任务类型（eyeRest 同样按缺口门控）") {
                // 实现：GateStage 仅看 requiresGate 与 shortfall，不检查 checkpoint.taskID
                let stage = GateStage()
                let eyeCheckpoint = makeCheckpoint(taskID: TaskIDs.eyeRest, minute: 630)
                let context = makeContext(nowMinute: 630, drankMl: 400) // 缺口 100 < 160
                try expectEqual(stage.evaluate(eyeCheckpoint, context: context), .suppress(.gateSuppressed))
            },
            TestCase(name: "QuietStage 将 checkpointMinute 传入 quietContext（午休被 LunchRule 拦）") {
                // context.now 为 10:00 不在午休，但 checkpoint 位于 12:30（750）
                let quiet = QuietContext(
                    now: cal.date(on: day, minuteOfDay: 600),
                    schedule: .default,
                    settings: .default,
                    calendar: cal,
                    checkpointMinute: nil
                )
                let stage = QuietStage(rules: [LunchRule()])
                let decision = stage.evaluate(makeCheckpoint(minute: 750), context: makeContext(nowMinute: 600, quiet: quiet))
                try expectEqual(decision, .suppress(.lunch))
            },
            TestCase(name: "QuietStage 将 checkpoint taskID 传入 quietContext（达标静默仅饮水）") {
                // context.quietContext.taskID 为 eyeRest，但 checkpoint 为 water 且已达标 → 应静默
                let quiet = QuietContext(
                    now: cal.date(on: day, minuteOfDay: 600),
                    schedule: .default,
                    settings: .default,
                    calendar: cal,
                    drankMl: 2000,
                    taskID: TaskIDs.eyeRest
                )
                let stage = QuietStage(rules: [GoalReachedRule()])
                let waterDecision = stage.evaluate(makeCheckpoint(taskID: TaskIDs.water, minute: 600),
                                                   context: makeContext(nowMinute: 600, drankMl: 2000, quiet: quiet))
                try expectEqual(waterDecision, .suppress(.goalReached))

                let eyeDecision = stage.evaluate(makeCheckpoint(taskID: TaskIDs.eyeRest, minute: 600),
                                                 context: makeContext(nowMinute: 600, drankMl: 2000, quiet: quiet))
                try expectEqual(eyeDecision, .proceed)
            },
            TestCase(name: "自定义 ReminderPolicy stage 参与管道") {
                final class FixedStage: ReminderPolicy {
                    let decision: PolicyDecision
                    init(_ decision: PolicyDecision) { self.decision = decision }
                    func evaluate(_ checkpoint: Checkpoint, context: ReminderContext) -> PolicyDecision {
                        decision
                    }
                }
                let pipeline = PolicyPipeline(stages: [FixedStage(.proceed), FixedStage(.suppress(.idle)), FixedStage(.suppress(.lunch))])
                try expectEqual(pipeline.evaluate(makeCheckpoint(), context: makeContext()), .suppress(.idle))
            }
        ])
    }
}
