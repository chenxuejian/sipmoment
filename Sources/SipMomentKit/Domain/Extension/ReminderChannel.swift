import Foundation

/// 扩展点 2：提醒通道。
struct ChannelCapabilities: OptionSet, Sendable {
    let rawValue: Int

    static let sound = ChannelCapabilities(rawValue: 1 << 0)
    static let actions = ChannelCapabilities(rawValue: 1 << 1)
    static let fullscreen = ChannelCapabilities(rawValue: 1 << 2)
    static let nonActivating = ChannelCapabilities(rawValue: 1 << 3)
    static let requiresAuthorization = ChannelCapabilities(rawValue: 1 << 4)
    static let badge = ChannelCapabilities(rawValue: 1 << 5)

    init(rawValue: Int) {
        self.rawValue = rawValue
    }
}

enum ChannelAvailability: Equatable, Sendable {
    case available
    case needsAuthorization
    case unavailable(String)

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }
}

enum DeliveryOutcome: Equatable, Sendable {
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
