import Foundation
import AppKit

/// 提示音：优先用系统音（`NSSound(named:)`），失败静默。
/// 不打包任何二进制音频素材。
@MainActor
public final class SoundPlayer {

    public enum Choice: String, CaseIterable {
        case none = "none"
        case glass = "Glass"
        case bottle = "Bottle"
        case ping = "Ping"

        public var displayName: String {
            switch self {
            case .none: return "无"
            case .glass: return "玻璃"
            case .bottle: return "水滴"
            case .ping: return "钟声"
            }
        }

        public static func from(name: String) -> Choice {
            switch name {
            case "none": return .none
            case "Glass": return .glass
            case "Bottle": return .bottle
            case "Ping": return .ping
            default: return .glass
            }
        }
    }

    public init() {}

    public func play(named name: String) {
        let choice = Choice.from(name: name)
        guard choice != .none else { return }
        guard let sound = NSSound(named: NSSound.Name(choice.rawValue)) else { return }
        sound.play()
    }
}
