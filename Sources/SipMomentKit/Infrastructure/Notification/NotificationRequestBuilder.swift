import Foundation

/// 通知投递的纯数据（不接触 `UNUserNotificationCenter`，可单测）。
struct NotificationPayload: Equatable, Sendable {
    let identifier: String
    let title: String
    let body: String
    let subtitle: String?
    let categoryID: String?
    let actionIDs: [String]
    let soundEnabled: Bool
    let userInfo: [String: String]
}

/// 纯函数：`Delivery → NotificationPayload`（契约测试对象）。
enum NotificationRequestBuilder {

    static let categoryID = "SIPMOMENT_WATER"
    static let actionLog250 = "SIP_ACTION_LOG_250"
    static let actionSnooze = "SIP_ACTION_SNOOZE"
    static let actionSkip = "SIP_ACTION_SKIP"

    static func actionID(for action: DeliveryAction) -> String {
        switch action {
        case .log250: return actionLog250
        case .snooze: return actionSnooze
        case .skip: return actionSkip
        }
    }

    static func action(from actionID: String) -> DeliveryAction? {
        switch actionID {
        case actionLog250: return .log250
        case actionSnooze: return .snooze
        case actionSkip: return .skip
        default: return nil
        }
    }

    static func payload(for delivery: Delivery) -> NotificationPayload {
        var userInfo: [String: String] = [
            "checkpointID": delivery.checkpointID,
            "taskID": delivery.taskID
        ]
        if let expected = delivery.expectedMl { userInfo["expectedMl"] = "\(expected)" }
        if let drank = delivery.drankMl { userInfo["drankMl"] = "\(drank)" }
        if let shortfall = delivery.shortfallMl { userInfo["shortfallMl"] = "\(shortfall)" }
        if let goal = delivery.goalMl { userInfo["goalMl"] = "\(goal)" }

        return NotificationPayload(
            identifier: delivery.id,
            title: delivery.title,
            body: delivery.body,
            subtitle: delivery.secondaryLine,
            categoryID: delivery.actions.isEmpty ? nil : categoryID,
            actionIDs: delivery.actions.map { actionID(for: $0) },
            soundEnabled: delivery.soundEnabled,
            userInfo: userInfo
        )
    }
}
