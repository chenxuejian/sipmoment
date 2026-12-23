import Foundation

/// 悬浮卡 / 全屏窗的抽象（Infrastructure 只依赖它，不依赖具体窗口实现）。
@MainActor
public protocol OverlayPresenting: AnyObject {
    @discardableResult
    func showFloatingCard(_ delivery: Delivery, autoDismissAfter: TimeInterval) -> Bool
    func dismissFloatingCard()
    @discardableResult
    func presentFullScreen(_ request: FullScreenRequest) -> WindowID
    func dismissFullScreen(windowID: WindowID)
    func dismissAllFullScreen()
    var hasFullScreenWindow: Bool { get }
}

// MARK: - 系统通知通道

@MainActor
final class SystemNotificationChannel: ReminderChannel {

    let id = ChannelIDs.systemNotification
    let capabilities: ChannelCapabilities = [.sound, .actions, .requiresAuthorization]

    private let service: NotificationService

    init(service: NotificationService) {
        self.service = service
    }

    func availability() async -> ChannelAvailability {
        guard service.isSupported else {
            return .unavailable("无 bundle identifier（裸可执行文件降级）")
        }
        if service.authorization.canDeliver { return .available }
        return .needsAuthorization
    }

    func present(_ delivery: Delivery) async -> DeliveryOutcome {
        let payload = NotificationRequestBuilder.payload(for: delivery)
        return await service.deliver(payload)
    }

    func dismiss(_ deliveryID: DeliveryID) async {
        service.removeDelivered(identifier: deliveryID)
    }
}

// MARK: - 悬浮卡通道（P1-03）

@MainActor
public final class FloatingCardChannel: ReminderChannel {

    let id = ChannelIDs.floatingCard
    public let capabilities: ChannelCapabilities = [.nonActivating, .actions, .sound]

    private let overlay: OverlayPresenting
    private let settingsProvider: () -> AppSettings
    private let soundPlayer: SoundPlayer

    public init(overlay: OverlayPresenting,
         settingsProvider: @escaping () -> AppSettings,
         soundPlayer: SoundPlayer) {
        self.overlay = overlay
        self.settingsProvider = settingsProvider
        self.soundPlayer = soundPlayer
    }

    public func availability() async -> ChannelAvailability {
        guard settingsProvider().reminder.floatingCardEnabled else {
            return .unavailable("悬浮卡未开启")
        }
        return .available
    }

    public func present(_ delivery: Delivery) async -> DeliveryOutcome {
        let seconds = TimeInterval(ReminderConstants.responseWindowMinutes * 60)
        let shown = overlay.showFloatingCard(delivery, autoDismissAfter: seconds)
        if shown {
            if delivery.soundEnabled {
                soundPlayer.play(named: settingsProvider().reminder.soundName)
            }
            return .presented(delivery.id)
        }
        return .failed("悬浮卡创建失败")
    }

    public func dismiss(_ deliveryID: DeliveryID) async {
        overlay.dismissFloatingCard()
    }
}

// MARK: - 全屏严格模式通道（P1-01）

@MainActor
public final class FullScreenBreakChannel: ReminderChannel {

    let id = ChannelIDs.fullScreen
    public let capabilities: ChannelCapabilities = [.fullscreen, .actions]

    private let overlay: OverlayPresenting
    private let soundPlayer: SoundPlayer
    private let settingsProvider: () -> AppSettings

    public init(overlay: OverlayPresenting,
         settingsProvider: @escaping () -> AppSettings,
         soundPlayer: SoundPlayer) {
        self.overlay = overlay
        self.settingsProvider = settingsProvider
        self.soundPlayer = soundPlayer
    }

    public func availability() async -> ChannelAvailability {
        .available
    }

    public func present(_ delivery: Delivery) async -> DeliveryOutcome {
        // 全屏请求由 reducer 通过 `Effect.presentFullScreen` 直接发出，
        // 本通道只作为降级链上的兜底（若被当作普通 delivery 调用，则退化为悬浮卡语义）。
        if overlay.hasFullScreenWindow {
            return .suppressed("已有全屏窗")
        }
        return .failed("需要 FullScreenRequest")
    }

    public func dismiss(_ deliveryID: DeliveryID) async {
        overlay.dismissAllFullScreen()
    }

    /// 真正的全屏呈现入口（由 EffectRunner 调用）。
    @discardableResult
    public func presentFullScreen(_ request: FullScreenRequest) -> WindowID {
        if request.taskID == TaskIDs.water, settingsProvider().reminder.soundEnabled {
            soundPlayer.play(named: settingsProvider().reminder.soundName)
        }
        return overlay.presentFullScreen(request)
    }

    public func dismissFullScreen(windowID: WindowID) {
        overlay.dismissFullScreen(windowID: windowID)
    }
}

// MARK: - 菜单栏角标通道（降级链末端，P0-05）

@MainActor
public final class MenuBarBadgeChannel: ReminderChannel {

    let id = ChannelIDs.menuBarBadge
    let capabilities: ChannelCapabilities = [.badge]

    private let soundPlayer: SoundPlayer
    private let settingsProvider: () -> AppSettings
    /// 由 MenuBarController 注入：设置角标数字
    public var onBadge: ((Int) -> Void)?
    /// 最近一条被降级投递的文案（Popover 顶部提示用）
    public private(set) var lastBadgeMessage: String?

    private var badgeCount = 0

    public init(settingsProvider: @escaping () -> AppSettings, soundPlayer: SoundPlayer) {
        self.settingsProvider = settingsProvider
        self.soundPlayer = soundPlayer
    }

    public func availability() async -> ChannelAvailability {
        .available
    }

    public func present(_ delivery: Delivery) async -> DeliveryOutcome {
        badgeCount += 1
        lastBadgeMessage = "\(delivery.title) — \(delivery.body)"
        onBadge?(badgeCount)
        if delivery.soundEnabled {
            soundPlayer.play(named: settingsProvider().reminder.soundName)
        }
        return .presented(delivery.id)
    }

    public func dismiss(_ deliveryID: DeliveryID) async {
        // 用户对提醒做了响应 → 清零角标
        clearBadge()
    }

    public func clearBadge() {
        badgeCount = 0
        lastBadgeMessage = nil
        onBadge?(0)
    }
}
