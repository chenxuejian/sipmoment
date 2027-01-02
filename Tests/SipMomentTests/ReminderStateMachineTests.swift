import Foundation
import SipMomentKit

enum ReminderStateMachineTests {
    private static let cal = Calendar.sipMoment
    private static let day = LocalDate(year: 2024, month: 1, day: 15)
    private static let cps: [Checkpoint] = CheckpointGenerator.checkpoints(
        for: day, schedule: .default, interval: 60,
        taskID: TaskIDs.water, calendar: cal)
    private static let cp0830 = cps[0]
    private static let cp0930 = cps[1]
    private static let cp1030 = cps[2]
    private static let cp1130 = cps[3]

    // MARK: - 辅助构造

    private static func cp(id: String = "water-2024-01-15-12:30",
                           minute: Int,
                           taskID: TaskID = TaskIDs.water) -> Checkpoint {
        Checkpoint(id: id, taskID: taskID, localDate: day,
                   at: cal.date(on: day, minuteOfDay: minute),
                   kind: .regular, sequence: 99)
    }

    private static func defaultQuietRules() -> [any QuietRule] {
        [ManualPauseRule(), SleepLockRule(), MeetingWhitelistRule(),
         IdleRule(), LunchRule(), GoalReachedRule()]
    }

    private static func makeCtx(now: Date? = nil,
                                settings: AppSettings = AppSettings(),
                                schedule: WorkSchedule = .default,
                                calendar: Calendar = Calendar.sipMoment,
                                drankMl: Int = 0,
                                quietContext: QuietContext? = nil,
                                quietRules: [any QuietRule]? = nil,
                                checkpoints: [Checkpoint]? = nil,
                                policies: [TaskID: CheckpointPolicy] = [:],
                                strictEscalationsToday: Int = 0,
                                consecutiveLongPressSkips: Int = 0,
                                interruptionReason: MissReason? = nil,
                                copyProvider: ((Checkpoint, TaskContext) -> NotificationCopy)? = nil) -> ReduceContext {
        let t = now ?? cp1030.at
        let quiet = quietContext ?? QuietContext(
            now: t,
            schedule: schedule,
            settings: settings,
            calendar: calendar,
            drankMl: drankMl,
            pauseUntil: settings.pause.pauseUntil,
            sleepState: .awake,
            frontmostBundleID: nil,
            idleSeconds: 0,
            checkpointMinute: nil,
            taskID: TaskIDs.water)
        return ReduceContext(
            now: t,
            schedule: schedule,
            settings: settings,
            calendar: calendar,
            drankMl: drankMl,
            quietContext: quiet,
            quietRules: quietRules ?? defaultQuietRules(),
            checkpoints: checkpoints ?? cps,
            policies: policies,
            strictEscalationsToday: strictEscalationsToday,
            consecutiveLongPressSkips: consecutiveLongPressSkips,
            interruptionReason: interruptionReason,
            copyProvider: copyProvider)
    }

    private static func notifiedState(_ id: String,
                                      deliveryID: String = "d1",
                                      at: Date? = nil,
                                      count: Int = 0) -> ReminderState {
        .notified(deliveryID: deliveryID, notifiedAt: at ?? cp1030.at, snoozeCount: count)
    }

    private static func escalatedState(_ id: String,
                                       windowID: String = "w1",
                                       at: Date? = nil) -> ReminderState {
        let t = at ?? cp1030.at
        return .escalated(windowID: windowID, shownAt: t,
                          unlockableAt: t.addingTimeInterval(10))
    }

    // MARK: - Effect 查询辅助

    private static func presented(_ effects: [Effect]) -> [Delivery] {
        effects.compactMap {
            if case .present(let d) = $0 { return d }
            return nil
        }
    }

    private static func fullScreens(_ effects: [Effect]) -> [FullScreenRequest] {
        effects.compactMap {
            if case .presentFullScreen(let r) = $0 { return r }
            return nil
        }
    }

    private static func dismissedIDs(_ effects: [Effect]) -> [String] {
        effects.compactMap {
            if case .dismiss(let id) = $0 { return id }
            return nil
        }
    }

    private static func dismissedWindows(_ effects: [Effect]) -> [String] {
        effects.compactMap {
            if case .dismissFullScreen(let id) = $0 { return id }
            return nil
        }
    }

    private static func wakeups(_ effects: [Effect]) -> [(at: Date, key: String)] {
        effects.compactMap {
            if case .scheduleWakeup(let at, let key) = $0 { return (at, key) }
            return nil
        }
    }

    private static func cancelledKeys(_ effects: [Effect]) -> [String] {
        effects.compactMap {
            if case .cancelWakeup(let key) = $0 { return key }
            return nil
        }
    }

    private static func persists(_ effects: [Effect]) -> [EventRecord] {
        effects.compactMap {
            if case .persist(let record) = $0 { return record }
            return nil
        }
    }

    // MARK: - 套件

