import Foundation

/// 通知投递的纯数据（不接触 `UNUserNotificationCenter`，可单测）。
public struct NotificationPayload: Equatable, Sendable {
    public let identifier: String
    public let title: String
    public let body: String
    public let subtitle: String?
    public let categoryID: String?
    public let actionIDs: [String]
    public let soundEnabled: Bool
    public let userInfo: [String: String]

    public init(identifier: String,
                title: String,
                body: String,
                subtitle: String?,
                categoryID: String?,
                actionIDs: [String],
                soundEnabled: Bool,
                userInfo: [String: String]) {
        self.identifier = identifier
        self.title = title
        self.body = body
        self.subtitle = subtitle
        self.categoryID = categoryID
        self.actionIDs = actionIDs
        self.soundEnabled = soundEnabled
        self.userInfo = userInfo
    }
}

/// 纯函数：`Delivery → NotificationPayload`（契约测试对象）。
public enum NotificationRequestBuilder {

    public static let categoryID = "SIPMOMENT_WATER"
    public static let actionLog250 = "SIP_ACTION_LOG_250"
    public static let actionSnooze = "SIP_ACTION_SNOOZE"
    public static let actionSkip = "SIP_ACTION_SKIP"

    public static func actionID(for action: DeliveryAction) -> String {
        switch action {
        case .log250: return actionLog250
        case .snooze: return actionSnooze
        case .skip: return actionSkip
        }
    }

    public static func action(from actionID: String) -> DeliveryAction? {
        switch actionID {
        case actionLog250: return .log250
        case actionSnooze: return .snooze
        case actionSkip: return .skip
        default: return nil
        }
    }

    public static func payload(for delivery: Delivery) -> NotificationPayload {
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
