import Foundation
import AppKit
import UserNotifications

/// 通知动作回调。
struct NotificationActionEvent: Equatable {
    /// nil 表示用户点了通知本体（默认动作）
    let action: DeliveryAction?
    let checkpointID: String?
    let deliveryID: String
}

/// `UNUserNotificationCenter` 封装。
///
/// **关键守卫**：`UNUserNotificationCenter.current()` 在无 bundle identifier 的裸可执行文件里会崩。
/// 因此只有在 `Bundle.main.bundleIdentifier != nil` 时才走系统通知通道，
/// 否则 `isSupported == false`，由降级链转到 `MenuBarBadgeChannel`（`swift run` 时降级、打好的 .app 里正常）。
@MainActor
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {

    private(set) var authorization: NotificationAuthorization = .notDetermined
    var onAction: ((NotificationActionEvent) -> Void)?

    private let log = AppLog(category: "notification")
    private var didBootstrap = false

    /// 是否有 bundle identifier（决定能不能碰 UNUserNotificationCenter）。
    var isSupported: Bool {
        Bundle.main.bundleIdentifier != nil
    }

    // MARK: 启动

    func bootstrap() async {
        guard isSupported else {
            log.event("notificationUnsupported")
            authorization = .notDetermined
            return
        }
        guard !didBootstrap else { return }
        didBootstrap = true

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        registerCategories(center: center)
        await refreshAuthorization()
    }

    private func registerCategories(center: UNUserNotificationCenter) {
        let log250 = UNNotificationAction(
            identifier: NotificationRequestBuilder.actionLog250,
            title: "喝了 250 ml",
            options: []
        )
        let snooze = UNNotificationAction(
            identifier: NotificationRequestBuilder.actionSnooze,
            title: "稍后 10 分钟",
            options: []
        )
        let skip = UNNotificationAction(
            identifier: NotificationRequestBuilder.actionSkip,
            title: "跳过这次",
            options: []
        )
        let category = UNNotificationCategory(
            identifier: NotificationRequestBuilder.categoryID,
            actions: [log250, snooze, skip],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    // MARK: 授权

    func refreshAuthorization() async {
        guard isSupported else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorization = NotificationService.map(settings.authorizationStatus)
    }

    /// 只在 `.notDetermined` 时请求（系统只允许弹一次，之后必须走设置 —— B10）。
    @discardableResult
    func requestAuthorizationIfNeeded() async -> Bool {
        guard isSupported else { return false }
        await refreshAuthorization()
        if authorization != .notDetermined {
            return authorization.canDeliver
        }
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
            await refreshAuthorization()
            log.event("authorizationRequested", state: authorization.rawValue)
            return granted
        } catch {
            log.fault("authorizationRequestFailed")
            await refreshAuthorization()
            return false
        }
    }

    private static func map(_ status: UNAuthorizationStatus) -> NotificationAuthorization {
        switch status {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        case .provisional: return .provisional
        case .ephemeral: return .ephemeral
        @unknown default: return .notDetermined
        }
    }

    /// 打开系统设置 → 通知
    func openSystemSettingsNotifications() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: 投递

    func deliver(_ payload: NotificationPayload) async -> DeliveryOutcome {
        guard isSupported else {
            return .failed("无 bundle identifier")
        }
        guard authorization.canDeliver else {
            return .suppressed("未授权")
        }

        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        if let subtitle = payload.subtitle { content.subtitle = subtitle }
        if let categoryID = payload.categoryID { content.categoryIdentifier = categoryID }
        content.userInfo = payload.userInfo
        // 系统提示音：UNNotificationSound 只能引用 app bundle / Library/Sounds 里的文件，
        // 这里用默认提示音；「玻璃 / 水滴 / 钟声」的差异化音色在应用内通道用 NSSound 播放。
        content.sound = payload.soundEnabled ? .default : nil

        let request = UNNotificationRequest(identifier: payload.identifier, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(request)
            log.event("notificationDelivered", checkpointID: payload.userInfo["checkpointID"])
            return .presented(payload.identifier)
        } catch {
            log.fault("notificationAddFailed")
            return .failed(error.localizedDescription)
        }
    }

    func removeDelivered(identifier: String) {
        guard isSupported else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    /// 非提醒类的轻量告知（例如「已收起到后台」），不进入提醒状态机。
    /// 未授权 / 裸可执行文件环境下静默返回，不崩溃。
    func postInformational(title: String, body: String) {
        guard isSupported, authorization.canDeliver else {
            log.event("informationalSkipped", state: authorization.rawValue)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = nil
        let request = UNNotificationRequest(identifier: "info-\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if error != nil {
                AppLog(category: "notification").fault("informationalAddFailed")
            }
        }
    }

    func removeAllDelivered() {
        guard isSupported else { return }
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    /// 退出后台前清理全部提醒通知：已投递的横幅与尚未投递的请求都不再残留。
    func clearAllNotifications() {
        guard isSupported else { return }
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // 应用在前台也显示横幅 + 声音（默认温和模式不抢焦点）
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let actionID = response.actionIdentifier
        let identifier = response.notification.request.identifier
        let checkpointID = response.notification.request.content.userInfo["checkpointID"] as? String

        let event: NotificationActionEvent
        if actionID == UNNotificationDefaultActionIdentifier {
            event = NotificationActionEvent(action: nil, checkpointID: checkpointID, deliveryID: identifier)
        } else if actionID == UNNotificationDismissActionIdentifier {
            event = NotificationActionEvent(action: .skip, checkpointID: checkpointID, deliveryID: identifier)
        } else {
            event = NotificationActionEvent(
                action: NotificationRequestBuilder.action(from: actionID),
                checkpointID: checkpointID,
                deliveryID: identifier
            )
        }

        Task { @MainActor in
            self.onAction?(event)
        }
        completionHandler()
    }
}