    static var suite: TestSuite {
        TestSuite(name: "ReminderStateMachine", cases: [

            // 1
            TestCase(name: "checkpointReached：planned → notified，产生投递与响应窗口唤醒") {
                let cp = cp1030
                let ctx = makeCtx(now: cp.at)
                let result = ReminderStateMachine.reduce(
                    states: [cp.id: .planned],
                    event: .checkpointReached(cp),
                    ctx: ctx)

                let state = try expectNotNil(result.states[cp.id], "应有该检查点状态")
                guard case .notified(let deliveryID, let notifiedAt, let count) = state else {
                    throw TestError.assertionFailed("应迁移为 notified，实际 \(state)")
                }
                try expectEqual(notifiedAt, cp.at, "notifiedAt 应为 now")
                try expectEqual(count, 0, "首次通知 snoozeCount 应为 0")

                let deliveries = presented(result.effects)
                try expectEqual(deliveries.count, 1, "应产生 1 次投递")
                let delivery = deliveries[0]
                try expectEqual(delivery.id, deliveryID, "delivery.id 应与状态一致")
                try expectEqual(delivery.kind, .systemNotification)
                try expectEqual(delivery.taskID, TaskIDs.water)
                try expectEqual(delivery.checkpointID, cp.id)
                try expectEqual(delivery.actions, [.log250, .snooze, .skip],
                                "饮水通知应含喝 250 / 稍后 / 跳过")
                try expectEqual(delivery.createdAt, cp.at)
                try expectEqual(delivery.expectedMl, 500, "10:30 应喝约 500 ml")
                try expectEqual(delivery.shortfallMl, 500)

                let wakes = wakeups(result.effects)
                try expectEqual(wakes.count, 1, "应只排一个响应窗口唤醒（默认温和模式不排升级）")
                try expectEqual(wakes[0].key, WakeupKey.window(cp.id))
                try expectEqual(wakes[0].at, cp.at.addingTimeInterval(600),
                                "响应窗口应为 10 分钟")
                try expect(result.effects.contains(.refreshProgress), "应刷新进度")
            },

            // 2
            TestCase(name: "checkpointReached：已 notified 再收到不重复投递（幂等）") {
                let cp = cp1030
                let states: [String: ReminderState] = [
                    cp.id: notifiedState(cp.id, deliveryID: "dlv-existing", count: 1)
                ]
                let ctx = makeCtx(now: cp.at)
                let result = ReminderStateMachine.reduce(
                    states: states,
                    event: .checkpointReached(cp),
                    ctx: ctx)
                try expectEqual(result.states, states, "状态应保持不变")
                try expect(result.effects.isEmpty, "不应产生任何副作用")
            },

            // 3
            TestCase(name: "checkpointReached：手动暂停静默链 → missed(.manualPause)，不投递") {
                let cp = cp1030
                var settings = AppSettings()
                settings.pause.pauseUntil = cp.at.addingTimeInterval(3600)
                let ctx = makeCtx(now: cp.at, settings: settings)
                let result = ReminderStateMachine.reduce(
                    states: [cp.id: .planned],
                    event: .checkpointReached(cp),
                    ctx: ctx)
                try expectEqual(result.states[cp.id], .missed(reason: .manualPause))
                try expect(presented(result.effects).isEmpty, "暂停中不应投递")
                try expectEqual(persists(result.effects).first?.reason,
                                MissReason.manualPause.rawValue)
            },

            // 4
            TestCase(name: "checkpointReached：午休区间检查点 → missed(.lunch)") {
                let lunchCP = cp(id: "water-2024-01-15-12:30", minute: 750)
                let ctx = makeCtx(now: lunchCP.at, checkpoints: cps + [lunchCP])
                let result = ReminderStateMachine.reduce(
                    states: [:],
                    event: .checkpointReached(lunchCP),
                    ctx: ctx)
                try expectEqual(result.states[lunchCP.id], .missed(reason: .lunch))
                try expect(presented(result.effects).isEmpty, "午休不应投递")
                try expectEqual(persists(result.effects).first?.reason,
                                MissReason.lunch.rawValue)
            },

            // 5
            TestCase(name: "checkpointReached：进度门控 shortfall < 阈值 → missed(.gateSuppressed)") {
                let cp = cp1030
                // 10:30 expected = 500；喝 400 → shortfall = 100 < 160
                let ctx = makeCtx(now: cp.at, drankMl: 400)
                let result = ReminderStateMachine.reduce(
                    states: [cp.id: .planned],
                    event: .checkpointReached(cp),
                    ctx: ctx)
                try expectEqual(result.states[cp.id], .missed(reason: .gateSuppressed))
                try expect(presented(result.effects).isEmpty, "门控拦截不应投递")
                let record = try expectNotNil(persists(result.effects).first)
                try expectEqual(record.reason, MissReason.gateSuppressed.rawValue)
                try expectEqual(record.expectedMl, 500)
                try expectEqual(record.shortfallMl, 100)
            },

            // 6
            TestCase(name: "checkpointReached：过期不补发（>120s）→ missed，120s 边界仍投递") {
                let cp = cp1030

                // 晚 121 秒 → 过期
                let lateCtx = makeCtx(now: cp.at.addingTimeInterval(121))
                let late = ReminderStateMachine.reduce(
                    states: [cp.id: .planned],
                    event: .checkpointReached(cp),
                    ctx: lateCtx)
                try expectEqual(late.states[cp.id], .missed(reason: .clockJumped))
                try expect(presented(late.effects).isEmpty, "过期不应补发投递")
                try expectEqual(persists(late.effects).first?.reason,
                                MissReason.clockJumped.rawValue)

                // 有 interruptionReason 时使用它作为原因
                let interruptedCtx = makeCtx(now: cp.at.addingTimeInterval(121),
                                             interruptionReason: .idle)
                let interrupted = ReminderStateMachine.reduce(
                    states: [cp.id: .planned],
                    event: .checkpointReached(cp),
                    ctx: interruptedCtx)
                try expectEqual(interrupted.states[cp.id], .missed(reason: .idle))

                // 恰好 120 秒不算过期
                let boundaryCtx = makeCtx(now: cp.at.addingTimeInterval(120))
                let boundary = ReminderStateMachine.reduce(
                    states: [cp.id: .planned],
                    event: .checkpointReached(cp),
                    ctx: boundaryCtx)
                if case .notified = boundary.states[cp.id] {
                    // ok
                } else {
                    throw TestError.assertionFailed("120 秒边界应仍可投递")
                }
                try expectEqual(presented(boundary.effects).count, 1)
            },

            // 7
            TestCase(name: "snooze：notified → snoozed 并排 snooze 唤醒；次数用尽 → missed(.snoozeLimit)") {
                let cp = cp1030
                let now = cp.at.addingTimeInterval(30) // 10:30:30
                let ctx = makeCtx(now: now)
                let states: [String: ReminderState] = [
                    cp.id: notifiedState(cp.id, deliveryID: "d1", count: 0)
                ]
                let result = ReminderStateMachine.reduce(
                    states: states,
                    event: .snooze(checkpointID: cp.id, minutes: 10),
                    ctx: ctx)
                let until = now.addingTimeInterval(600)
                try expectEqual(result.states[cp.id],
                                .snoozed(until: until, count: 1, originCheckpointID: cp.id))
                try expectEqual(dismissedIDs(result.effects), ["d1"])
                let cancelled = cancelledKeys(result.effects)
                try expect(cancelled.contains(WakeupKey.window(cp.id)), "应取消响应窗口唤醒")
                try expect(cancelled.contains(WakeupKey.escalate(cp.id)), "应取消升级唤醒")
                let wakes = wakeups(result.effects)
                try expectEqual(wakes.count, 1)
                try expectEqual(wakes[0].key, WakeupKey.snooze(cp.id))
                try expectEqual(wakes[0].at, until)
                try expect(result.effects.contains(.refreshProgress), "应刷新进度")

                // 已达 snoozeLimit（默认 2）→ missed(.snoozeLimit)
                let exhaustedStates: [String: ReminderState] = [
                    cp.id: notifiedState(cp.id, deliveryID: "d2", count: 2)
                ]
                let exhausted = ReminderStateMachine.reduce(
                    states: exhaustedStates,
                    event: .snooze(checkpointID: cp.id, minutes: 10),
                    ctx: ctx)
                try expectEqual(exhausted.states[cp.id], .missed(reason: .snoozeLimit))
                try expectEqual(dismissedIDs(exhausted.effects), ["d2"])
                try expect(wakeups(exhausted.effects).isEmpty, "次数用尽不应再排 snooze 唤醒")
                try expect(cancelledKeys(exhausted.effects).contains(WakeupKey.window(cp.id)))
                try expect(cancelledKeys(exhausted.effects).contains(WakeupKey.escalate(cp.id)))
            },

            // 8
            TestCase(name: "userLogged：notified/escalated/snoozed → completed 并关闭对应 UI") {
                let cp = cp1030
                let now = cp.at

                // notified
                let ctx = makeCtx(now: now)
                let fromNotified = ReminderStateMachine.reduce(
                    states: [cp.id: notifiedState(cp.id, deliveryID: "d1", count: 1)],
                    event: .userLogged(entryID: "e1", amountMl: 250, checkpointID: cp.id),
                    ctx: ctx)
                try expectEqual(fromNotified.states[cp.id],
                                .completed(entryID: "e1", amountMl: 250))
                try expectEqual(dismissedIDs(fromNotified.effects), ["d1"])
                try expect(cancelledKeys(fromNotified.effects).contains(WakeupKey.window(cp.id)))
                try expect(cancelledKeys(fromNotified.effects).contains(WakeupKey.escalate(cp.id)))
                try expect(dismissedWindows(fromNotified.effects).isEmpty)
                try expectEqual(persists(fromNotified.effects).first?.reason, "e1")

                // escalated
                let fromEscalated = ReminderStateMachine.reduce(
                    states: [cp.id: escalatedState(cp.id, windowID: "w1")],
                    event: .userLogged(entryID: "e2", amountMl: 300, checkpointID: cp.id),
                    ctx: ctx)
                try expectEqual(fromEscalated.states[cp.id],
                                .completed(entryID: "e2", amountMl: 300))
                try expectEqual(dismissedWindows(fromEscalated.effects), ["w1"])
                try expect(cancelledKeys(fromEscalated.effects).contains(WakeupKey.window(cp.id)))
                try expect(dismissedIDs(fromEscalated.effects).isEmpty)

                // snoozed
                let snoozed = ReminderState.snoozed(until: now.addingTimeInterval(600),
                                                    count: 1, originCheckpointID: cp.id)
                let fromSnoozed = ReminderStateMachine.reduce(
                    states: [cp.id: snoozed],
                    event: .userLogged(entryID: "e3", amountMl: 200, checkpointID: cp.id),
                    ctx: ctx)
                try expectEqual(fromSnoozed.states[cp.id],
                                .completed(entryID: "e3", amountMl: 200))
                try expect(cancelledKeys(fromSnoozed.effects).contains(WakeupKey.snooze(cp.id)))
                try expect(dismissedIDs(fromSnoozed.effects).isEmpty)
                try expect(dismissedWindows(fromSnoozed.effects).isEmpty)

                // checkpointID = nil 时同时收口所有 notified / escalated
                let multiStates: [String: ReminderState] = [
                    cp.id: notifiedState(cp.id, deliveryID: "d1"),
                    cp1130.id: escalatedState(cp1130.id, windowID: "w2")
                ]
                let multi = ReminderStateMachine.reduce(
                    states: multiStates,
                    event: .userLogged(entryID: "e4", amountMl: 250, checkpointID: nil),
                    ctx: ctx)
                try expectEqual(multi.states[cp.id], .completed(entryID: "e4", amountMl: 250))
                try expectEqual(multi.states[cp1130.id], .completed(entryID: "e4", amountMl: 250))
                try expectEqual(dismissedIDs(multi.effects), ["d1"])
                try expectEqual(dismissedWindows(multi.effects), ["w2"])
            },

            // 9
            TestCase(name: "skip：notified → skipped(.userAction)；escalated → longPressExit 且连续 2 次降级") {
                let cp = cp1030
                let now = cp.at
                let ctx = makeCtx(now: now)

                let fromNotified = ReminderStateMachine.reduce(
                    states: [cp.id: notifiedState(cp.id, deliveryID: "d1")],
                    event: .skip(checkpointID: cp.id),
                    ctx: ctx)
                try expectEqual(fromNotified.states[cp.id], .skipped(reason: .userAction))
                try expectEqual(dismissedIDs(fromNotified.effects), ["d1"])
                try expect(cancelledKeys(fromNotified.effects).contains(WakeupKey.window(cp.id)))
                try expect(cancelledKeys(fromNotified.effects).contains(WakeupKey.escalate(cp.id)))
                try expect(!fromNotified.effects.contains(.noteLongPressSkip), "普通跳过不记长按")
                try expect(!fromNotified.effects.contains(.setStrictDegraded(until: day.nextDay(in: cal).startOfDay(in: cal))))

                // 首次长按退出（连续计数 0 → 1）不降级
                let firstEscalated = ReminderStateMachine.reduce(
                    states: [cp.id: escalatedState(cp.id, windowID: "w1")],
                    event: .skip(checkpointID: cp.id),
                    ctx: ctx)
                try expectEqual(firstEscalated.states[cp.id], .skipped(reason: .longPressExit))
                try expectEqual(dismissedWindows(firstEscalated.effects), ["w1"])
                try expect(cancelledKeys(firstEscalated.effects).contains(WakeupKey.window(cp.id)))
                try expect(firstEscalated.effects.contains(.noteLongPressSkip), "应记长按跳过")
                let firstDegrades = firstEscalated.effects.compactMap { effect -> Date? in
                    if case .setStrictDegraded(let until) = effect { return until }
                    return nil
                }
                try expect(firstDegrades.isEmpty, "连续 1 次不应降级")

                // 连续第 2 次（已有 1 次）→ 降级到次日零点
                let degradeCtx = makeCtx(now: now, consecutiveLongPressSkips: 1)
                let secondEscalated = ReminderStateMachine.reduce(
                    states: [cp.id: escalatedState(cp.id, windowID: "w1")],
                    event: .skip(checkpointID: cp.id),
                    ctx: degradeCtx)
                try expectEqual(secondEscalated.states[cp.id], .skipped(reason: .longPressExit))
                try expect(secondEscalated.effects.contains(.noteLongPressSkip))
                let degradeUntil = secondEscalated.effects.compactMap { effect -> Date? in
                    if case .setStrictDegraded(let until) = effect { return until }
                    return nil
                }
                try expectEqual(degradeUntil.first, day.nextDay(in: cal).startOfDay(in: cal),
                                "降级应持续到次日零点")
            },

            // 10
            TestCase(name: "escalationDelayElapsed：strict + notified → escalated + 全屏请求") {
                let cp = cp1030
                let now = cp.at
                var settings = AppSettings()
                settings.strictMode = true
                let ctx = makeCtx(now: now, settings: settings)
                let states: [String: ReminderState] = [
                    cp.id: notifiedState(cp.id, deliveryID: "d1", count: 0)
                ]
                let result = ReminderStateMachine.reduce(
                    states: states,
                    event: .escalationDelayElapsed(checkpointID: cp.id),
                    ctx: ctx)

                let expectedWindowID = "win-\(cp.id)-\(Int(now.timeIntervalSince1970))"
                let expectedUnlockable = now.addingTimeInterval(ReminderConstants.strictUnlockDelaySeconds)
                try expectEqual(result.states[cp.id],
                                .escalated(windowID: expectedWindowID,
                                           shownAt: now,
                                           unlockableAt: expectedUnlockable))

                let requests = fullScreens(result.effects)
                try expectEqual(requests.count, 1, "应产生 1 个全屏请求")
                let req = requests[0]
                try expectEqual(req.windowID, expectedWindowID)
                try expectEqual(req.checkpointID, cp.id)
                try expectEqual(req.taskID, TaskIDs.water)
                try expectEqual(req.countdownSeconds, 10)
                try expectEqual(req.unlockableAt, expectedUnlockable)
                try expectEqual(req.confirmAmountMl, 30)
                try expectEqual(req.quickAddMlOptions, [30, 50, 100])
                try expectEqual(req.snoozeMinutes, 10)
                try expect(result.effects.contains(.noteStrictEscalation(taskID: TaskIDs.water)), "应记录严格模式升级")
                try expect(cancelledKeys(result.effects).contains(WakeupKey.window(cp.id)),
                           "应取消原响应窗口唤醒")
                let wakes = wakeups(result.effects)
                try expectEqual(wakes.count, 1)
                try expectEqual(wakes[0].key, WakeupKey.window(cp.id))
                try expectEqual(wakes[0].at, expectedUnlockable.addingTimeInterval(600),
                                "全屏响应窗口为解锁后 10 分钟")
                try expect(result.effects.contains(.refreshProgress), "应刷新进度")
            },

            // 11
            TestCase(name: "escalationDelayElapsed：严格模式关闭/已降级/日上限/策略不允许时不升级") {
                let cp = cp1030
                let now = cp.at
                let states: [String: ReminderState] = [
                    cp.id: notifiedState(cp.id, deliveryID: "d1", count: 0)
                ]

                // 严格模式关闭
                let gentleCtx = makeCtx(now: now)
                let gentle = ReminderStateMachine.reduce(
                    states: states,
                    event: .escalationDelayElapsed(checkpointID: cp.id),
                    ctx: gentleCtx)
                try expectEqual(gentle.states[cp.id], states[cp.id])
                try expect(gentle.effects.isEmpty, "非严格模式不应产生任何副作用")

                // 已降级
                var degradedSettings = AppSettings()
                degradedSettings.strictMode = true
                degradedSettings.reminder.strictModeDegradedUntil = now.addingTimeInterval(3600)
                let degradedCtx = makeCtx(now: now, settings: degradedSettings)
                let degraded = ReminderStateMachine.reduce(
                    states: states,
                    event: .escalationDelayElapsed(checkpointID: cp.id),
                    ctx: degradedCtx)
                try expectEqual(degraded.states[cp.id], states[cp.id])
                try expect(degraded.effects.isEmpty, "已降级期间不应升级")

                // 日上限
                var strictSettings = AppSettings()
                strictSettings.strictMode = true
                let capCtx = makeCtx(now: now,
                                     settings: strictSettings,
                                     strictEscalationsToday: strictSettings.reminder.strictDailyCap)
                let capped = ReminderStateMachine.reduce(
                    states: states,
                    event: .escalationDelayElapsed(checkpointID: cp.id),
                    ctx: capCtx)
                try expectEqual(capped.states[cp.id], states[cp.id], "达上限应保持 notified")
                try expect(fullScreens(capped.effects).isEmpty, "达上限不应弹全屏")
                let capRecords = persists(capped.effects)
                try expectEqual(capRecords.count, 1)
                try expectEqual(capRecords[0].kind, "strictDailyCap")
                try expectEqual(capRecords[0].reason, MissReason.strictDailyCap.rawValue)
                try expectEqual(capRecords[0].stateBefore, "notified")
                try expectEqual(capRecords[0].stateAfter, "notified")

                // 任务策略不允许升级
                let policyCtx = makeCtx(now: now,
                                        settings: strictSettings,
                                        policies: [TaskIDs.water: .eyeRest])
                let disallowed = ReminderStateMachine.reduce(
                    states: states,
                    event: .escalationDelayElapsed(checkpointID: cp.id),
                    ctx: policyCtx)
                try expectEqual(disallowed.states[cp.id], states[cp.id])
                try expect(disallowed.effects.isEmpty, "策略不允许时不应升级")
            },

            // 11b
            TestCase(name: "presentationMode=digest：升级时全部待处理提醒集中为一组（忽略合并窗口）") {
                let now = cp1030.at
                // 两个不同任务的已通知检查点：间隔远超 mergeWindowMinutes（90 分钟窗口内
                // 08:30 与 10:30 相差 120 分钟，单独模式下不会合并）
                let waterCP = cp0830
                let eyeCP = cp(id: "eye-2024-01-15-10:30", minute: 630, taskID: TaskIDs.eyeRest)
                let allCPs = cps + [eyeCP]
                var settings = AppSettings()
                settings.strictMode = true
                settings.reminder.presentationMode = .digest
                let eyePolicy = CheckpointPolicy.eyeRest
                var strongEye = eyePolicy
                strongEye.strongPopup = true
                let ctx = makeCtx(now: now, settings: settings, checkpoints: allCPs,
                                  policies: [TaskIDs.water: .water, TaskIDs.eyeRest: strongEye])
                let states: [String: ReminderState] = [
                    waterCP.id: notifiedState(waterCP.id, deliveryID: "dw"),
                    eyeCP.id: notifiedState(eyeCP.id, deliveryID: "de"),
                ]
                let result = ReminderStateMachine.reduce(
                    states: states,
                    event: .escalationDelayElapsed(checkpointID: waterCP.id),
                    ctx: ctx)

                let requests = fullScreens(result.effects)
                try expectEqual(requests.count, 1, "汇总模式应只弹一次全屏")
                let mergedIDs = Set(requests.first?.mergedItems.map(\.checkpointID) ?? [])
                try expect(mergedIDs.contains(waterCP.id) && mergedIDs.contains(eyeCP.id),
                           "两个不同任务、间隔超窗的提醒应集中到同一弹窗：\(mergedIDs)")
                // 组内全部置为 escalated
                try expect(result.states[waterCP.id]?.kindLabel == "escalated")
                try expect(result.states[eyeCP.id]?.kindLabel == "escalated")
            },

            TestCase(name: "presentationMode=individual：合并关闭时只升级触发项（不集中展示）") {
                let now = cp1030.at
                let waterCP = cp0830
                let eyeCP = cp(id: "eye-2024-01-15-10:30", minute: 630, taskID: TaskIDs.eyeRest)
                let allCPs = cps + [eyeCP]
                var settings = AppSettings()
                settings.strictMode = true
                settings.reminder.presentationMode = .individual
                settings.reminder.mergeEnabled = false
                var strongEye = CheckpointPolicy.eyeRest
                strongEye.strongPopup = true
                let ctx = makeCtx(now: now, settings: settings, checkpoints: allCPs,
                                  policies: [TaskIDs.water: .water, TaskIDs.eyeRest: strongEye])
                let states: [String: ReminderState] = [
                    waterCP.id: notifiedState(waterCP.id, deliveryID: "dw"),
                    eyeCP.id: notifiedState(eyeCP.id, deliveryID: "de"),
                ]
                let result = ReminderStateMachine.reduce(
                    states: states,
                    event: .escalationDelayElapsed(checkpointID: waterCP.id),
                    ctx: ctx)
                let requests = fullScreens(result.effects)
                try expectEqual(requests.count, 1)
                let mergedIDs = Set(requests.first?.mergedItems.map(\.checkpointID) ?? [])
                try expect(mergedIDs.isEmpty,
                           "单独提醒 + 合并关闭：只升级触发项，不集中展示其他提醒：\(mergedIDs)")
                try expectEqual(result.states[eyeCP.id]?.kindLabel, "notified",
                                "未触发项应保持 notified")
            },

            // 12
            TestCase(name: "escalationDelayElapsed：升级前静默链命中 → missed(.manualPause) + dismiss") {
                let cp = cp1030
                let now = cp.at
                var settings = AppSettings()
                settings.strictMode = true
                settings.pause.pauseUntil = now.addingTimeInterval(3600)
                let ctx = makeCtx(now: now, settings: settings)
                let states: [String: ReminderState] = [
                    cp.id: notifiedState(cp.id, deliveryID: "d1", count: 0)
                ]
                let result = ReminderStateMachine.reduce(
                    states: states,
                    event: .escalationDelayElapsed(checkpointID: cp.id),
                    ctx: ctx)
                try expectEqual(result.states[cp.id], .missed(reason: .manualPause))
                try expectEqual(dismissedIDs(result.effects), ["d1"])
                try expect(cancelledKeys(result.effects).contains(WakeupKey.window(cp.id)))
                try expect(fullScreens(result.effects).isEmpty, "静默命中不应弹全屏")
                try expectEqual(persists(result.effects).first?.reason,
                                MissReason.manualPause.rawValue)
            },

            // 13
            TestCase(name: "responseWindowElapsed：notified/escalated → missed(.responseWindow)") {
                let cp = cp1030
                let ctx = makeCtx(now: cp.at)

                let fromNotified = ReminderStateMachine.reduce(
                    states: [cp.id: notifiedState(cp.id, deliveryID: "d1", count: 2)],
                    event: .responseWindowElapsed(checkpointID: cp.id),
                    ctx: ctx)
                try expectEqual(fromNotified.states[cp.id], .missed(reason: .responseWindow))
                try expectEqual(dismissedIDs(fromNotified.effects), ["d1"])
                try expect(cancelledKeys(fromNotified.effects).contains(WakeupKey.escalate(cp.id)))
                try expectEqual(persists(fromNotified.effects).first?.snoozeCount, 2)

                // 响应窗口 = 解锁时刻 + 10 分钟；now = 10:30 时 unlockableAt = 10:30:10，
                // 窗口尚未到期 → 保持 escalated（重启后正在展示的全屏不被误杀）
                let fromEscalated = ReminderStateMachine.reduce(
                    states: [cp.id: escalatedState(cp.id, windowID: "w1")],
                    event: .responseWindowElapsed(checkpointID: cp.id),
                    ctx: ctx)
                try expectEqual(fromEscalated.states[cp.id],
                                escalatedState(cp.id, windowID: "w1"),
                                "响应窗口未到期不应判 missed")
                try expect(fromEscalated.effects.isEmpty)

                // 窗口到期后（now = 解锁 + 10 分钟）→ 正常 missed(.responseWindow)
                let lateEscCtx = makeCtx(now: cp.at.addingTimeInterval(10 + 600))
                let lateEscalated = ReminderStateMachine.reduce(
                    states: [cp.id: escalatedState(cp.id, windowID: "w1")],
                    event: .responseWindowElapsed(checkpointID: cp.id),
                    ctx: lateEscCtx)
                try expectEqual(lateEscalated.states[cp.id], .missed(reason: .responseWindow))
                try expectEqual(dismissedWindows(lateEscalated.effects), ["w1"])
                let record = try expectNotNil(persists(lateEscalated.effects).first)
                try expectEqual(record.stateBefore, "escalated")
                try expectEqual(record.reason, MissReason.responseWindow.rawValue)

                // planned 无变化
                let fromPlanned = ReminderStateMachine.reduce(
                    states: [cp.id: .planned],
                    event: .responseWindowElapsed(checkpointID: cp.id),
                    ctx: ctx)
                try expectEqual(fromPlanned.states[cp.id], .planned)
                try expect(fromPlanned.effects.isEmpty)
            },

            // 14
            TestCase(name: "sleep / lock / idleBegan：只终结已到期非终态 → missed(对应原因)，未来项与终态不变") {
                // cps（默认时段 + 60 分钟间隔）：
                // 0=08:30 1=09:30 2=10:30 3=11:30 4=13:30 5=14:30 6=15:30 7=16:30 8=17:30 9=18:00
                // now = 10:30 → 0/1/2 已到期，3 之后仍在未来
                let ids = (0..<8).map { cps[$0].id }
                let states: [String: ReminderState] = [
                    ids[0]: .planned,                                          // 08:30 已到期
                    ids[1]: notifiedState(ids[1], deliveryID: "d1"),            // 09:30 已到期
                    ids[2]: escalatedState(ids[2], windowID: "w1"),             // 10:30 恰好到期
                    ids[3]: .planned,                                          // 11:30 未来 → 保持
                    ids[4]: .snoozed(until: cp1030.at.addingTimeInterval(600),  // 13:30 未来稍后 → 保持
                                     count: 1, originCheckpointID: ids[4]),
                    ids[5]: .completed(entryID: "e1", amountMl: 250),
                    ids[6]: .skipped(reason: .userAction),
                    ids[7]: .missed(reason: .lunch)
                ]
                let cases: [(ReminderEvent, MissReason)] = [
                    (.sleep, .sleep),
                    (.lock, .lock),
                    (.idleBegan, .idle)
                ]
                for (event, reason) in cases {
                    let ctx = makeCtx(now: cp1030.at)
                    let result = ReminderStateMachine.reduce(states: states, event: event, ctx: ctx)
                    // 已到期 → missed(对应原因)
                    for i in 0..<3 {
                        try expectEqual(result.states[ids[i]], .missed(reason: reason),
                                        "已到期项 \(i) 应记为 \(reason)")
                    }
                    // 未来项保持原状态（本次线上事故的核心断言）
                    try expectEqual(result.states[ids[3]], .planned,
                                    "未来的 planned 必须保持 planned")
                    try expectEqual(result.states[ids[4]],
                                    .snoozed(until: cp1030.at.addingTimeInterval(600),
                                             count: 1, originCheckpointID: ids[4]),
                                    "未来的 snoozed 必须保持 snoozed")
                    // 终态不变
                    try expectEqual(result.states[ids[5]], .completed(entryID: "e1", amountMl: 250))
                    try expectEqual(result.states[ids[6]], .skipped(reason: .userAction))
                    try expectEqual(result.states[ids[7]], .missed(reason: .lunch))

                    try expectEqual(dismissedIDs(result.effects), ["d1"])
                    try expectEqual(dismissedWindows(result.effects), ["w1"])
                    let cancelled = cancelledKeys(result.effects)
                    try expect(cancelled.contains(WakeupKey.window(ids[1])))
                    try expect(cancelled.contains(WakeupKey.escalate(ids[1])))
                    try expect(cancelled.contains(WakeupKey.window(ids[2])),
                               "escalated 应取消响应窗口唤醒")
                    try expect(!cancelled.contains(WakeupKey.snooze(ids[4])),
                               "未来 snoozed 的唤醒不应被取消")
                    let records = persists(result.effects)
                    try expectEqual(records.count, 3, "3 个已到期非终态应各持久化一条")
                    try expect(records.allSatisfy { $0.reason == reason.rawValue },
                               "持久化原因应为 \(reason.rawValue)")
                    try expect(result.effects.contains(.refreshProgress))
                }
            },

            // 14b（回归）a) idleBegan / lock / sleep 不得清空当天剩余的未来检查点
            TestCase(name: "回归：idleBegan / lock / sleep 后当天剩余的未来 planned 检查点仍保留") {
                // 全天 10 个检查点都是 planned（等价于 ReminderEngine.load 的初始状态）
                var states: [String: ReminderState] = [:]
                for cp in cps { states[cp.id] = .planned }
                let now = cp1030.at // 10:30
                let cases: [(ReminderEvent, MissReason)] = [
                    (.idleBegan, .idle),
                    (.lock, .lock),
                    (.sleep, .sleep)
                ]
                for (event, reason) in cases {
                    let ctx = makeCtx(now: now)
                    let result = ReminderStateMachine.reduce(states: states, event: event, ctx: ctx)
                    // 08:30 / 09:30 / 10:30 已到期 → missed
                    for i in 0..<3 {
                        try expectEqual(result.states[cps[i].id], .missed(reason: reason),
                                        "已到期 \(cps[i].id) 应记为 \(reason)")
                    }
                    // 11:30 起的 7 个检查点仍在未来 → 必须保持 planned
                    for i in 3..<cps.count {
                        try expectEqual(result.states[cps[i].id], .planned,
                                        "未来 \(cps[i].id) 在 \(event.debugName) 后必须保持 planned")
                    }
                    try expectEqual(persists(result.effects).count, 3,
                                    "只应持久化 3 个已到期项")
                    try expect(result.effects.contains(.refreshProgress))
                }

                // 阈值边界：now 早于第一个检查点时，一个都不应被终结
                let earlyCtx = makeCtx(now: cal.date(on: day, minuteOfDay: 480)) // 08:00
                let untouched = ReminderStateMachine.reduce(
                    states: states, event: .idleBegan, ctx: earlyCtx)
                try expectEqual(untouched.states, states, "尚未到期时不应终结任何检查点")
                try expect(untouched.effects.isEmpty, "尚未到期时不应产生任何副作用")
            },

            // 14c（回归）b) 未来的 snoozed 在 idleBegan 后保持 snoozed
            TestCase(name: "回归：idleBegan 后未来 snoozed 保持 snoozed，已到期 snoozed → missed(.idle)") {
                let now = cp1030.at // 10:30
                // 09:30 的 snoozed 到 09:40 已过期；11:30 的 snoozed 到 11:40 仍在未来
                let dueUntil = cal.date(on: day, minuteOfDay: 580)      // 09:40
                let futureUntil = cal.date(on: day, minuteOfDay: 700)   // 11:40
                let states: [String: ReminderState] = [
                    cp0930.id: .snoozed(until: dueUntil, count: 1, originCheckpointID: cp0930.id),
                    cp1130.id: .snoozed(until: futureUntil, count: 2, originCheckpointID: cp1130.id)
                ]
                let ctx = makeCtx(now: now)
                let result = ReminderStateMachine.reduce(
                    states: states, event: .idleBegan, ctx: ctx)

                try expectEqual(result.states[cp0930.id], .missed(reason: .idle),
                                "已到期的 snoozed 应记为 missed(.idle)")
                try expectEqual(result.states[cp1130.id],
                                .snoozed(until: futureUntil, count: 2, originCheckpointID: cp1130.id),
                                "未来的 snoozed 必须保持 snoozed")
                let cancelled = cancelledKeys(result.effects)
                try expect(cancelled.contains(WakeupKey.snooze(cp0930.id)),
                           "已到期 snoozed 应取消 snooze 唤醒")
                try expect(!cancelled.contains(WakeupKey.snooze(cp1130.id)),
                           "未来 snoozed 的唤醒不应被取消")
                let records = persists(result.effects)
                try expectEqual(records.count, 1, "只应持久化已到期的那一个")
                try expectEqual(records[0].checkpointID, cp0930.id)
                try expectEqual(records[0].snoozeCount, 1, "应带上 snoozeCount")
                try expect(result.effects.contains(.refreshProgress))
            },

            // 14d（回归）c) 跨天 dayRollover 重建后立即 idleBegan，不会把新一天全天清空
            TestCase(name: "回归：跨天 dayRollover 重建后立即 idleBegan，新一天检查点不被清空") {
                let newDay = day.nextDay(in: cal)
                let newCps = CheckpointGenerator.checkpoints(
                    for: newDay, schedule: .default, interval: 60,
                    taskID: TaskIDs.water, calendar: cal)
                try expectEqual(newCps.count, cps.count, "跨天后检查点数量应一致")

                // ① 00:00 的 dayRollover：昨日非终态记为 missed(.dayRollover)，states 清空
                let yesterdayStates: [String: ReminderState] = [
                    cps[0].id: .planned,
                    cps[1].id: notifiedState(cps[1].id, deliveryID: "d1")
                ]
                let rollover = ReminderStateMachine.reduce(
                    states: yesterdayStates,
                    event: .dayRollover(newDay),
                    ctx: makeCtx(now: cal.date(on: newDay, minuteOfDay: 0), checkpoints: cps))
                try expect(rollover.states.isEmpty, "跨零点后 states 应清空")

                // ② 引擎按 newDay 重建：全部检查点初始化为 planned
                var rebuilt: [String: ReminderState] = [:]
                for cp in newCps { rebuilt[cp.id] = .planned }

                // ③ 新一天 08:00 立刻空闲：一个都不应被终结
                let earlyCtx = makeCtx(now: cal.date(on: newDay, minuteOfDay: 480),
                                       checkpoints: newCps)
                let idleEarly = ReminderStateMachine.reduce(
                    states: rebuilt, event: .idleBegan, ctx: earlyCtx)
                try expectEqual(idleEarly.states, rebuilt, "新一天尚未到期时不应终结任何检查点")
                try expect(idleEarly.effects.isEmpty, "不应产生任何副作用")

                // ④ 新一天 10:30 空闲：只终结 08:30 / 09:30 / 10:30，其余 7 个保持 planned
                let midCtx = makeCtx(now: cal.date(on: newDay, minuteOfDay: 630),
                                     checkpoints: newCps)
                let idleMid = ReminderStateMachine.reduce(
                    states: rebuilt, event: .idleBegan, ctx: midCtx)
                for i in 0..<3 {
                    try expectEqual(idleMid.states[newCps[i].id], .missed(reason: .idle))
                }
                for i in 3..<newCps.count {
                    try expectEqual(idleMid.states[newCps[i].id], .planned,
                                    "新一天未来 \(newCps[i].id) 必须保持 planned")
                }
                try expectEqual(persists(idleMid.effects).count, 3)
                // 事件记录的 localDate 应归属新一天
                try expect(persists(idleMid.effects).allSatisfy { $0.localDate == newDay },
                           "记录应归属新一天")
            },

            // 15
            TestCase(name: "wake / unlock / idleEnded：只清理已过期 planned，未来项保持 planned，不补发") {
                let now = cal.date(on: day, minuteOfDay: 645) // 10:45
                let states: [String: ReminderState] = [
                    cp0830.id: .planned,
                    cp0930.id: .planned,
                    cp1030.id: .planned,
                    cp1130.id: .planned
                ]

                // wake：无 interruptionReason → .sleep
                let wakeCtx = makeCtx(now: now)
                let wake = ReminderStateMachine.reduce(states: states, event: .wake(at: now), ctx: wakeCtx)
                try expectEqual(wake.states[cp0830.id], .missed(reason: .sleep))
                try expectEqual(wake.states[cp0930.id], .missed(reason: .sleep))
                try expectEqual(wake.states[cp1030.id], .missed(reason: .sleep))
                try expectEqual(wake.states[cp1130.id], .planned, "未来检查点应保持 planned")
                try expect(presented(wake.effects).isEmpty, "唤醒不补发投递")
                try expectEqual(persists(wake.effects).count, 3)

                // wake：有 interruptionReason → 使用它
                let interruptedCtx = makeCtx(now: now, interruptionReason: .idle)
                let wakeIdle = ReminderStateMachine.reduce(states: states, event: .wake(at: now), ctx: interruptedCtx)
                try expectEqual(wakeIdle.states[cp1030.id], .missed(reason: .idle))

                // unlock：默认 .lock
                let unlock = ReminderStateMachine.reduce(states: states, event: .unlock, ctx: wakeCtx)
                try expectEqual(unlock.states[cp1030.id], .missed(reason: .lock))
                try expectEqual(unlock.states[cp1130.id], .planned)
                try expect(presented(unlock.effects).isEmpty)

                // idleEnded：.idle
                let idleEnded = ReminderStateMachine.reduce(states: states, event: .idleEnded, ctx: wakeCtx)
                try expectEqual(idleEnded.states[cp1030.id], .missed(reason: .idle))
                try expectEqual(idleEnded.states[cp1130.id], .planned)
                try expect(presented(idleEnded.effects).isEmpty)
            },

            // 16
            TestCase(name: "pauseBegan：notified/escalated/snoozed → missed(.manualPause)；pauseEnded 不补发") {
                let ids = (0..<5).map { cps[$0].id }
                let now = cp1030.at
                let states: [String: ReminderState] = [
                    ids[0]: .planned,
                    ids[1]: notifiedState(ids[1], deliveryID: "d1"),
                    ids[2]: escalatedState(ids[2], windowID: "w1"),
                    ids[3]: .snoozed(until: now.addingTimeInterval(600),
                                     count: 1, originCheckpointID: ids[3]),
                    ids[4]: .completed(entryID: "e1", amountMl: 250)
                ]
                let ctx = makeCtx(now: now)
                let paused = ReminderStateMachine.reduce(
                    states: states,
                    event: .pauseBegan(.oneHour),
                    ctx: ctx)
                try expectEqual(paused.states[ids[0]], .planned, "planned 不受暂停影响")
                try expectEqual(paused.states[ids[1]], .missed(reason: .manualPause))
                try expectEqual(paused.states[ids[2]], .missed(reason: .manualPause))
                try expectEqual(paused.states[ids[3]], .missed(reason: .manualPause))
                try expectEqual(paused.states[ids[4]], .completed(entryID: "e1", amountMl: 250))
                try expectEqual(dismissedIDs(paused.effects), ["d1"])
                try expectEqual(dismissedWindows(paused.effects), ["w1"])
                let cancelled = cancelledKeys(paused.effects)
                try expect(cancelled.contains(WakeupKey.window(ids[1])))
                try expect(cancelled.contains(WakeupKey.escalate(ids[1])))
                try expect(cancelled.contains(WakeupKey.window(ids[2])))
                try expect(cancelled.contains(WakeupKey.snooze(ids[3])))
                try expectEqual(persists(paused.effects).count, 3)
                try expect(paused.effects.contains(.refreshProgress))

                // pauseEnded 不产生任何状态变化 / 不补发
                let ended = ReminderStateMachine.reduce(
                    states: states,
                    event: .pauseEnded,
                    ctx: ctx)
                try expectEqual(ended.states, states, "pauseEnded 不应改变状态")
                try expect(ended.effects.isEmpty, "pauseEnded 不应产生副作用")
            },

            // 17
            TestCase(name: "frontmostAppChanged：命中会议白名单时 escalated → missed(.meetingWhitelist)") {
                let cp = cp1030
                let other = cp1130
                let states: [String: ReminderState] = [
                    cp.id: escalatedState(cp.id, windowID: "w1"),
                    other.id: notifiedState(other.id, deliveryID: "d1")
                ]
                let ctx = makeCtx(now: cp.at)

                let hit = ReminderStateMachine.reduce(
                    states: states,
                    event: .frontmostAppChanged(bundleID: "us.zoom.xos"),
                    ctx: ctx)
                try expectEqual(hit.states[cp.id], .missed(reason: .meetingWhitelist))
                try expectEqual(hit.states[other.id], states[other.id], "notified 不受影响")
                try expectEqual(dismissedWindows(hit.effects), ["w1"])
                try expect(cancelledKeys(hit.effects).contains(WakeupKey.window(cp.id)))
                try expectEqual(persists(hit.effects).first?.reason,
                                MissReason.meetingWhitelist.rawValue)
                try expect(hit.effects.contains(.refreshProgress))

                let miss = ReminderStateMachine.reduce(
                    states: states,
                    event: .frontmostAppChanged(bundleID: "com.example.app"),
                    ctx: ctx)
                try expectEqual(miss.states, states)
                try expect(miss.effects.isEmpty)

                let none = ReminderStateMachine.reduce(
                    states: states,
                    event: .frontmostAppChanged(bundleID: nil),
                    ctx: ctx)
                try expectEqual(none.states, states)
                try expect(none.effects.isEmpty)
            },

            // 18
            TestCase(name: "strictModeChanged(false)：escalated → skipped(.strictDegraded)；开启无状态变化") {
                let cp = cp1030
                let other = cp1130
                let states: [String: ReminderState] = [
                    cp.id: escalatedState(cp.id, windowID: "w1"),
                    other.id: notifiedState(other.id, deliveryID: "d1")
                ]
                let ctx = makeCtx(now: cp.at)

                let off = ReminderStateMachine.reduce(
                    states: states,
                    event: .strictModeChanged(false),
                    ctx: ctx)
                try expectEqual(off.states[cp.id], .skipped(reason: .strictDegraded))
                try expectEqual(off.states[other.id], states[other.id])
                try expectEqual(dismissedWindows(off.effects), ["w1"])
                try expect(cancelledKeys(off.effects).contains(WakeupKey.window(cp.id)))
                let record = try expectNotNil(persists(off.effects).first)
                try expectEqual(record.reason, SkipReason.strictDegraded.rawValue)
                try expectEqual(record.stateBefore, "escalated")
                try expect(off.effects.contains(.refreshProgress))

                let on = ReminderStateMachine.reduce(
                    states: states,
                    event: .strictModeChanged(true),
                    ctx: ctx)
                try expectEqual(on.states, states, "开启严格模式不改变既有状态")
                try expectEqual(on.effects, [.refreshProgress])
            },

            // 19
            TestCase(name: "dayRollover：非终态持久化为 missed(.dayRollover)，states 清空") {
                let ids = (0..<5).map { cps[$0].id }
                let states: [String: ReminderState] = [
                    ids[0]: .planned,
                    ids[1]: notifiedState(ids[1], deliveryID: "d1"),
                    ids[2]: escalatedState(ids[2], windowID: "w1"),
                    ids[3]: .completed(entryID: "e1", amountMl: 250),
                    ids[4]: .missed(reason: .lunch)
                ]
                let newDay = day.nextDay(in: cal)
                let ctx = makeCtx(now: cp1030.at)
                let result = ReminderStateMachine.reduce(
                    states: states,
                    event: .dayRollover(newDay),
                    ctx: ctx)
                try expect(result.states.isEmpty, "跨零点后 states 应清空")
                let records = persists(result.effects)
                try expectEqual(records.count, 3, "仅 3 个非终态应持久化")
                try expectEqual(Set(records.compactMap { $0.checkpointID }),
                                Set([ids[0], ids[1], ids[2]]))
                try expect(records.allSatisfy { $0.kind == "missed" && $0.reason == MissReason.dayRollover.rawValue },
                           "持久化应为 missed(.dayRollover)")
                try expect(records.allSatisfy { $0.localDate == day },
                           "事件记录应归属昨日")
                try expectEqual(dismissedIDs(result.effects), ["d1"])
                try expectEqual(dismissedWindows(result.effects), ["w1"])
                try expect(result.effects.contains(.refreshProgress))
            },

            // 20
            TestCase(name: "结构性质：没有事件把已有状态迁回 planned；终态无出边") {
                let ids = (0..<7).map { cps[$0].id }
                let now = cp1030.at
                let states: [String: ReminderState] = [
                    ids[0]: .planned,
                    ids[1]: notifiedState(ids[1], deliveryID: "d1"),
                    ids[2]: escalatedState(ids[2], windowID: "w1"),
                    ids[3]: .snoozed(until: now.addingTimeInterval(600),
                                     count: 1, originCheckpointID: ids[3]),
                    ids[4]: .completed(entryID: "e1", amountMl: 250),
                    ids[5]: .skipped(reason: .userAction),
                    ids[6]: .missed(reason: .lunch)
                ]
                let newDay = day.nextDay(in: cal)
                var strictSettings = AppSettings()
                strictSettings.strictMode = true
                let ctx = makeCtx(now: now, settings: strictSettings)

                let events: [ReminderEvent] = [
                    .checkpointReached(cps[0]),
                    .preNoticeDue(cps[0]),
                    .responseWindowElapsed(checkpointID: ids[1]),
                    .snoozeDue(checkpointID: ids[3], at: now),
                    .escalationDelayElapsed(checkpointID: ids[1]),
                    .userLogged(entryID: "e9", amountMl: 250, checkpointID: nil),
                    .snooze(checkpointID: ids[1], minutes: 10),
                    .skip(checkpointID: ids[1]),
                    .sleep, .wake(at: now), .lock, .unlock, .idleBegan, .idleEnded,
                    .frontmostAppChanged(bundleID: "us.zoom.xos"),
                    .settingsChanged(AppSettings()),
                    .strictModeChanged(false),
                    .pauseBegan(.oneHour), .pauseEnded,
                    .notificationAuthorizationChanged(.authorized),
                    .dayRollover(newDay),
                    .clockJumped(from: now, to: now.addingTimeInterval(-3600))
                ]
                for event in events {
                    let result = ReminderStateMachine.reduce(states: states, event: event, ctx: ctx)
                    for (id, initial) in states where initial != .planned {
                        if let next = result.states[id] {
                            try expect(next != .planned,
                                       "事件 \(event.debugName) 不应把已有状态 \(id) 迁回 planned")
                        }
                    }
                }

                // 终态无出边：completed / skipped / missed 收到各种事件保持不变
                let terminals: [ReminderState] = [
                    .completed(entryID: "e1", amountMl: 250),
                    .skipped(reason: .userAction),
                    .missed(reason: .lunch)
                ]
                let terminalEvents: [ReminderEvent] = [
                    .checkpointReached(cp1030),
                    .preNoticeDue(cp1030),
                    .responseWindowElapsed(checkpointID: cp1030.id),
                    .snoozeDue(checkpointID: cp1030.id, at: now),
                    .escalationDelayElapsed(checkpointID: cp1030.id),
                    .userLogged(entryID: "e2", amountMl: 250, checkpointID: cp1030.id),
                    .snooze(checkpointID: cp1030.id, minutes: 10),
                    .skip(checkpointID: cp1030.id),
                    .sleep, .lock, .wake(at: now), .unlock, .idleBegan, .idleEnded,
                    .pauseBegan(.oneHour), .pauseEnded,
                    .frontmostAppChanged(bundleID: "us.zoom.xos"),
                    .strictModeChanged(false),
                    .notificationAuthorizationChanged(.authorized),
                    .clockJumped(from: now, to: now)
                ]
                for terminal in terminals {
                    let terminalStates: [String: ReminderState] = [cp1030.id: terminal]
                    for event in terminalEvents {
                        let result = ReminderStateMachine.reduce(
                            states: terminalStates,
                            event: event,
                            ctx: ctx)
                        try expectEqual(result.states[cp1030.id], terminal,
                                        "终态 \(terminal.kindLabel) 不应被 \(event.debugName) 改变")
                    }
                }
            },

            // 21
            TestCase(name: "clockJumped：较早到期项 missed(.clockJumped)，最近到期项正常评估；已通知幂等") {
                let now = cp1030.at
                let ctx = makeCtx(now: now)

                // 两个已到期 planned：08:30 被记为 missed(.clockJumped)，09:30 正常评估投递
                let states: [String: ReminderState] = [
                    cp0830.id: .planned,
                    cp0930.id: .planned
                ]
                let jumped = ReminderStateMachine.reduce(
                    states: states,
                    event: .clockJumped(from: cp0930.at, to: now),
                    ctx: ctx)
                try expectEqual(jumped.states[cp0830.id], .missed(reason: .clockJumped))
                guard case .notified(let deliveryID, let notifiedAt, let count) = jumped.states[cp0930.id] else {
                    throw TestError.assertionFailed("最近到期项应重新评估为 notified")
                }
                try expectEqual(notifiedAt, now)
                try expectEqual(count, 0)
                let deliveries = presented(jumped.effects)
                try expectEqual(deliveries.count, 1)
                try expectEqual(deliveries[0].id, deliveryID)
                try expectEqual(deliveries[0].checkpointID, cp0930.id)
                try expect(jumped.effects.contains(.refreshProgress))

                // 最近到期项已是 notified → 幂等，仅 refreshProgress
                let notifiedStates: [String: ReminderState] = [
                    cp0930.id: notifiedState(cp0930.id, deliveryID: "d1")
                ]
                let idempotent = ReminderStateMachine.reduce(
                    states: notifiedStates,
                    event: .clockJumped(from: cp0930.at, to: now),
                    ctx: ctx)
                try expectEqual(idempotent.states, notifiedStates, "已通知项不应被时钟跳变改变")
                try expectEqual(idempotent.effects, [.refreshProgress])

                // 没有到期项 → 无任何副作用
                let futureStates: [String: ReminderState] = [cp1130.id: .planned]
                let noDue = ReminderStateMachine.reduce(
                    states: futureStates,
                    event: .clockJumped(from: now, to: now),
                    ctx: ctx)
                try expectEqual(noDue.states, futureStates)
                try expect(noDue.effects.isEmpty, "无到期项不应产生副作用")
            },

            // 22
            TestCase(name: "settingsChanged：消失的非终态 → missed(.scheduleChanged)，新增按时间 planned/missed") {
                let now = cal.date(on: day, minuteOfDay: 645) // 10:45
                let ctx = makeCtx(now: now, checkpoints: [cp0930, cp1130])
                let states: [String: ReminderState] = [
                    "old-notified": notifiedState("old-notified", deliveryID: "d-old"),
                    "old-skipped": .skipped(reason: .userAction),
                    cp1130.id: notifiedState(cp1130.id, deliveryID: "d-future")
                ]
                let result = ReminderStateMachine.reduce(
                    states: states,
                    event: .settingsChanged(AppSettings()),
                    ctx: ctx)

                // 消失的非终态 → missed(.scheduleChanged)；消失的终态保留
                try expectEqual(result.states["old-notified"], .missed(reason: .scheduleChanged))
                try expectEqual(result.states["old-skipped"], .skipped(reason: .userAction))

                // 新增且已过时（09:30 ≤ 10:45）→ 直接 missed(.gateSuppressed)，不补发
                try expectEqual(result.states[cp0930.id], .missed(reason: .gateSuppressed))
                // 新增且未来（11:30 > 10:45）→ planned
                try expectEqual(result.states[cp1130.id], notifiedState(cp1130.id, deliveryID: "d-future"),
                                "既有检查点状态应保持")

                try expectEqual(dismissedIDs(result.effects), ["d-old"])
                let records = persists(result.effects)
                try expectEqual(Set(records.compactMap { $0.reason }),
                                Set([MissReason.scheduleChanged.rawValue,
                                     MissReason.gateSuppressed.rawValue]))
                try expect(result.effects.contains(.refreshProgress))
            }
        ])
    }
}
