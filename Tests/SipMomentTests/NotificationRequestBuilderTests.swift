import Foundation
import SipMomentKit

enum NotificationRequestBuilderTests {
    private static let createdAt = Date(timeIntervalSince1970: 1_705_314_600)

    private static func makeDelivery(
        id: String = "delivery-1",
        taskID: TaskID = TaskIDs.water,
        checkpointID: String = "cp-1",
        title: String = "该喝水了",
        body: String = "该补充水分了",
        secondaryLine: String? = nil,
        expectedMl: Int? = nil,
        drankMl: Int? = nil,
        shortfallMl: Int? = nil,
        goalMl: Int? = nil,
        soundEnabled: Bool = true,
        actions: [DeliveryAction] = []
    ) -> Delivery {
        Delivery(
            id: id,
            kind: .systemNotification,
            taskID: taskID,
            checkpointID: checkpointID,
            title: title,
            body: body,
            secondaryLine: secondaryLine,
            expectedMl: expectedMl,
            drankMl: drankMl,
            shortfallMl: shortfallMl,
            goalMl: goalMl,
            soundEnabled: soundEnabled,
            actions: actions,
            createdAt: createdAt)
    }

    static var suite: TestSuite {
        TestSuite(name: "NotificationRequestBuilder", cases: [
            TestCase(name: "actionID(for:) 三个 case 映射为正确常量字符串") {
                try expectEqual(NotificationRequestBuilder.actionID(for: .log250),
                                "SIP_ACTION_LOG_250", "log250 映射")
                try expectEqual(NotificationRequestBuilder.actionID(for: .snooze),
                                "SIP_ACTION_SNOOZE", "snooze 映射")
                try expectEqual(NotificationRequestBuilder.actionID(for: .skip),
                                "SIP_ACTION_SKIP", "skip 映射")
                try expectEqual(NotificationRequestBuilder.actionLog250, "SIP_ACTION_LOG_250")
                try expectEqual(NotificationRequestBuilder.actionSnooze, "SIP_ACTION_SNOOZE")
                try expectEqual(NotificationRequestBuilder.actionSkip, "SIP_ACTION_SKIP")
            },
            TestCase(name: "action(from:) 三个常量反解正确，未知 ID 返回 nil") {
                try expectEqual(NotificationRequestBuilder.action(from: "SIP_ACTION_LOG_250"),
                                .log250, "反解 log250")
                try expectEqual(NotificationRequestBuilder.action(from: "SIP_ACTION_SNOOZE"),
                                .snooze, "反解 snooze")
                try expectEqual(NotificationRequestBuilder.action(from: "SIP_ACTION_SKIP"),
                                .skip, "反解 skip")
                try expectNil(NotificationRequestBuilder.action(from: "SIP_ACTION_UNKNOWN"),
                              "未知 ID 应返回 nil")
                try expectNil(NotificationRequestBuilder.action(from: ""), "空 ID 应返回 nil")
                try expectNil(NotificationRequestBuilder.action(from: "log250"),
                              "枚举 rawValue 不是 actionID，应返回 nil")
            },
            TestCase(name: "actionID 与 action(from:) 往返一致") {
                for action in [DeliveryAction.log250, .snooze, .skip] {
                    let id = NotificationRequestBuilder.actionID(for: action)
                    try expectEqual(NotificationRequestBuilder.action(from: id), action,
                                    "\(action) 往返应一致")
                }
            },
            TestCase(name: "payload(for:) 的 identifier/title/body/subtitle 与 delivery 一致") {
                let d = makeDelivery(
                    id: "d-99",
                    title: "补水时间",
                    body: "喝一杯 250 ml 吧",
                    secondaryLine: "已喝 500 / 2000 ml")
                let p = NotificationRequestBuilder.payload(for: d)
                try expectEqual(p.identifier, "d-99", "identifier 应等于 delivery.id")
                try expectEqual(p.title, "补水时间", "title 应一致")
                try expectEqual(p.body, "喝一杯 250 ml 吧", "body 应一致")
                try expectEqual(p.subtitle, "已喝 500 / 2000 ml", "subtitle 应等于 secondaryLine")

                let noSubtitle = NotificationRequestBuilder.payload(for: makeDelivery())
                try expectNil(noSubtitle.subtitle, "secondaryLine 为 nil 时 subtitle 应为 nil")
            },
            TestCase(name: "categoryID：actions 非空时为 SIPMOMENT_WATER，空时为 nil") {
                let withActions = NotificationRequestBuilder.payload(
                    for: makeDelivery(actions: [.log250]))
                try expectEqual(withActions.categoryID, "SIPMOMENT_WATER",
                                "有动作时 categoryID 应为 SIPMOMENT_WATER")
                try expectEqual(withActions.categoryID, NotificationRequestBuilder.categoryID)

                let noActions = NotificationRequestBuilder.payload(for: makeDelivery(actions: []))
                try expectNil(noActions.categoryID, "无动作时 categoryID 应为 nil")
            },
            TestCase(name: "actionIDs 按 delivery.actions 顺序映射") {
                let d = makeDelivery(actions: [.skip, .log250, .snooze, .log250])
                let p = NotificationRequestBuilder.payload(for: d)
                try expectEqual(p.actionIDs,
                                ["SIP_ACTION_SKIP", "SIP_ACTION_LOG_250",
                                 "SIP_ACTION_SNOOZE", "SIP_ACTION_LOG_250"],
                                "actionIDs 应保持顺序并逐项映射")
                let empty = NotificationRequestBuilder.payload(for: makeDelivery(actions: []))
                try expectEqual(empty.actionIDs, [], "无动作时 actionIDs 应为空")
            },
            TestCase(name: "userInfo 必含 checkpointID 与 taskID") {
                let p = NotificationRequestBuilder.payload(for: makeDelivery(
                    taskID: TaskIDs.water, checkpointID: "water-2024-01-15-08:30"))
                try expectEqual(p.userInfo["checkpointID"], "water-2024-01-15-08:30",
                                "checkpointID 必填")
                try expectEqual(p.userInfo["taskID"], "water", "taskID 必填")
                try expectEqual(Set(p.userInfo.keys), ["checkpointID", "taskID"],
                                "可选字段全为 nil 时不应有多余键")
            },
            TestCase(name: "userInfo 可选数值字段：nil 时不出现，有值时为字符串") {
                let none = NotificationRequestBuilder.payload(for: makeDelivery())
                for key in ["expectedMl", "drankMl", "shortfallMl", "goalMl"] {
                    try expectNil(none.userInfo[key], "\(key) 为 nil 时不应出现")
                }

                let all = NotificationRequestBuilder.payload(for: makeDelivery(
                    expectedMl: 250, drankMl: 750, shortfallMl: 1250, goalMl: 2000))
                try expectEqual(all.userInfo["expectedMl"], "250")
                try expectEqual(all.userInfo["drankMl"], "750")
                try expectEqual(all.userInfo["shortfallMl"], "1250")
                try expectEqual(all.userInfo["goalMl"], "2000")
                try expectEqual(all.userInfo.count, 6, "2 个必填 + 4 个可选")

                let partial = NotificationRequestBuilder.payload(
                    for: makeDelivery(expectedMl: 250, goalMl: 2000))
                try expectEqual(partial.userInfo["expectedMl"], "250")
                try expectEqual(partial.userInfo["goalMl"], "2000")
                try expectNil(partial.userInfo["drankMl"])
                try expectNil(partial.userInfo["shortfallMl"])
            },
            TestCase(name: "soundEnabled 透传") {
                let on = NotificationRequestBuilder.payload(for: makeDelivery(soundEnabled: true))
                let off = NotificationRequestBuilder.payload(for: makeDelivery(soundEnabled: false))
                try expect(on.soundEnabled, "soundEnabled=true 应透传")
                try expect(!off.soundEnabled, "soundEnabled=false 应透传")
            },
            TestCase(name: "完整 Delivery 的 payload 全字段断言（契约测试）") {
                let d = makeDelivery(
                    id: "delivery-full",
                    taskID: TaskIDs.water,
                    checkpointID: "water-2024-01-15-10:30",
                    title: "该喝水了",
                    body: "距离上次已 60 分钟",
                    secondaryLine: "今日已喝 750 / 2000 ml",
                    expectedMl: 250,
                    drankMl: 750,
                    shortfallMl: 1250,
                    goalMl: 2000,
                    soundEnabled: false,
                    actions: [.log250, .snooze, .skip])
                let expected = NotificationPayload(
                    identifier: "delivery-full",
                    title: "该喝水了",
                    body: "距离上次已 60 分钟",
                    subtitle: "今日已喝 750 / 2000 ml",
                    categoryID: "SIPMOMENT_WATER",
                    actionIDs: ["SIP_ACTION_LOG_250", "SIP_ACTION_SNOOZE", "SIP_ACTION_SKIP"],
                    soundEnabled: false,
                    userInfo: [
                        "checkpointID": "water-2024-01-15-10:30",
                        "taskID": "water",
                        "expectedMl": "250",
                        "drankMl": "750",
                        "shortfallMl": "1250",
                        "goalMl": "2000"
                    ])
                try expectEqual(NotificationRequestBuilder.payload(for: d), expected,
                                "完整 payload 应与契约一致")
            },
            TestCase(name: "非饮水任务（eyeRest）payload 的 userInfo.taskID 正确") {
                let d = makeDelivery(
                    id: "eye-1",
                    taskID: TaskIDs.eyeRest,
                    checkpointID: "eyeRest-2024-01-15-10:30",
                    title: "让眼睛休息一下",
                    body: "远眺 20 秒")
                let p = NotificationRequestBuilder.payload(for: d)
                try expectEqual(p.userInfo["taskID"], "eyeRest", "taskID 应为 eyeRest")
                try expectEqual(p.userInfo["checkpointID"], "eyeRest-2024-01-15-10:30")
                try expectNil(p.userInfo["expectedMl"], "护眼任务不应带饮水数值字段")
            },
            TestCase(name: "createdAt 与 isSnoozeResume 不进入 payload") {
                let a = makeDelivery(id: "same", secondaryLine: "副标题", actions: [.snooze])
                let b = Delivery(
                    id: "same",
                    kind: .systemNotification,
                    taskID: TaskIDs.water,
                    checkpointID: "cp-1",
                    title: "该喝水了",
                    body: "该补充水分了",
                    secondaryLine: "副标题",
                    soundEnabled: true,
                    actions: [.snooze],
                    createdAt: createdAt.addingTimeInterval(600),
                    isSnoozeResume: true)
                try expectEqual(NotificationRequestBuilder.payload(for: a),
                                NotificationRequestBuilder.payload(for: b),
                                "payload 不应包含 createdAt / isSnoozeResume 差异")
            }
        ])
    }
}
