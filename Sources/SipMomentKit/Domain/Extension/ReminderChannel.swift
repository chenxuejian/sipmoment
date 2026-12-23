import Foundation

/// 扩展点 2：提醒通道。
public struct ChannelCapabilities: OptionSet, Sendable {
    public let rawValue: Int

    public static let sound = ChannelCapabilities(rawValue: 1 << 0)
    public static let actions = ChannelCapabilities(rawValue: 1 << 1)
    public static let fullscreen = ChannelCapabilities(rawValue: 1 << 2)
    public static let nonActivating = ChannelCapabilities(rawValue: 1 << 3)
    public static let requiresAuthorization = ChannelCapabilities(rawValue: 1 << 4)
    public static let badge = ChannelCapabilities(rawValue: 1 << 5)

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }
}

public enum ChannelAvailability: Equatable, Sendable {
    case available
    case needsAuthorization
    case unavailable(String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

public enum DeliveryOutcome: Equatable, Sendable {
    case presented(DeliveryID)
    case suppressed(String)
    case failed(String)
}

/// 新增通道 = 实现本协议 + 在 `AppContainer` 注册一行。
protocol ReminderChannel: AnyObject {
    var id: ChannelID { get }
    var capabilities: ChannelCapabilities { get }
    func availability() async -> ChannelAvailability
    func present(_ delivery: Delivery) async -> DeliveryOutcome
    func dismiss(_ deliveryID: DeliveryID) async
}
